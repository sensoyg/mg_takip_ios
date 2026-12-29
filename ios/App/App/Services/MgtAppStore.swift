import ActivityKit
import Foundation
import Observation
import SwiftUI
import UIKit
import UserNotifications
import WidgetKit

enum MgtRoute: Hashable {
    case control
    case climate
    case charge
    case location
    case tripsHistory
    case batteryReports
    case drive
    case charts
    case schedule
    case settings
}

enum MgtSheet: String, Identifiable {
    case vehicleInfo
    case setup
    case privacy
    case legacyWeb

    var id: String { rawValue }
}

@Observable
@MainActor
final class MgtAppStore {
    // MARK: - Observable State
    var isBooting = true
    var profile = MgtProfile()
    var serverUrl: String = MgtServerClient.defaultServerUrl
    var vehicles: [MgtVehicle] = []
    var customVehicleNames: [String: String] = [:]
    var savedPlaces: [MgtSavedPlace] = []
    var selectedVin: String = ""
    var settings = MgtPollSettings()
    var samplesByVin: [String: [MgtSample]] = [:]
    var locationsByVin: [String: MgtVehicleLocation] = [:]
    var automations: [MgtAutomation] = []
    var quickAction: MgtQuickAction?
    var chargeCosts: [String: MgtChargeCostMeta] = [:]
    var customImages: [String: UIImage] = [:]
    var notificationPrefs = MgtNotificationPrefs()

    // Self-hosted /api/v1/* state
    var serverOverview: MgtServerOverview?
    var serverTrips: [MgtServerTrip] = []
    var serverCharges: [MgtServerCharge] = []
    var serverHealth: MgtServerHealthReport?
    var serverSettings: MgtServerSettings?
    var serverWeightedEnergyPriceTry: Double?
    var serverDeviceKeys: [MgtServerDeviceKey] = []
    var serverBackups: [MgtServerBackup] = []
    var isLoadingServerData = false
    var serverError: String?

    var navigationPath: [MgtRoute] = []
    var activeSheet: MgtSheet?
    var isRefreshing = false
    var isLocationRefreshing = false
    var sendingSlots: Set<String> = []
    var lastPollAt: Double?
    var nextPollAt: Double?
    var lastError: String?
    var toast: MgtToast?
    var targetClimateTemp: Int = 22
    var notificationsGranted = false
    var liveActivitiesEnabled = false

    // MARK: - Private
    private let db = MgtLocalDatabase.shared
    private let shared = MgtSharedStore.shared
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private var pollTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var meta: [String: Any] = [:]

    // MARK: - Computed Properties
    var isDemo: Bool { settings.demo }

    var currentServerUrl: String {
        MgtServerClient.normalizeServerUrl(serverUrl) ?? MgtServerClient.defaultServerUrl
    }

    var isServerMode: Bool {
        !isDemo && profile.mode == "server" && !MgtKeychain.get("account_token").isEmpty
    }

    var isSignedIn: Bool {
        if isDemo { return true }
        if profile.ismart != nil { return true }
        if profile.mode == "server", !MgtKeychain.get("account_token").isEmpty { return true }
        return false
    }

    var visibleVehicles: [MgtVehicle] {
        vehicles
            .filter { ($0.active ?? 1) == 1 && (isDemo ? $0.isDemo : !$0.isDemo) }
            .map { applyCustomName(to: $0) }
    }

    var currentVehicle: MgtVehicle? {
        if let match = visibleVehicles.first(where: { $0.vin == selectedVin }) {
            return match
        }
        return visibleVehicles.first
    }

    var currentSamples: [MgtSample] {
        guard let vin = currentVehicle?.vin else { return [] }
        return samplesByVin[vin] ?? []
    }

    var rawCurrentSample: MgtSample? {
        currentSamples.last
    }

    var currentSample: MgtSample? {
        MgtSample.coalesceLastValid(samples: currentSamples)
    }

    var effectiveSample: MgtSample? {
        currentSample
    }

    var currentLocation: MgtVehicleLocation? {
        guard let vin = currentVehicle?.vin else { return nil }
        if let stored = locationsByVin[vin], MgtSaicClient.isValidCoordinate(lat: stored.lat, lon: stored.lon) {
            return stored
        }
        if let sample = currentSamples.reversed().first(where: { MgtSaicClient.isValidCoordinate(lat: $0.lat, lon: $0.lon) }),
           let lat = sample.lat, let lon = sample.lon {
            return MgtVehicleLocation(
                lat: lat,
                lon: lon,
                ts: sample.ts,
                heading: nil,
                speedKmh: sample.speedKmh,
                source: sample.source
            )
        }
        return nil
    }

    var currentCustomImage: UIImage? {
        guard let vin = currentVehicle?.vin else { return nil }
        return customImages[vin]
    }

    func makeServerClient(token: String? = nil) -> MgtServerClient {
        MgtServerClient(serverUrl: currentServerUrl, token: token ?? MgtKeychain.get("account_token"))
    }

    // MARK: - Boot & Persistence

    func boot() async {
        loadFromDatabase()
        drainNativeUpdates()
        await refreshSystemStatus()
        syncSharedBridgeAndWidget()
        startForegroundLoop()
        isBooting = false
        if isSignedIn && !isDemo {
            await refreshNow(force: false)
            if isServerMode {
                await refreshServerData()
            }
        }
    }

    private func loadFromDatabase() {
        if let raw = db.getKv("local.profile"), let data = raw.data(using: .utf8),
           let decoded = try? decoder.decode(MgtProfile.self, from: data) {
            profile = decoded
        }
        if let raw = db.getKv("local.vehicles"), let data = raw.data(using: .utf8),
           let decoded = try? decoder.decode([MgtVehicle].self, from: data) {
            vehicles = decoded
        }
        if let raw = db.getKv("local.settings"), let data = raw.data(using: .utf8),
           let decoded = try? decoder.decode(MgtPollSettings.self, from: data) {
            settings = decoded
        }
        if let raw = db.getKv("local.automations"), let data = raw.data(using: .utf8),
           let decoded = try? decoder.decode([MgtAutomation].self, from: data) {
            automations = decoded
        }
        if let raw = db.getKv("local.quick"), let data = raw.data(using: .utf8),
           let decoded = try? decoder.decode(MgtQuickAction.self, from: data) {
            quickAction = decoded
        }
        if let raw = db.getKv("local.meta"), let data = raw.data(using: .utf8),
           let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            meta = obj
            if let sel = obj["selectedVin"] as? String, !sel.isEmpty {
                selectedVin = sel
            }
            if let savedUrl = obj["serverUrl"] as? String,
               let normalized = MgtServerClient.normalizeServerUrl(savedUrl) {
                serverUrl = normalized
            }
            if let namesDict = obj["customVehicleNames"] as? [String: String] {
                var normalizedNames: [String: String] = [:]
                for (vin, label) in namesDict {
                    let cleanVin = vin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                    let cleanLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleanVin.isEmpty, !cleanLabel.isEmpty {
                        normalizedNames[cleanVin] = cleanLabel
                    }
                }
                customVehicleNames = normalizedNames
            }
            if let placesObj = obj["savedPlaces"],
               let placesData = try? JSONSerialization.data(withJSONObject: placesObj),
               let decodedPlaces = try? decoder.decode([MgtSavedPlace].self, from: placesData) {
                savedPlaces = decodedPlaces
            }
            for (k, v) in obj {
                if k.hasPrefix("lastLocation."),
                   let subData = try? JSONSerialization.data(withJSONObject: v),
                   let loc = try? decoder.decode(MgtVehicleLocation.self, from: subData) {
                    locationsByVin[String(k.dropFirst("lastLocation.".count))] = loc
                }
                if k.hasPrefix("chargeCost."),
                   let subData = try? JSONSerialization.data(withJSONObject: v),
                   let cost = try? decoder.decode(MgtChargeCostMeta.self, from: subData) {
                    chargeCosts[String(k.dropFirst("chargeCost.".count))] = cost
                }
            }
            if let prefsObj = obj["notificationPrefs"],
               let pData = try? JSONSerialization.data(withJSONObject: prefsObj),
               let prefs = try? decoder.decode(MgtNotificationPrefs.self, from: pData) {
                notificationPrefs = prefs
            }
        }

