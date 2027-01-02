import Foundation
import UserNotifications
import WidgetKit

public enum MgtBackgroundCommandRunner {
    public static func readStatusSummary() -> String {
        let snap = MgtSharedStore.shared.loadSnapshot()
        if snap.empty {
            return "Bağlı araç bulunamadı. Lütfen MG Takip uygulamasını açın."
        }
        let name = snap.title ?? "Aracınız"
        guard let soc = snap.soc else {
            return "\(name) için henüz batarya verisi yok."
        }
        var parts = ["\(name) şarjı yüzde \(Int(soc.rounded()))."]
        if let range = snap.rangeKm, range.isFinite {
            parts.append("Menzil yaklaşık \(Int(range.rounded())) kilometre.")
        }
        if snap.charging == true {
            if let kw = snap.chargingPowerKw, kw > 0 {
                parts.append(String(format: "Şu an %.1f kilovat ile şarj oluyor.", kw))
            } else {
                parts.append("Şu an şarj oluyor.")
            }
            if let min = snap.chargeRemainingMin, min > 0 {
                parts.append("Yaklaşık \(Int(min.rounded())) dakika kaldı.")
            }
        }
        return parts.joined(separator: " ")
    }

    public static func executeCommand(
        vin: String? = nil,
        command: String,
        temperatureC: Int? = nil,
        seatLeft: Int = 0,
        seatRight: Int = 0,
        steeringHeat: Int? = nil,
        targetSoc: Int = 80,
        currentLimitA: Int = 0,
        slot: String? = nil
    ) async -> (ok: Bool, message: String) {
        let store = MgtSharedStore.shared
        let snapshot = store.loadSnapshot()
        let session = store.loadSession()
        let targetVin = (vin?.isEmpty == false ? vin : nil) ?? session?.vin ?? snapshot.vin ?? ""

        if let slot {
            store.markSending(vin: targetVin, slot: slot, timeoutMs: 12_000)
            WidgetCenter.shared.reloadAllTimelines()
        }
        defer {
            if slot != nil {
                store.clearSending()
                WidgetCenter.shared.reloadAllTimelines()
            }
        }

        guard let session else {
            return (false, "Oturum bulunamadı. Lütfen MG Takip uygulamasını açın.")
        }
        guard !targetVin.isEmpty, !targetVin.uppercased().hasPrefix("DEMO"), targetVin == session.vin else {
            return (false, "Bağlı araç bulunamadı.")
        }
        guard session.allowWrite else {
            let msg = "Yazma izni kapalı. Ayarlar'dan etkinleştirin."
            postFailureNotification(command: command, detail: msg, prefs: session.notificationPrefs)
            return (false, msg)
        }
        let sensitive = Set(["unlock", "tailgate", "find_car"])
        if sensitive.contains(command) && !session.allowSensitive {
            let msg = "Hassas komut izni kapalı."
            postFailureNotification(command: command, detail: msg, prefs: session.notificationPrefs)
            return (false, msg)
        }

        let effectiveTemp = min(33, max(17, temperatureC ?? session.targetClimateTemp ?? 22))

        do {
            if session.mode == "server" {
                let server = MgtServerClient(serverUrl: session.serverUrl, token: session.accountToken)
                var extra: [String: String] = [:]
                if command == "climate_on" || command == "defrost" {
                    extra["temperature"] = String(effectiveTemp)
                }
                if command == "heated_seats" || command == "heated_seats_rear" {
                    extra["seatLeft"] = String(seatLeft)
                    extra["seatRight"] = String(seatRight)
                }
                if command == "steering_wheel_heat" {
                    let onVal = (steeringHeat ?? seatLeft) > 0 ? "1" : "0"
                    extra["steeringHeat"] = onVal
                    extra["seatLeft"] = onVal
                }
                if command == "target_soc" {
                    extra["targetSoc"] = String(targetSoc)
                }
                if command == "charge_current" {
                    extra["currentLimitA"] = String(currentLimitA)
                }
                _ = try await server.sendCommand(vin: targetVin, command: command, extra: extra)
            } else {
                let client = MgtSaicClient(config: session)
                client.onTokenUpdated = { newToken, expiresAt in
                    var updated = session
                    updated.ismartToken = newToken
                    updated.tokenExpiresAt = expiresAt
                    try? store.saveSession(updated)
                    store.enqueueUpdate(NativeSyncUpdate(
                        id: UUID().uuidString,
                        ts: Date().timeIntervalSince1970 * 1000.0,
                        kind: "token",
                        token: newToken,
                        tokenExpiresAt: expiresAt
                    ))
                }
                _ = try await client.executeCommand(
                    vin: targetVin,
                    command: command,
                    temperatureC: effectiveTemp,
                    seatLeft: seatLeft,
                    seatRight: seatRight,
                    steeringHeat: steeringHeat,
                    targetSoc: targetSoc,
                    currentLimitA: currentLimitA
                )
            }

            // Acknowledgement is not a vehicle measurement. Keep the last observed state.
            let receipt = "\(commandLabel(command)) gönderildi. Araçtan henüz doğrulanmadı."
            WidgetCenter.shared.reloadAllTimelines()
            store.enqueueUpdate(NativeSyncUpdate(
                id: UUID().uuidString,
                ts: Date().timeIntervalSince1970 * 1000.0,
                kind: "command",
                vin: targetVin,
                command: command,
                ok: true,
                message: receipt
            ))
            return (true, receipt)
        } catch {
            let msg = MgtSaicClient.friendlyErrorMessage(error.localizedDescription)
            store.enqueueUpdate(NativeSyncUpdate(
                id: UUID().uuidString,
                ts: Date().timeIntervalSince1970 * 1000.0,
                kind: "command",
                vin: targetVin,
                command: command,
                ok: false,
                message: msg
            ))
            postFailureNotification(command: command, detail: msg, prefs: session.notificationPrefs)
            return (false, msg)
        }
    }

