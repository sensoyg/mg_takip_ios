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
        var snapshot = store.loadSnapshot()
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

        let isDemo = session?.demo ?? snapshot.demo ?? false
        if isDemo {
            applyOptimisticState(&snapshot, command: command)
            snapshot.updatedAt = Date().timeIntervalSince1970 * 1000.0
            store.saveSnapshot(snapshot)
            MgtLiveActivityManager.sync(with: snapshot)
            WidgetCenter.shared.reloadAllTimelines()
            return (true, "Demo: \(commandLabel(command)) uygulandı.")
        }

        guard let session else {
            return (false, "Oturum bulunamadı. Lütfen MG Takip uygulamasını açın.")
        }
        guard !targetVin.isEmpty else {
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
            let msg: String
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
                msg = try await server.sendCommand(vin: targetVin, command: command, extra: extra)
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
                msg = try await client.executeCommand(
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

            applyOptimisticState(&snapshot, command: command)
            snapshot.updatedAt = Date().timeIntervalSince1970 * 1000.0
            store.saveSnapshot(snapshot)
            MgtLiveActivityManager.sync(with: snapshot)
            WidgetCenter.shared.reloadAllTimelines()
            store.enqueueUpdate(NativeSyncUpdate(
                id: UUID().uuidString,
                ts: Date().timeIntervalSince1970 * 1000.0,
                kind: "command",
                vin: targetVin,
                command: command,
                ok: true,
                message: msg
            ))
            return (true, msg)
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
        guard let session = store.loadSession(), !session.demo, !session.vin.isEmpty else {
            return (false, readStatusSummary())
        }
        var snapshot = store.loadSnapshot()
        let prevCharging = snapshot.charging == true
        let prevSoc = snapshot.soc

        do {
            let telemetry: MgtSaicTelemetry?
            if session.mode == "server" {
                let server = MgtServerClient(serverUrl: session.effectiveServerUrl, token: session.accountToken)
                if let ov = try? await server.fetchOverviewQuick(vin: session.vin, timeoutSeconds: 10) {
                    let s = ov.latestSample
                    let hz = ov.latest1hz
                    let sTs = s?.ts ?? 0
                    let hzTs = hz?.ts ?? 0
                    let hzNewer = hzTs > sTs
                    let chgInt = hzNewer ? (hz?.charging ?? s?.charging) : (s?.charging ?? hz?.charging)
                    let isCharging: Bool? = (chgInt == 0 || chgInt == 1) ? (chgInt == 1) : nil
                    let isDc: Bool = {
                        if hzNewer, let hzDc = hz?.isDc, hzDc == 0 || hzDc == 1 {
                            return hzDc == 1
                        }
                        if let code = s?.chargeCode {
                            return code == 10 || code == 11 || code == 12
                        }
                        return hz?.isDc == 1
                    }()
                    let powVal: Double? = (isCharging == false)
                        ? 0
                        : (hzNewer ? (hz?.powerKw.map { abs($0) } ?? s?.chargingPowerKw) : (s?.chargingPowerKw ?? hz?.powerKw.map { abs($0) }))
                    var t = MgtSaicTelemetry(
                        soc: hzNewer ? (hz?.soc ?? s?.soc) : (s?.soc ?? hz?.soc),
                        rangeKm: hzNewer ? (hz?.rangeKm ?? s?.rangeKm) : (s?.rangeKm ?? hz?.rangeKm),
                        locked: s?.locked,
                        climateOn: s?.climateOn,
                        charging: isCharging,
                        gunConnected: (s?.gunConnected == 0 || s?.gunConnected == 1) ? (s?.gunConnected == 1) : nil,
                        chargingPowerKw: powVal,
                        chargeRemainingMin: isCharging == false ? nil : s?.chargeRemainingMin,
                        targetSoc: s?.targetSoc,
                        isDc: isDc
                    )
                    t.lat = hzNewer ? (hz?.lat ?? s?.lat) : (s?.lat ?? hz?.lat)
                    t.lon = hzNewer ? (hz?.lon ?? s?.lon) : (s?.lon ?? hz?.lon)
                    t.heading = hzNewer ? (hz?.heading ?? s?.heading) : (s?.heading ?? hz?.heading)
                    telemetry = t
                } else {
                    telemetry = try await server.syncLatestSnapshot(vin: session.vin)
                }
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
                let nowMs = Date().timeIntervalSince1970 * 1000.0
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
                    snapshot.chargeLabel = charging ? "Şarjı durdur" : "Şarjı başlat"
                }
                if let gun = t.gunConnected { snapshot.gunConnected = gun }
                if let kw = t.chargingPowerKw { snapshot.chargingPowerKw = kw }
                if let min = t.chargeRemainingMin {
                    snapshot.chargeRemainingMin = min
                    snapshot.etaLabel = formatEta(minutes: min)
                } else if t.charging == false {
                    snapshot.etaLabel = nil
                }
                if let target = t.targetSoc { snapshot.targetSoc = target }
                snapshot.isDc = t.isDc
                snapshot.updatedAt = nowMs

                store.saveSnapshot(snapshot)
                store.setLastBackgroundRefreshAt(nowMs)
                MgtLiveActivityManager.sync(with: snapshot)
                WidgetCenter.shared.reloadAllTimelines()

                store.enqueueUpdate(NativeSyncUpdate(
                    id: UUID().uuidString,
                    ts: nowMs,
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

                checkBackgroundNotifications(
                    title: snapshot.title ?? "MG Takip",
                    vin: session.vin,
                    prevCharging: prevCharging,
                    prevSoc: prevSoc,
                    next: t,
                    prefs: session.notificationPrefs ?? MgtNotificationPrefs()
                )
            }
            return (true, readStatusSummary())
        } catch {
            return (false, error.localizedDescription)
        }
    }

    private static func applyOptimisticState(_ snapshot: inout WidgetSnapshot, command: String) {
        switch command {
        case "lock":
            snapshot.locked = 1
            snapshot.lockCommand = "unlock"
            snapshot.lockLabel = "Kilidi aç"
        case "unlock":
            snapshot.locked = 0
            snapshot.lockCommand = "lock"
            snapshot.lockLabel = "Kilitle"
        case "climate_on", "defrost":
            snapshot.climateOn = 1
            snapshot.climateCommand = "climate_off"
            snapshot.climateLabel = "Klima kapat"
        case "climate_off":
            snapshot.climateOn = 0
            snapshot.climateCommand = "climate_on"
            snapshot.climateLabel = "Klima aç"
        case "charge_start":
            snapshot.charging = true
            snapshot.chargeCommand = "charge_stop"
            snapshot.chargeLabel = "Şarjı durdur"
        case "charge_stop":
            snapshot.charging = false
            snapshot.chargeCommand = "charge_start"
            snapshot.chargeLabel = "Şarjı başlat"
            snapshot.etaLabel = nil
        default:
            break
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

    private static func formatEta(minutes: Double) -> String {
        let eta = Date().addingTimeInterval(minutes * 60)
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