        // Load user uploaded custom vehicle photos (if any)
        if let raw = db.getKv("local.vehicleImages"), let data = raw.data(using: .utf8),
           let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: String] {
            for (vin, dataUrl) in dict {
                if let comma = dataUrl.firstIndex(of: ","),
                   let imgData = Data(base64Encoded: String(dataUrl[dataUrl.index(after: comma)...])),
                   let ui = UIImage(data: imgData) {
                    customImages[vin] = ui
                }
            }
        }

        // Load samples grouped by VIN
        var grouped: [String: [MgtSample]] = [:]
        for json in db.loadSamplesJson() {
            if let data = json.data(using: .utf8),
               let sample = try? decoder.decode(MgtSample.self, from: data) {
                grouped[sample.vin, default: []].append(sample)
            }
        }
        for key in grouped.keys {
            grouped[key]?.sort { $0.ts < $1.ts }
        }
        samplesByVin = grouped

        if selectedVin.isEmpty, let first = visibleVehicles.first {
            selectedVin = first.vin
        }
        if let vin = currentVehicle?.vin,
           let savedTemp = meta["climateTemp.local.\(vin)"] as? NSNumber {
            targetClimateTemp = min(33, max(17, savedTemp.intValue))
        }
        lastPollAt = currentSample?.ts
    }

    private func persistProfile() {
        if let data = try? encoder.encode(profile), let s = String(data: data, encoding: .utf8) {
            db.setKv("local.profile", value: s)
        }
    }

    private func persistVehicles() {
        if let data = try? encoder.encode(vehicles), let s = String(data: data, encoding: .utf8) {
            db.setKv("local.vehicles", value: s)
        }
    }

    private func persistSettings() {
        if let data = try? encoder.encode(settings), let s = String(data: data, encoding: .utf8) {
            db.setKv("local.settings", value: s)
        }
    }

    private func persistMeta() {
        if let data = try? JSONSerialization.data(withJSONObject: meta), let s = String(data: data, encoding: .utf8) {
            db.setKv("local.meta", value: s)
        }
    }

    private func persistAutomations() {
        if let data = try? encoder.encode(automations), let s = String(data: data, encoding: .utf8) {
            db.setKv("local.automations", value: s)
        }
    }

    private func persistQuickAction() {
        if let quickAction, let data = try? encoder.encode(quickAction), let s = String(data: data, encoding: .utf8) {
            db.setKv("local.quick", value: s)
        } else {
            db.removeKv("local.quick")
        }
    }

    private func saveSample(_ sample: MgtSample, persistLocation: Bool) {
        if persistLocation, let lat = sample.lat, let lon = sample.lon,
           MgtSaicClient.isValidCoordinate(lat: lat, lon: lon) {
            let loc = MgtVehicleLocation(lat: lat, lon: lon, ts: sample.ts, heading: nil, speedKmh: sample.speedKmh, source: sample.source)
            saveLocation(vin: sample.vin, loc: loc)
        }

        var stored = sample
        if !settings.saveLocations && !isDemo {
            stored.lat = nil
            stored.lon = nil
        }

        var list = samplesByVin[sample.vin] ?? []
        if let idx = list.firstIndex(where: { Int64($0.ts) == Int64(stored.ts) }) {
            list[idx] = stored
        } else {
            list.append(stored)
            list.sort { $0.ts < $1.ts }
        }
        samplesByVin[sample.vin] = list

        if let data = try? encoder.encode(stored), let s = String(data: data, encoding: .utf8) {
            db.upsertSamples([(vin: stored.vin, ts: Int64(stored.ts), json: s)])
        }
    }

    private func saveLocation(vin: String, loc: MgtVehicleLocation) {
        locationsByVin[vin] = loc
        if let data = try? encoder.encode(loc),
           let obj = try? JSONSerialization.jsonObject(with: data) {
            meta["lastLocation.\(vin)"] = obj
            persistMeta()
        }
    }

    func selectVehicle(_ vin: String) {
        guard vin != selectedVin else { return }
        CarHaptics.selection()
        selectedVin = vin
        meta["selectedVin"] = vin
        persistMeta()
        if let savedTemp = meta["climateTemp.local.\(vin)"] as? NSNumber {
            targetClimateTemp = min(33, max(17, savedTemp.intValue))
        }
        syncSharedBridgeAndWidget()
    }

    // MARK: - Auth & Modes

    func connectLocalIsmart(
        region: MgtRegion,
        username: String,
        password: String,
        isEmail: Bool,
        phoneCountryCode: String?
    ) async throws {
        let trimmed = isEmail
            ? username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            : String(username.filter(\.isNumber).drop(while: { $0 == "0" }))
        guard !trimmed.isEmpty, !password.isEmpty else {
            throw MgtSaicError.authFailed("Kullanıcı adı ve şifre gerekli.")
        }
        let code = isEmail ? nil : (phoneCountryCode?.isEmpty == false ? phoneCountryCode! : "+90")

        let client = MgtSaicClient(
            baseUri: region.baseUri,
            regionCode: region.regionCode,
            tenantId: region.tenantId,
            username: trimmed,
            password: password,
            usernameIsEmail: isEmail,
            phoneCountryCode: code
        )
        var newExpires: Double?
        client.onTokenUpdated = { tok, exp in
            MgtKeychain.set("ismart_token", value: tok)
            newExpires = exp
        }
        try await client.login()
        let list = try await client.listVehicles()
        guard !list.isEmpty else {
            throw MgtSaicError.rejected("Bu iSmart hesabına bağlı araç bulunamadı.")
        }

        MgtKeychain.set("ismart_password", value: password)
        MgtKeychain.set("ismart_token", value: client.token)

        let now = Date().timeIntervalSince1970 * 1000.0
        profile.mode = "local"
        profile.localOnly = true
        profile.ismart = MgtIsmartAccount(
            username: trimmed,
            usernameIsEmail: isEmail,
            phoneCountryCode: code,
            region: region.rawValue,
            status: "ok",
            lastError: nil,
            lastLoginAt: now,
            tokenExpiresAt: newExpires,
            hasPassword: true
        )
        settings.demo = false

        var mapped = vehicles.filter { $0.isDemo }
        for info in list {
            mapped.append(
                MgtVehicle(
                    vin: info.vin,
                    accountId: trimmed,
                    name: info.name,
                    brand: info.brandName,
                    model: info.modelName,
                    modelYear: info.modelYear,
                    colour: info.colorName,
                    series: info.series,
                    active: 1
                )
            )
        }
        vehicles = mapped
        selectedVin = list[0].vin
        meta["selectedVin"] = selectedVin
        persistProfile()
        persistVehicles()
        persistSettings()
        persistMeta()
        CarHaptics.success()
        showToast("iSmart hesabı bağlandı.")
        await refreshNow(force: true)
    }

    func setServerUrl(_ rawUrl: String) throws {
        guard let normalized = MgtServerClient.normalizeServerUrl(rawUrl) else {
            throw MgtSaicError.network("Geçersiz sunucu adresi.")
        }
        serverUrl = normalized
        meta["serverUrl"] = normalized
        persistMeta()
        syncSharedBridgeAndWidget()
    }

    func connectServer(serverUrl: String, email: String, password: String) async throws {
        try await loginServer(serverUrl: serverUrl, email: email, password: password)
    }

    func loginServer(serverUrl: String? = nil, email: String, password: String) async throws {
        let resolvedUrl: String
        if let raw = serverUrl, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let normalized = MgtServerClient.normalizeServerUrl(raw) else {
                throw MgtSaicError.network("Geçersiz sunucu adresi.")
            }
            resolvedUrl = normalized
        } else {
            resolvedUrl = currentServerUrl
        }
        let client = MgtServerClient(serverUrl: resolvedUrl)
        let res = try await client.login(email: email, password: password)
        guard let token = res.token else {
            throw MgtSaicError.authFailed("Sunucu oturum anahtarı alınamadı.")
        }
        let previousUrl = self.serverUrl
        MgtKeychain.set("account_token", value: token)
        self.serverUrl = resolvedUrl
        meta["serverUrl"] = resolvedUrl
        if previousUrl != resolvedUrl {
            clearServerState()
        }
        profile.mode = "server"
        profile.localOnly = false
        profile.email = res.email
        profile.userId = res.userId
        profile.isAdmin = res.isAdmin
        profile.frozen = res.frozen
        profile.lastLoginAt = Date().timeIntervalSince1970 * 1000.0
        profile.serverCursor = nil
        settings.demo = false
        persistProfile()
        persistSettings()
        persistMeta()
        CarHaptics.success()
        await refreshNow(force: true)
        await refreshServerData()
    }

    func registerServer(serverUrl: String? = nil, email: String, password: String, confirm: String) async throws -> Bool {
        let resolvedUrl: String
        if let raw = serverUrl, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let normalized = MgtServerClient.normalizeServerUrl(raw) else {
                throw MgtSaicError.network("Geçersiz sunucu adresi.")
            }
            resolvedUrl = normalized
        } else {
            resolvedUrl = currentServerUrl
        }
        let client = MgtServerClient(serverUrl: resolvedUrl)
        let res = try await client.register(email: email, password: password, confirm: confirm)
        if res.pending {
            return true
        }
        guard let token = res.token else {
            throw MgtSaicError.authFailed("Kayıt tamamlanamadı.")
        }
        MgtKeychain.set("account_token", value: token)
        self.serverUrl = resolvedUrl
        meta["serverUrl"] = resolvedUrl
        clearServerState()
        profile.mode = "server"
        profile.localOnly = false
        profile.email = res.email
        profile.userId = res.userId
        profile.isAdmin = res.isAdmin
        profile.frozen = res.frozen
        profile.serverCursor = nil
        settings.demo = false
        persistProfile()
        persistSettings()
        persistMeta()
        await refreshNow(force: true)
        await refreshServerData()
        return false
    }

    func startDemoMode() {
        CarHaptics.light()
        settings.demo = true
        for dv in MgtDemoFactory.demoVehicles {
            if !vehicles.contains(where: { $0.vin == dv.vin }) {
                vehicles.append(dv)
            }
            if (samplesByVin[dv.vin] ?? []).count < 10 {
                let generated = MgtDemoFactory.generateSamples(vin: dv.vin, days: 21)
                samplesByVin[dv.vin] = generated
                let rows = generated.compactMap { s -> (String, Int64, String)? in
                    guard let data = try? encoder.encode(s), let str = String(data: data, encoding: .utf8) else { return nil }
                    return (s.vin, Int64(s.ts), str)
                }
                db.upsertSamples(rows)
                if let last = generated.last, let lat = last.lat, let lon = last.lon {
                    saveLocation(vin: dv.vin, loc: MgtVehicleLocation(lat: lat, lon: lon, ts: last.ts, heading: nil, speedKmh: last.speedKmh, source: "demo"))
                }
            }
        }
        selectedVin = MgtDemoFactory.demoVehicles[0].vin
        meta["selectedVin"] = selectedVin
        persistVehicles()
        persistSettings()
        persistMeta()
        navigationPath = []
        lastPollAt = currentSample?.ts
        syncSharedBridgeAndWidget()
    }

    func exitDemoMode() {
        settings.demo = false
        persistSettings()
        selectedVin = visibleVehicles.first?.vin ?? ""
        navigationPath = []
        syncSharedBridgeAndWidget()
    }

    func logout() {
        CarHaptics.warning()
        pollTask?.cancel()
        pollTask = nil
        MgtKeychain.clearAll()
        db.clearAll()
        shared.clearSession()
        profile = MgtProfile()
        serverUrl = MgtServerClient.defaultServerUrl
        vehicles = []
        customVehicleNames = [:]
        savedPlaces = []
        selectedVin = ""
        settings = MgtPollSettings()
        samplesByVin = [:]
        locationsByVin = [:]
        automations = []
        quickAction = nil
        chargeCosts = [:]
        customImages = [:]
        clearServerState()
        meta = [:]
        navigationPath = []
        activeSheet = nil
        lastPollAt = nil
        lastError = nil
        syncSharedBridgeAndWidget()
    }

    private func clearServerState() {
        serverOverview = nil
        serverTrips = []
        serverCharges = []
        serverHealth = nil
        serverSettings = nil
        serverWeightedEnergyPriceTry = nil
        serverDeviceKeys = []
        serverBackups = []
        serverError = nil
        isLoadingServerData = false
    }

    // MARK: - Telemetry & Location Refresh

    func refreshNow(force: Bool = true) async {
        if isRefreshing { return }
        isRefreshing = true
        defer { isRefreshing = false }

        if isDemo {
            if let vin = currentVehicle?.vin {
                let latest = MgtDemoFactory.generateSamples(vin: vin, days: 0).last
                if let latest {
                    saveSample(latest, persistLocation: true)
                    lastPollAt = latest.ts
                }
            }
            syncSharedBridgeAndWidget()
            return
        }

        if profile.mode == "server" {
            await syncServer()
            return
        }

        await pollLocalIsmart(force: force)
    }

    private func pollLocalIsmart(force: Bool) async {
        guard let account = profile.ismart else { return }
        let password = MgtKeychain.get("ismart_password")
        guard !password.isEmpty else {
            lastError = "iSmart şifresi bulunamadı."
            return
        }
        let region = MgtRegion.resolve(account.region)
        let client = MgtSaicClient(
            baseUri: region.baseUri,
            regionCode: region.regionCode,
            tenantId: region.tenantId,
            username: account.username,
            password: password,
            usernameIsEmail: account.usernameIsEmail,
            phoneCountryCode: account.phoneCountryCode,
            token: MgtKeychain.get("ismart_token")
        )
        client.onTokenUpdated = { [weak self] tok, exp in
            MgtKeychain.set("ismart_token", value: tok)
            Task { @MainActor in
                self?.profile.ismart?.tokenExpiresAt = exp
                self?.persistProfile()
            }
        }

        var hadError: String?
        for vehicle in visibleVehicles {
            let previous = samplesByVin[vehicle.vin]?.last
            do {
                let t = try await client.fetchStatusAndCharging(vin: vehicle.vin)
                let nowMs = Date().timeIntervalSince1970 * 1000.0
                let sample = sampleFromTelemetry(vin: vehicle.vin, ts: nowMs, t: t)
                saveSample(sample, persistLocation: true)
                if let lat = t.lat, let lon = t.lon, MgtSaicClient.isValidCoordinate(lat: lat, lon: lon) {
                    saveLocation(
                        vin: vehicle.vin,
                        loc: MgtVehicleLocation(lat: lat, lon: lon, ts: nowMs, heading: t.heading, speedKmh: t.speedKmh, source: t.source)
                    )
                }
                lastPollAt = nowMs
                nextPollAt = nowMs + Double(max(2, settings.idleMin)) * 60_000.0
                notifyTransitionIfNeeded(vehicle: vehicle, prev: previous, next: sample)
            } catch MgtSaicError.authFailed(let msg) {
                profile.ismart?.status = "auth_failed"
                profile.ismart?.lastError = msg
                persistProfile()
                hadError = msg
                break
            } catch {
                hadError = error.localizedDescription
            }
        }
        lastError = hadError
        if hadError == nil {
            profile.ismart?.status = "ok"
            profile.ismart?.lastError = nil
            persistProfile()
        } else if force {
            showToast(hadError!, isError: true)
        }
        syncSharedBridgeAndWidget()
    }

    private func syncServer() async {
        let token = MgtKeychain.get("account_token")
        guard !token.isEmpty else { return }
        let client = makeServerClient(token: token)
        do {
            let json = try await client.syncRaw(since: profile.serverCursor)
            if let email = json["email"] as? String { profile.email = email }
            if let uid = json["userId"] as? String { profile.userId = uid }
            if let admin = json["isAdmin"] as? Bool { profile.isAdmin = admin }
            if let frozen = json["frozen"] as? Bool { profile.frozen = frozen }
            if let cursor = json["cursor"] as? String { profile.serverCursor = cursor }
            profile.serverSyncedAt = Date().timeIntervalSince1970 * 1000.0
            persistProfile()

            if let vArr = json["vehicles"],
               let vData = try? JSONSerialization.data(withJSONObject: vArr),
               let decoded = try? decoder.decode([MgtVehicle].self, from: vData) {
                vehicles = decoded
                persistVehicles()
                if selectedVin.isEmpty || !visibleVehicles.contains(where: { $0.vin == selectedVin }) {
                    selectedVin = visibleVehicles.first?.vin ?? ""
                }
            }
            if let sObj = json["settings"],
               let sData = try? JSONSerialization.data(withJSONObject: sObj),
               let decoded = try? decoder.decode(MgtPollSettings.self, from: sData) {
                settings = decoded
                persistSettings()
            }
            if let samplesArr = json["samples"],
               let sData = try? JSONSerialization.data(withJSONObject: samplesArr),
               let decoded = try? decoder.decode([MgtSample].self, from: sData) {
                for s in decoded {
                    saveSample(s, persistLocation: true)
                }
            }
            lastPollAt = currentSample?.ts ?? Date().timeIntervalSince1970 * 1000.0
            lastError = nil
            syncSharedBridgeAndWidget()
        } catch {
            lastError = error.localizedDescription
            showToast(error.localizedDescription, isError: true)
        }
    }

    func refreshLocation() async {
        guard let vehicle = currentVehicle, !isLocationRefreshing else { return }
        isLocationRefreshing = true
        defer { isLocationRefreshing = false }

        if isDemo {
            let nowMs = Date().timeIntervalSince1970 * 1000.0
            let sample = MgtDemoFactory.generateSamples(vin: vehicle.vin, days: 0, nowMs: nowMs).last
            if let sample, let lat = sample.lat, let lon = sample.lon {
                saveLocation(vin: vehicle.vin, loc: MgtVehicleLocation(lat: lat, lon: lon, ts: nowMs, heading: nil, speedKmh: sample.speedKmh, source: "demo"))
                CarHaptics.success()
                showToast("Araç konumu güncellendi.")
            }
            return
        }

        if profile.mode == "server" {
            await syncServer()
            if currentLocation != nil {
                CarHaptics.success()
                showToast("Konum sunucudan yenilendi.")
            }
            return
        }

        guard let account = profile.ismart else { return }
        let password = MgtKeychain.get("ismart_password")
        guard !password.isEmpty else {
            showToast("iSmart şifresi bulunamadı.", isError: true)
            return
        }
        let region = MgtRegion.resolve(account.region)
        let client = MgtSaicClient(
            baseUri: region.baseUri,
            regionCode: region.regionCode,
            tenantId: region.tenantId,
            username: account.username,
            password: password,
            usernameIsEmail: account.usernameIsEmail,
            phoneCountryCode: account.phoneCountryCode,
            token: MgtKeychain.get("ismart_token")
        )
        do {
            let raw = try await client.fetchStatusRaw(vin: vehicle.vin)
            let gps = MgtSaicClient.decodeGps(from: raw.status)
            if let lat = gps.lat, let lon = gps.lon {
                saveLocation(
                    vin: vehicle.vin,
                    loc: MgtVehicleLocation(
                        lat: lat,
                        lon: lon,
                        ts: Date().timeIntervalSince1970 * 1000.0,
                        heading: gps.heading,
                        speedKmh: gps.speedKmh,
                        source: raw.source
                    )
                )
                CarHaptics.success()
                showToast("Araç konumu güncellendi.")
            } else {
                showToast("Araç şu an GPS konumu bildirmiyor (kapalı otoparkta veya uykuda olabilir).", isError: true)
            }
        } catch {
            CarHaptics.error()
            showToast(error.localizedDescription, isError: true)
        }
    }

    // MARK: - Commands

    func sendCommand(
        _ command: String,
        temperatureC: Int? = nil,
        seatLeft: Int? = nil,
        seatRight: Int? = nil,
        steeringHeat: Int? = nil,
        targetSoc: Int? = nil,
        currentLimitA: Int? = nil,
        slot: String? = nil
    ) async {
        guard let vehicle = currentVehicle else { return }
        guard settings.allowWrite else {
            showToast("Yazma izni kapalı. Ayarlar'dan açın.", isError: true)
            return
        }
        let sensitive: Set<String> = ["unlock", "tailgate", "find_car"]
        if sensitive.contains(command) && !settings.allowSensitive {
            showToast("Hassas komut izni kapalı. Ayarlar'dan açın.", isError: true)
            return
        }

        let effectiveSlot = slot ?? command
        sendingSlots.insert(effectiveSlot)
        CarHaptics.medium()
        defer { sendingSlots.remove(effectiveSlot) }

        if let temp = temperatureC {
            targetClimateTemp = min(33, max(17, temp))
            meta["climateTemp.local.\(vehicle.vin)"] = targetClimateTemp
            persistMeta()
        }

        if isDemo {
            try? await Task.sleep(nanoseconds: 350_000_000)
            applyOptimisticState(
                vin: vehicle.vin,
                command: command,
                targetSoc: targetSoc,
                currentLimitA: currentLimitA,
                seatLeft: seatLeft,
                seatRight: seatRight,
                steeringHeat: steeringHeat
            )
            CarHaptics.success()
            showToast("Demo: \(commandLabel(command)) uygulandı.")
            syncSharedBridgeAndWidget()
            return
        }

        do {
            let msg: String
            if profile.mode == "server" {
                let server = makeServerClient()
                var extra: [String: String] = [:]
                if let temperatureC { extra["temperature"] = String(temperatureC) }
                if let seatLeft { extra["seatLeft"] = String(seatLeft) }
                if let seatRight { extra["seatRight"] = String(seatRight) }
                if let steeringHeat {
                    let normalized = steeringHeat > 0 ? "1" : "0"
                    extra["steeringHeat"] = normalized
                    if command == "steering_wheel_heat", extra["seatLeft"] == nil {
                        extra["seatLeft"] = normalized
                    }
                } else if command == "steering_wheel_heat", let seatLeft {
                    extra["steeringHeat"] = seatLeft > 0 ? "1" : "0"
                }
                if let targetSoc { extra["targetSoc"] = String(targetSoc) }
                if let currentLimitA { extra["currentLimitA"] = String(currentLimitA) }
                msg = try await server.sendCommand(vin: vehicle.vin, command: command, extra: extra)
            } else {
                guard let account = profile.ismart else {
                    throw MgtSaicError.authFailed("iSmart hesabı bağlı değil.")
                }
                let region = MgtRegion.resolve(account.region)
                let client = MgtSaicClient(
                    baseUri: region.baseUri,
                    regionCode: region.regionCode,
                    tenantId: region.tenantId,
                    username: account.username,
                    password: MgtKeychain.get("ismart_password"),
                    usernameIsEmail: account.usernameIsEmail,
                    phoneCountryCode: account.phoneCountryCode,
                    token: MgtKeychain.get("ismart_token")
                )
                client.onTokenUpdated = { [weak self] tok, exp in
                    MgtKeychain.set("ismart_token", value: tok)
                    Task { @MainActor in
                        self?.profile.ismart?.tokenExpiresAt = exp
                        self?.persistProfile()
                    }
                }
                msg = try await client.executeCommand(
                    vin: vehicle.vin,
                    command: command,
                    temperatureC: temperatureC ?? targetClimateTemp,
                    seatLeft: seatLeft ?? (currentSample?.seatHeatLeft ?? 0),
                    seatRight: seatRight ?? (currentSample?.seatHeatRight ?? 0),
                    steeringHeat: steeringHeat,
                    targetSoc: targetSoc ?? 80,
                    currentLimitA: currentLimitA ?? 0
                )
            }
            applyOptimisticState(
                vin: vehicle.vin,
                command: command,
                targetSoc: targetSoc,
                currentLimitA: currentLimitA,
                seatLeft: seatLeft,
                seatRight: seatRight,
                steeringHeat: steeringHeat
            )
            CarHaptics.success()
            showToast(msg)
            syncSharedBridgeAndWidget()
        } catch {
            CarHaptics.error()
            showToast(error.localizedDescription, isError: true)
        }
    }

    private func applyOptimisticState(
        vin: String,
        command: String,
        targetSoc: Int?,
        currentLimitA: Int?,
        seatLeft: Int?,
        seatRight: Int?,
        steeringHeat: Int?
    ) {
        guard var sample = samplesByVin[vin]?.last else { return }
        sample.ts = Date().timeIntervalSince1970 * 1000.0
        switch command {
        case "lock": sample.locked = 1
        case "unlock": sample.locked = 0
        case "climate_on", "defrost": sample.climateOn = 1
        case "climate_off": sample.climateOn = 0
        case "charge_start": sample.charging = 1
        case "charge_stop": sample.charging = 0; sample.chargingPowerKw = nil
        case "target_soc": if let targetSoc { sample.targetSoc = Double(targetSoc) }
        case "charge_current": if let currentLimitA { sample.chargeCurrentLimitA = currentLimitA }
        case "battery_heat_on": sample.batteryHeat = 1
        case "battery_heat_off": sample.batteryHeat = 0
        case "heated_seats":
            if let seatLeft { sample.seatHeatLeft = seatLeft }
            if let seatRight { sample.seatHeatRight = seatRight }
        case "steering_wheel_heat":
            if let val = steeringHeat ?? seatLeft { sample.steeringHeat = val > 0 ? 1 : 0 }
        default: break
        }
        saveSample(sample, persistLocation: false)
    }

    // MARK: - Automations & Quick Action

    func runQuickAction() async {
        guard let quickAction else { return }
        for action in quickAction.actions {
            await sendCommand(
                action.type,
                temperatureC: action.temperature,
                seatLeft: action.seatLeft,
                seatRight: action.seatRight,
                targetSoc: action.targetSoc,
                currentLimitA: action.currentLimitA,
                slot: "quick"
            )
        }
    }

    func saveQuickAction(_ action: MgtQuickAction?) {
        quickAction = action
        persistQuickAction()
        showToast(action == nil ? "Hızlı başlat kaldırıldı." : "Hızlı başlat kaydedildi.")
    }

    func saveAutomation(_ rule: MgtAutomation) {
        var copy = rule
        if let idx = automations.firstIndex(where: { $0.id == copy.id }) {
            automations[idx] = copy
        } else {
            let nextId = (automations.map(\.id).max() ?? 0) + 1
            copy.id = nextId
            copy.createdAt = Date().timeIntervalSince1970 * 1000.0
            automations.append(copy)
        }
        persistAutomations()
        CarHaptics.success()
        showToast("Otomasyon kaydedildi.")
    }

    func toggleAutomation(id: Int) {
        guard let idx = automations.firstIndex(where: { $0.id == id }) else { return }
        automations[idx].enabled.toggle()
        persistAutomations()
    }

    func deleteAutomation(id: Int) {
        automations.removeAll { $0.id == id }
        persistAutomations()
    }

    // MARK: - Settings, Photos & Costs

    func updateSettings(_ mutate: (inout MgtPollSettings) -> Void) {
        mutate(&settings)
        persistSettings()
        syncSharedBridgeAndWidget()
    }

    func saveNotificationPrefs(_ prefs: MgtNotificationPrefs) {
        notificationPrefs = prefs
        if let data = try? encoder.encode(prefs), let obj = try? JSONSerialization.jsonObject(with: data) {
            meta["notificationPrefs"] = obj
            persistMeta()
        }
        syncSharedBridgeAndWidget()
    }

    func saveChargeCost(vin: String, sessionStart: Double, energyKwh: Double?, unitPrice: Double?) {
        let key = "\(vin).\(Int64(sessionStart.rounded()))"
        let item = MgtChargeCostMeta(energyKwh: energyKwh, unitPrice: unitPrice)
        chargeCosts[key] = item
        if let data = try? encoder.encode(item), let obj = try? JSONSerialization.jsonObject(with: data) {
            meta["chargeCost.\(key)"] = obj
            persistMeta()
        }
        showToast("Şarj maliyeti kaydedildi.")
    }

    func chargeCost(for session: MgtChargeSession) -> MgtChargeCostMeta? {
        chargeCosts["\(session.vin).\(Int64(session.startTs.rounded()))"]
    }

    func setCustomVehicleImage(_ data: Data?) {
        guard let vin = currentVehicle?.vin else { return }
        if let data, let ui = UIImage(data: data) {
            customImages[vin] = ui
            if let jpeg = ui.jpegData(compressionQuality: 0.85) {
                shared.saveVehicleImage(data: jpeg, for: vin)
                var storedDict: [String: String] = [:]
                if let raw = db.getKv("local.vehicleImages"), let rawData = raw.data(using: .utf8),
                   let existing = (try? JSONSerialization.jsonObject(with: rawData)) as? [String: String] {
                    storedDict = existing
                }
                storedDict[vin] = "data:image/jpeg;base64,\(jpeg.base64EncodedString())"
                if let out = try? JSONSerialization.data(withJSONObject: storedDict),
                   let str = String(data: out, encoding: .utf8) {
                    db.setKv("local.vehicleImages", value: str)
                }
            }
            showToast("Araç fotoğrafı kaydedildi.")
        } else {
            customImages.removeValue(forKey: vin)
            shared.saveVehicleImage(data: nil, for: vin)
            if let raw = db.getKv("local.vehicleImages"), let rawData = raw.data(using: .utf8),
               var existing = (try? JSONSerialization.jsonObject(with: rawData)) as? [String: String] {
                existing.removeValue(forKey: vin)
                if let out = try? JSONSerialization.data(withJSONObject: existing),
                   let str = String(data: out, encoding: .utf8) {
                    db.setKv("local.vehicleImages", value: str)
                }
            }
            showToast("Özel araç fotoğrafı kaldırıldı.")
        }
        syncSharedBridgeAndWidget()
    }

    func pruneOldSamples() {
        let cutoff = Int64(Date().timeIntervalSince1970 * 1000.0) - Int64(settings.retentionDays) * 86_400_000
        db.pruneSamples(olderThanTs: cutoff)
        for key in samplesByVin.keys {
            samplesByVin[key]?.removeAll { Int64($0.ts) < cutoff }
        }
        showToast("Eski ölçümler temizlendi.")
    }

    func clearLocalCache() {
        db.clearSamples()
        samplesByVin = [:]
        showToast("Yerel önbellek temizlendi.")
    }

    func requestNotificationsPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])
        await refreshSystemStatus()
    }

    func refreshSystemStatus() async {
        let settingsObj = await UNUserNotificationCenter.current().notificationSettings()
        notificationsGranted = settingsObj.authorizationStatus == .authorized || settingsObj.authorizationStatus == .provisional
        liveActivitiesEnabled = ActivityAuthorizationInfo().areActivitiesEnabled
    }

    // MARK: - Vehicle Display Name & Saved Places

    private func normalizedVinKey(_ vin: String) -> String {
        vin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private func applyCustomName(to vehicle: MgtVehicle) -> MgtVehicle {
        guard let custom = customVehicleNames[normalizedVinKey(vehicle.vin)], !custom.isEmpty else {
            return vehicle
        }
        var copy = vehicle
        copy.name = custom
        return copy
    }

    func customDisplayName(for vin: String) -> String {
        customVehicleNames[normalizedVinKey(vin)] ?? ""
    }

    func setVehicleDisplayName(_ name: String, for vin: String) {
        let key = normalizedVinKey(vin)
        guard !key.isEmpty else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            customVehicleNames.removeValue(forKey: key)
            showToast("Araç adı varsayılana döndürüldü.")
        } else {
            customVehicleNames[key] = String(trimmed.prefix(40))
            showToast("Araç adı güncellendi.")
        }
        if customVehicleNames.isEmpty {
            meta.removeValue(forKey: "customVehicleNames")
        } else {
            meta["customVehicleNames"] = customVehicleNames
        }
        persistMeta()
        CarHaptics.success()
        syncSharedBridgeAndWidget()
    }

    private func persistSavedPlaces() {
        if savedPlaces.isEmpty {
            meta.removeValue(forKey: "savedPlaces")
        } else if let data = try? encoder.encode(savedPlaces),
                  let obj = try? JSONSerialization.jsonObject(with: data) {
            meta["savedPlaces"] = obj
        }
        persistMeta()
    }

    func addSavedPlace(_ place: MgtSavedPlace) {
        let cleanName = place.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty,
              MgtSaicClient.isValidCoordinate(lat: place.lat, lon: place.lon) else {
            showToast("Geçerli yer adı ve koordinat girin.", isError: true)
            return
        }
        let clean = MgtSavedPlace(
            id: place.id,
            name: String(cleanName.prefix(40)),
            lat: place.lat,
            lon: place.lon,
            radiusM: max(10, place.radiusM.isFinite ? place.radiusM : 150),
            icon: place.icon.isEmpty ? "mappin.circle.fill" : place.icon
        )
        savedPlaces.append(clean)
        persistSavedPlaces()
        CarHaptics.success()
        showToast("Kayıtlı yer eklendi.")
    }

    func updateSavedPlace(_ place: MgtSavedPlace) {
        guard let idx = savedPlaces.firstIndex(where: { $0.id == place.id }) else { return }
        let cleanName = place.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty,
              MgtSaicClient.isValidCoordinate(lat: place.lat, lon: place.lon) else {
            showToast("Geçerli yer adı ve koordinat girin.", isError: true)
            return
        }
        savedPlaces[idx] = MgtSavedPlace(
            id: place.id,
            name: String(cleanName.prefix(40)),
            lat: place.lat,
            lon: place.lon,
            radiusM: max(10, place.radiusM.isFinite ? place.radiusM : 150),
            icon: place.icon.isEmpty ? "mappin.circle.fill" : place.icon
        )
        persistSavedPlaces()
        CarHaptics.success()
        showToast("Kayıtlı yer güncellendi.")
    }

    func deleteSavedPlace(id: String) {
        let before = savedPlaces.count
        savedPlaces.removeAll { $0.id == id }
        guard savedPlaces.count != before else { return }
        persistSavedPlaces()
        showToast("Kayıtlı yer silindi.")
    }

    func matchingSavedPlace(lat: Double, lon: Double) -> MgtSavedPlace? {
        savedPlaces.matchingPlace(lat: lat, lon: lon)
    }

    func resolvePlaceName(lat: Double, lon: Double) -> String? {
        if let place = savedPlaces.matchingPlace(lat: lat, lon: lon) {
            return place.name
        }
        return MgtGeocodeCache.shared.cachedName(lat: lat, lon: lon)
    }

    func resolvePlaceNameAsync(lat: Double, lon: Double) async -> String {
        if let place = savedPlaces.matchingPlace(lat: lat, lon: lon) {
            return place.name
        }
        return await MgtGeocodeCache.shared.resolve(lat: lat, lon: lon)
    }

    // MARK: - Self-Hosted Server Data & Admin (/api/v1/*)

    private nonisolated static func safeFetchOverview(client: MgtServerClient, vin: String?) async -> Result<MgtServerOverview, Error> {
        do { return .success(try await client.fetchOverview(vin: vin)) }
        catch { return .failure(error) }
    }

    private nonisolated static func safeFetchTrips(client: MgtServerClient, vin: String?) async -> Result<[MgtServerTrip], Error> {
        do { return .success(try await client.fetchTrips(vin: vin, limit: 500)) }
        catch { return .failure(error) }
    }

    private nonisolated static func safeFetchCharges(client: MgtServerClient, vin: String?) async -> Result<[MgtServerCharge], Error> {
        do { return .success(try await client.fetchCharges(vin: vin, limit: 500)) }
        catch { return .failure(error) }
    }

    private nonisolated static func safeFetchHealth(client: MgtServerClient, vin: String?, months: Int) async -> Result<MgtServerHealthReport, Error> {
        do { return .success(try await client.fetchHealth(vin: vin, months: months)) }
        catch { return .failure(error) }
    }

    private nonisolated static func safeFetchSettings(client: MgtServerClient) async -> Result<MgtServerSettingsResponse, Error> {
        do { return .success(try await client.fetchSettings()) }
        catch { return .failure(error) }
    }

    func refreshServerData(months: Int = 12) async {
        guard isServerMode, !isLoadingServerData else { return }
        isLoadingServerData = true
        defer { isLoadingServerData = false }

        let client = makeServerClient()
        let vin = currentVehicle?.vin
        let clampedMonths = min(60, max(1, months))

        async let ovRes = Self.safeFetchOverview(client: client, vin: vin)
        async let tripsRes = Self.safeFetchTrips(client: client, vin: vin)
        async let chargesRes = Self.safeFetchCharges(client: client, vin: vin)
        async let healthRes = Self.safeFetchHealth(client: client, vin: vin, months: clampedMonths)
        async let settingsRes = Self.safeFetchSettings(client: client)

        let (ov, tr, ch, he, se) = await (ovRes, tripsRes, chargesRes, healthRes, settingsRes)
        var firstError: String?

        switch ov {
        case .success(let val):
            serverOverview = val
            serverWeightedEnergyPriceTry = val.totals.weightedEnergyPriceTry
        case .failure(let err):
            if firstError == nil { firstError = err.localizedDescription }
        }
        switch tr {
        case .success(let val):
            serverTrips = val
        case .failure(let err):
            if firstError == nil { firstError = err.localizedDescription }
        }
        switch ch {
        case .success(let val):
            serverCharges = val
        case .failure(let err):
            if firstError == nil { firstError = err.localizedDescription }
        }
        switch he {
        case .success(let val):
            serverHealth = val
            serverWeightedEnergyPriceTry = val.weightedEnergyPriceTry
        case .failure(let err):
            if firstError == nil { firstError = err.localizedDescription }
        }
        switch se {
        case .success(let val):
            serverSettings = val.settings
            serverWeightedEnergyPriceTry = val.weightedEnergyPriceTry
            let syncedMin = MgtPollSettings.clampMinTripDistance(val.settings.minTripDistanceKm)
            if settings.minTripDistanceKm != syncedMin {
                settings.minTripDistanceKm = syncedMin
                persistSettings()
            }
        case .failure(let err):
            if firstError == nil { firstError = err.localizedDescription }
        }

        serverError = firstError
    }

    func fetchTripDetail(id: String, maxPoints: Int = 360) async throws -> MgtServerTripDetailResponse {
        try await makeServerClient().fetchTripDetail(tripId: id, maxPoints: maxPoints)
    }

    func fetchChargeDetail(id: String, maxPoints: Int = 360) async throws -> MgtServerChargeDetailResponse {
        try await makeServerClient().fetchChargeDetail(chargeId: id, maxPoints: maxPoints)
    }

    func compareCharges(idA: String, idB: String) async throws -> MgtServerChargeCompareResponse {
        try await makeServerClient().compareCharges(idA: idA, idB: idB)
    }

    func updateChargeCost(
        id: String,
        costTry: Double? = nil,
        unitPriceTry: Double? = nil,
        currency: String = "TRY"
    ) async throws -> MgtServerCharge {
        let updated = try await makeServerClient().updateChargeCost(
            chargeId: id,
            costTry: costTry,
            unitPriceTry: unitPriceTry,
            currency: currency
        )
        if let idx = serverCharges.firstIndex(where: { $0.id == updated.id }) {
            serverCharges[idx] = updated
        }
        CarHaptics.success()
        showToast("Şarj maliyeti güncellendi.")
        return updated
    }

    func updateServerSettings(_ patch: MgtServerSettingsPatch) async throws -> MgtServerSettings {
        let res = try await makeServerClient().patchSettings(patch)
        serverSettings = res.settings
        serverWeightedEnergyPriceTry = res.weightedEnergyPriceTry
        let clampedMin = MgtPollSettings.clampMinTripDistance(res.settings.minTripDistanceKm)
        if settings.minTripDistanceKm != clampedMin {
            settings.minTripDistanceKm = clampedMin
            persistSettings()
        }
        serverError = nil
        if patch.minTripDistanceKm != nil || patch.acPriceTry != nil || patch.dcPriceTry != nil {
            await refreshServerData()
        }
        CarHaptics.success()
        showToast("Sunucu ayarları güncellendi.")
        return res.settings
    }

    func updateMinTripDistance(_ km: Double) async {
        let clamped = MgtPollSettings.clampMinTripDistance(km)
        settings.minTripDistanceKm = clamped
        persistSettings()
        syncSharedBridgeAndWidget()
        guard isServerMode else { return }
        do {
            _ = try await updateServerSettings(MgtServerSettingsPatch(minTripDistanceKm: clamped))
        } catch {
            serverError = error.localizedDescription
            CarHaptics.error()
            showToast(error.localizedDescription, isError: true)
        }
    }

    func refreshDeviceKeys() async {
        guard isServerMode else { return }
        do {
            serverDeviceKeys = try await makeServerClient().fetchDeviceKeys()
            serverError = nil
        } catch {
            serverError = error.localizedDescription
        }
    }

    func createDeviceKey(label: String, vin: String? = nil) async throws -> MgtServerCreatedDeviceKey {
        let created = try await makeServerClient().createDeviceKey(label: label, vin: vin)
        await refreshDeviceKeys()
        CarHaptics.success()
        showToast("Cihaz anahtarı oluşturuldu.")
        return created
    }

    func revokeDeviceKey(id: String) async throws {
        try await makeServerClient().revokeDeviceKey(id: id)
        await refreshDeviceKeys()
        CarHaptics.success()
        showToast("Cihaz anahtarı iptal edildi.")
    }

    func refreshBackups() async {
        guard isServerMode else { return }
        do {
            serverBackups = try await makeServerClient().fetchBackups()
            serverError = nil
        } catch {
            serverError = error.localizedDescription
        }
    }

    func runBackup() async throws -> MgtServerRunBackupResponse {
        let res = try await makeServerClient().runBackup()
        serverBackups = res.backups
        CarHaptics.success()
        showToast("Yedek oluşturuldu.")
        return res
    }

    // MARK: - Deep Links

    func handleDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == "mgtakip" else { return }
        let host = (url.host ?? "").lowercased()
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let param: (String) -> String? = { name in items.first(where: { $0.name == name })?.value }

        if host == "open" {
            let path = (param("path") ?? "/").lowercased()
            switch path {
            case "/kontrol": navigationPath = [.control]
            case "/klima": navigationPath = [.climate]
            case "/sarj", "/charging": navigationPath = [.charge]
            case "/konum", "/location": navigationPath = [.location]
            case "/surus", "/driving", "/drive", "/trips", "/history", "/gecmis": navigationPath = [.tripsHistory]
            case "/grafik", "/charts", "/reports", "/raporlar", "/battery", "/batarya": navigationPath = [.batteryReports]
            case "/schedule", "/automation": navigationPath = [.schedule]
            case "/settings": navigationPath = [.settings]
            default: navigationPath = []
            }
        } else if host == "widget", let cmd = param("command"), !cmd.isEmpty {
            Task {
                await sendCommand(cmd, slot: cmd)
            }
        } else if host == "voice" {
            let cmd = (param("command") ?? "").lowercased()
            if cmd.contains("hizli") || cmd.contains("eylem") {
                Task {
                    await runQuickAction()
                }
            }
        }
    }

    // MARK: - Shared Store, Widget & Live Activity Sync

    private func drainNativeUpdates() {
        let updates = shared.drainUpdates()
        guard !updates.isEmpty else { return }
        for u in updates {
            if u.kind == "token", let tok = u.token, !tok.isEmpty {
                MgtKeychain.set("ismart_token", value: tok)
                profile.ismart?.tokenExpiresAt = u.tokenExpiresAt
                persistProfile()
            } else if u.kind == "telemetry", let vin = u.vin {
                var s = samplesByVin[vin]?.last ?? MgtSample(vin: vin, ts: u.ts, source: "live")
                s.ts = u.ts
                if let v = u.soc { s.soc = v }
                if let v = u.rangeKm { s.rangeKm = v }
                if let v = u.locked { s.locked = v }
                if let v = u.climateOn { s.climateOn = v }
                if let v = u.charging { s.charging = v ? 1 : 0 }
                if let v = u.gunConnected { s.gunConnected = v ? 1 : 0 }
                if let v = u.chargingPowerKw { s.chargingPowerKw = v }
                if let v = u.chargeRemainingMin { s.chargeRemainingMin = v }
                if let v = u.targetSoc { s.targetSoc = v }
                saveSample(s, persistLocation: false)
            }
        }
    }

    func syncSharedBridgeAndWidget() {
        guard let vehicle = currentVehicle, let sample = currentSample else {
            shared.saveSnapshot(.placeholder)
            WidgetCenter.shared.reloadAllTimelines()
            return
        }

        let etaLabel: String? = {
            guard sample.isCharging, let min = sample.chargeRemainingMin, min > 0 else { return nil }
            let target = Date(timeIntervalSinceNow: min * 60.0)
            return CarFormatters.timeHHmm.string(from: target)
        }()

        let snapshot = WidgetSnapshot(
            empty: false,
            title: vehicle.displayTitle,
            vin: vehicle.vin,
            colourHex: "#000000",
            hasCustomImage: customImages[vehicle.vin] != nil,
            soc: sample.soc,
            rangeKm: sample.rangeKm,
            targetSoc: sample.targetSoc,
            locked: sample.locked,
            climateOn: sample.climateOn,
            charging: sample.isCharging,
            gunConnected: sample.gunConnected == 1,
            driving: sample.isMoving,
            chargingPowerKw: sample.chargingPowerKw,
            chargeRemainingMin: sample.chargeRemainingMin,
            isDc: sample.isDcCharge,
            etaLabel: etaLabel,
            updatedAt: sample.ts,
            demo: isDemo,
            profileMode: profile.mode,
            lockCommand: sample.locked == 1 ? "unlock" : "lock",
            lockLabel: sample.locked == 1 ? "Kilidi aç" : "Kilitle",
            lockEnabled: settings.allowWrite && (sample.locked != 1 || settings.allowSensitive),
            climateCommand: sample.climateOn == 1 ? "climate_off" : "climate_on",
            climateLabel: sample.climateOn == 1 ? "Klima kapat" : "Klima aç",
            climateEnabled: settings.allowWrite,
            chargeCommand: sample.isCharging ? "charge_stop" : "charge_start",
            chargeLabel: sample.isCharging ? "Durdur" : "Şarj başlat",
            chargeEnabled: settings.allowWrite && (sample.isCharging || sample.gunConnected == 1)
        )
        shared.saveSnapshot(snapshot)
        MgtLiveActivityManager.sync(with: snapshot)
        WidgetCenter.shared.reloadAllTimelines()

        let region = MgtRegion.resolve(profile.ismart?.region)
        if isSignedIn {
            let cfg = BackgroundSessionConfig(
                mode: profile.mode,
                serverUrl: currentServerUrl,
                vin: vehicle.vin,
                vehicleTitle: vehicle.displayTitle,
                colourHex: "#000000",
                allowWrite: settings.allowWrite,
                allowSensitive: settings.allowSensitive,
                demo: isDemo,
                targetSoc: sample.targetSoc,
                baseUri: region.baseUri,
                regionCode: region.regionCode,
                tenantId: region.tenantId,
                username: profile.ismart?.username ?? "",
                usernameIsEmail: profile.ismart?.usernameIsEmail ?? true,
                phoneCountryCode: profile.ismart?.phoneCountryCode,
                ismartPassword: MgtKeychain.get("ismart_password"),
                ismartToken: MgtKeychain.get("ismart_token"),
                tokenExpiresAt: profile.ismart?.tokenExpiresAt,
                accountToken: MgtKeychain.get("account_token"),
                notificationPrefs: notificationPrefs
            )
            try? shared.saveSession(cfg)
        }
    }

    // MARK: - Helpers

    private func startForegroundLoop() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                guard let self, !Task.isCancelled, self.isSignedIn, !self.isDemo, !self.settings.dataPaused else { continue }
                await self.refreshNow(force: false)
            }
        }
    }

    private func sampleFromTelemetry(vin: String, ts: Double, t: MgtSaicTelemetry) -> MgtSample {
        MgtSample(
            vin: vin,
            ts: ts,
            source: t.source,
            statusTs: t.statusTs,
            soc: t.soc,
            rangeKm: t.rangeKm,
            fuelPct: t.fuelPct,
            fuelRangeKm: t.fuelRangeKm,
            odometerKm: t.odometerKm,
            auxV: t.auxV,
            extTempC: t.extTempC,
            intTempC: t.intTempC,
            tyreFlBar: t.tyreFlBar,
            tyreFrBar: t.tyreFrBar,
            tyreRlBar: t.tyreRlBar,
            tyreRrBar: t.tyreRrBar,
            locked: t.locked,
            doorsOpen: t.doorsOpen,
            windowsOpen: t.windowsOpen,
            doorsOpenMask: t.doorsOpenMask,
            windowsOpenMask: t.windowsOpenMask,
            bonnetOpen: t.bonnetOpen,
            bootOpen: t.bootOpen,
            sunroofOpen: t.sunroofOpen,
            handbrake: t.handbrake,
            engineOn: t.engineOn,
            powerMode: t.powerMode,
            speedKmh: t.speedKmh,
            journeyId: t.journeyId,
            journeyDistanceKm: t.journeyDistanceKm,
            climateOn: t.climateOn,
            seatHeatLeft: t.seatHeatLeft,
            seatHeatRight: t.seatHeatRight,
            steeringHeat: t.steeringHeat,
            charging: t.charging.map { $0 ? 1 : 0 },
            chargeCode: t.chargeCode,
            gunConnected: t.gunConnected.map { $0 ? 1 : 0 },
            chargingPowerKw: t.chargingPowerKw,
            chargingVoltageV: t.chargingVoltageV,
            chargingCurrentA: t.chargingCurrentA,
            chargeAcVoltageV: t.chargeAcVoltageV,
            chargeAcCurrentA: t.chargeAcCurrentA,
            chargeRequestedCurrentA: t.chargeRequestedCurrentA,
            chargeCurrentLimitA: t.chargeCurrentLimitA,
            batteryHeat: t.batteryHeat,
            chargeRemainingMin: t.chargeRemainingMin,
            targetSoc: t.targetSoc,
            chargingDurationMin: t.chargingDurationMin,
            mileageSinceChargeKm: t.mileageSinceChargeKm,
            energySinceChargeKwh: t.energySinceChargeKwh,
            batteryCapacityKwh: t.batteryCapacityKwh,
            lat: t.lat,
            lon: t.lon
        )
    }

    private func notifyTransitionIfNeeded(vehicle: MgtVehicle, prev: MgtSample?, next: MgtSample) {
        guard let prev else { return }
        if notificationPrefs.chargeComplete && prev.isCharging && !next.isCharging && (next.soc ?? 0) >= 75 {
            postLocalNotification(
                id: "mgt.charge.done.\(vehicle.vin)",
                title: vehicle.displayTitle,
                body: "Şarj tamamlandı · %\(Int((next.soc ?? 0).rounded()))"
            )
        }
        if notificationPrefs.lowBattery, let soc = next.soc, let prevSoc = prev.soc, prevSoc >= 20, soc < 20 {
            postLocalNotification(
                id: "mgt.lowbat.\(vehicle.vin)",
                title: vehicle.displayTitle,
                body: "Düşük batarya uyarısı: %\(Int(soc.rounded()))"
            )
        }
    }

    private func postLocalNotification(id: String, title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    func showToast(_ message: String, isError: Bool = false) {
        toastTask?.cancel()
        withAnimation(CarTheme.spring) {
            toast = MgtToast(message: message, isError: isError)
        }
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(CarTheme.spring) {
                self?.toast = nil
            }
        }
    }

    private func commandLabel(_ command: String) -> String {
        switch command {
        case "lock": return "Kilitleme"
        case "unlock": return "Kilit açma"
        case "tailgate": return "Bagaj"
        case "climate_on": return "Klima açma"
        case "climate_off": return "Klima kapatma"
        case "defrost": return "Ön cam çözme"
        case "heated_seats": return "Koltuk ısıtma"
        case "heated_seats_rear": return "Arka koltuk ısıtma"
        case "steering_wheel_heat": return "Direksiyon ısıtma"
        case "charge_start": return "Şarj başlatma"
        case "charge_stop": return "Şarj durdurma"
        case "find_car": return "Korna + far"
        case "battery_heat_on": return "Pil ısıtma açma"
        case "battery_heat_off": return "Pil ısıtma kapatma"
        default: return "Komut"
        }
    }
}