    public static func refreshTelemetry() async -> (ok: Bool, summary: String) {
        let store = MgtSharedStore.shared
        let nowMs = Date().timeIntervalSince1970 * 1000.0
        guard let session = store.loadSession(), !session.demo, !session.vin.isEmpty else {
            store.updateDiagnostics {
                $0.lastBgTaskRunAt = nowMs
                $0.lastBgTaskResult = "no-session"
            }
            return (false, readStatusSummary())
        }
        var snapshot = store.loadSnapshot()
        let prevCharging = snapshot.charging == true
        let prevSoc = snapshot.soc
        let prevRange = snapshot.rangeKm
        let prevLocked = snapshot.locked
        let prevClimate = snapshot.climateOn
        let prevGun = snapshot.gunConnected
        let prevPower = snapshot.chargingPowerKw
        let prevUpdatedAt = snapshot.updatedAt ?? 0
        let prevSavedAt = snapshot.savedAt ?? 0

        do {
            let telemetry: MgtSaicTelemetry?
            var measuredAt: Double?
            var updatedTitle: String?
            if session.mode == "server" {
                let server = MgtServerClient(serverUrl: session.effectiveServerUrl, token: session.accountToken)
                let summary = try await server.fetchWidgetSummary(vin: session.vin, timeoutSeconds: 10)
                measuredAt = summary.updatedAt
                updatedTitle = summary.vehicleTitle
                let isCharging: Bool? = (summary.charging == 0 || summary.charging == 1) ? (summary.charging == 1) : nil
                let isDc: Bool = summary.isDc == 1
                let powVal: Double? = (isCharging == false) ? 0 : summary.chargingPowerKw.map { abs($0) }
                var t = MgtSaicTelemetry(
                    soc: summary.soc,
                    rangeKm: summary.rangeKm,
                    locked: summary.locked,
                    climateOn: summary.climateOn,
                    charging: isCharging,
                    gunConnected: (summary.gunConnected == 0 || summary.gunConnected == 1) ? (summary.gunConnected == 1) : nil,
                    chargingPowerKw: powVal,
                    chargeRemainingMin: isCharging == false ? nil : summary.chargeRemainingMin,
                    targetSoc: summary.targetSoc,
                    isDc: isDc
                )
                t.statusTs = summary.chargeRemainingTs ?? summary.updatedAt
                telemetry = t
            } else {
                let client = MgtSaicClient(config: session)
                client.onTokenUpdated = { newToken, expiresAt in
                    var updated = session
                    updated.ismartToken = newToken
                    updated.tokenExpiresAt = expiresAt
                    try? store.saveSession(updated)
                    store.enqueueUpdate(NativeSyncUpdate(
                        id: UUID().uuidString,
                        ts: Date().timeIntervalSince1970 * 1000.0,
                        kind: "token",
                        token: newToken,
                        tokenExpiresAt: expiresAt
                    ))
                }
                telemetry = try await client.fetchStatusAndCharging(vin: session.vin)
            }

            if let t = telemetry {
                if session.mode != "server", let ts = t.statusTs, ts > 0 {
                    measuredAt = ts < 1e12 ? ts * 1000 : ts
                }
                let sampleMs = measuredAt ?? (session.mode == "server" ? 0 : nowMs)
                if sampleMs > 0 && sampleMs >= prevUpdatedAt {
                    snapshot.empty = false
                    if let updatedTitle, !updatedTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        snapshot.title = updatedTitle
                    }
                    if let soc = t.soc { snapshot.soc = soc }
                    if let range = t.rangeKm { snapshot.rangeKm = range }
                    if let locked = t.locked {
                        snapshot.locked = locked
                        snapshot.lockCommand = locked == 1 ? "unlock" : "lock"
                        snapshot.lockLabel = locked == 1 ? "Kilidi aç" : "Kilitle"
                    }
                    if let climate = t.climateOn {
                        snapshot.climateOn = climate
                        snapshot.climateCommand = climate == 1 ? "climate_off" : "climate_on"
                        snapshot.climateLabel = climate == 1 ? "Klima kapat" : "Klima aç"
                    }
                    if let charging = t.charging {
                        snapshot.charging = charging
                        snapshot.chargeCommand = charging ? "charge_stop" : "charge_start"
                        snapshot.chargeLabel = charging ? "Durdur" : "Şarj başlat"
                    }
                    if let gun = t.gunConnected { snapshot.gunConnected = gun }
                    if let kw = t.chargingPowerKw { snapshot.chargingPowerKw = kw }
                    if let min = t.chargeRemainingMin, min > 0, t.charging == true {
                        snapshot.chargeRemainingMin = min
                        let etaAnchor = (session.mode == "server" ? (t.statusTs ?? sampleMs) : sampleMs)
                        snapshot.etaLabel = formatEta(minutes: min, measuredAt: etaAnchor)
                    } else if t.charging == false {
                        snapshot.chargeRemainingMin = nil
                        snapshot.etaLabel = nil
                    }
                    if let target = t.targetSoc { snapshot.targetSoc = target }
                    snapshot.isDc = t.isDc
                    snapshot.updatedAt = sampleMs

                    let didChange = snapshot.soc != prevSoc
                        || snapshot.rangeKm != prevRange
                        || snapshot.locked != prevLocked
                        || snapshot.climateOn != prevClimate
                        || (snapshot.charging == true) != prevCharging
                        || snapshot.gunConnected != prevGun
                        || snapshot.chargingPowerKw != prevPower
                        || sampleMs != prevUpdatedAt

                    store.saveSnapshot(snapshot)
                    store.setLastBackgroundRefreshAt(nowMs)
                    await MgtLiveActivityManager.syncAsync(with: snapshot)
                    if didChange || (nowMs - prevSavedAt) >= 15 * 60 * 1000.0 {
                        WidgetCenter.shared.reloadTimelines(ofKind: "MgtVehicleWidget")
                    }

                    // The server sync delivers raw samples. Do not insert a synthetic duplicate.
                    if session.mode != "server" {
                        store.enqueueUpdate(NativeSyncUpdate(
                            id: UUID().uuidString,
                            ts: sampleMs,
                            kind: "telemetry",
                            vin: session.vin,
                            soc: t.soc,
                            rangeKm: t.rangeKm,
                            locked: t.locked,
                            climateOn: t.climateOn,
                            charging: t.charging,
                            gunConnected: t.gunConnected,
                            chargingPowerKw: t.chargingPowerKw,
                            chargeRemainingMin: t.chargeRemainingMin,
                            targetSoc: t.targetSoc
                        ))
                    }

                    checkBackgroundNotifications(
                        title: snapshot.title ?? "MG Takip",
                        vin: session.vin,
                        prevCharging: prevCharging,
                        prevSoc: prevSoc,
                        next: t,
                        prefs: session.notificationPrefs ?? MgtNotificationPrefs()
                    )

                    store.updateDiagnostics {
                        $0.lastBgTaskRunAt = nowMs
                        $0.lastBgTaskResult = didChange ? "updated" : "unchanged"
                    }
                } else {
                    store.setLastBackgroundRefreshAt(nowMs)
                    await MgtLiveActivityManager.syncAsync(with: snapshot)
                    store.updateDiagnostics {
                        $0.lastBgTaskRunAt = nowMs
                        $0.lastBgTaskResult = "unchanged"
                    }
                }
            } else {
                store.updateDiagnostics {
                    $0.lastBgTaskRunAt = nowMs
                    $0.lastBgTaskResult = "empty"
                }
            }
            return (true, readStatusSummary())
        } catch {
            let shortErr = String(error.localizedDescription.prefix(100))
            store.updateDiagnostics {
                $0.lastBgTaskRunAt = nowMs
                $0.lastBgTaskResult = "err: \(shortErr)"
            }
            return (false, error.localizedDescription)
        }
    }

    private static func commandLabel(_ command: String) -> String {
        switch command {
        case "lock": return "Kilitle"
        case "unlock": return "Kilit aç"
        case "tailgate": return "Bagaj"
        case "climate_on": return "Klima aç"
        case "climate_off": return "Klima kapat"
        case "defrost": return "Ön cam çöz"
        case "charge_start": return "Şarj başlat"
        case "charge_stop": return "Şarj durdur"
        case "find_car": return "Korna + far"
        default: return command
        }
    }

    private static func formatEta(minutes: Double, measuredAt: Double) -> String {
        let eta = Date(timeIntervalSince1970: measuredAt / 1000 + minutes * 60)
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: eta)
    }

    private static func checkBackgroundNotifications(
        title: String,
        vin: String,
        prevCharging: Bool,
        prevSoc: Double?,
        next: MgtSaicTelemetry,
        prefs: MgtNotificationPrefs
    ) {
        let store = MgtSharedStore.shared
        let cycleKey = "mgt.bg.chargeDone.\(vin)"
        let nextCharging = next.charging == true
        let target = next.targetSoc

        if nextCharging, let soc = next.soc, let target, soc < target {
            store.setBoolFlag(cycleKey, value: false)
        }
        let stopped = prevCharging && next.charging == false
        let crossed = prevSoc != nil && next.soc != nil && target != nil && prevSoc! < target! && next.soc! >= target!
        if prefs.chargeComplete && !store.boolFlag(cycleKey, defaultValue: false) && (stopped || crossed) {
            store.setBoolFlag(cycleKey, value: true)
            let socText = next.soc.map { "%\(Int($0.rounded()))" } ?? "Tamamlandı"
            let rangeText = next.rangeKm.map { " · \(Int($0.rounded())) km" } ?? ""
            postLocalNotification(
                id: "bg-charge-done-\(vin)",
                title: "\(title) şarjı tamamlandı",
                body: "Batarya \(socText)\(rangeText)"
            )
        }

        let armKey = "mgt.bg.lowArmed.\(vin)"
        let lastKey = "mgt.bg.lowLastAt.\(vin)"
        let nowMs = Date().timeIntervalSince1970 * 1000.0
        if let soc = next.soc {
            let lastAt = store.doubleValue(lastKey)
            if soc >= 25 {
                store.setBoolFlag(armKey, value: true)
            } else if prefs.lowBattery && soc < 20 && store.boolFlag(armKey, defaultValue: true) && (lastAt <= 0 || (nowMs - lastAt) >= 6 * 3600 * 1000) {
                store.setBoolFlag(armKey, value: false)
                store.setDoubleValue(lastKey, value: nowMs)
                postLocalNotification(
                    id: "bg-low-bat-\(vin)",
                    title: "Düşük batarya: \(title)",
                    body: "Batarya seviyesi %\(Int(soc.rounded())). Şarj planlamanızı öneririz."
                )
            }
        }
    }

    private static func postFailureNotification(command: String, detail: String, prefs: MgtNotificationPrefs?) {
        guard prefs?.commandFailed ?? true else { return }
        postLocalNotification(
            id: "bg-cmd-fail-\(Int(Date().timeIntervalSince1970))",
            title: "Komut başarısız: \(commandLabel(command))",
            body: detail
        )
    }

    public static func postLocalNotification(id: String, title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }
}
