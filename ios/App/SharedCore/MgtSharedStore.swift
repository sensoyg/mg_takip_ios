import CryptoKit
import Foundation

public struct WidgetSnapshot: Codable, Sendable {
    public var empty: Bool
    public var title: String?
    public var message: String?
    public var vin: String?
    public var colourHex: String?
    public var hasCustomImage: Bool?
    public var soc: Double?
    public var rangeKm: Double?
    public var targetSoc: Double?
    public var locked: Int?
    public var climateOn: Int?
    public var charging: Bool?
    public var gunConnected: Bool?
    public var driving: Bool?
    public var chargingPowerKw: Double?
    public var chargeRemainingMin: Double?
    public var isDc: Bool?
    public var etaLabel: String?
    public var updatedAt: Double?
    public var demo: Bool?
    public var profileMode: String?
    public var lockCommand: String?
    public var lockLabel: String?
    public var lockEnabled: Bool?
    public var climateCommand: String?
    public var climateLabel: String?
    public var climateEnabled: Bool?
    public var chargeCommand: String?
    public var chargeLabel: String?
    public var chargeEnabled: Bool?
    public var savedAt: Double?

    public static var placeholder: WidgetSnapshot {
        WidgetSnapshot(
            empty: true,
            title: "MG Takip",
            message: "Uygulamayı açın"
        )
    }

    public init(
        empty: Bool,
        title: String? = nil,
        message: String? = nil,
        vin: String? = nil,
        colourHex: String? = nil,
        hasCustomImage: Bool? = nil,
        soc: Double? = nil,
        rangeKm: Double? = nil,
        targetSoc: Double? = nil,
        locked: Int? = nil,
        climateOn: Int? = nil,
        charging: Bool? = nil,
        gunConnected: Bool? = nil,
        driving: Bool? = nil,
        chargingPowerKw: Double? = nil,
        chargeRemainingMin: Double? = nil,
        isDc: Bool? = nil,
        etaLabel: String? = nil,
        updatedAt: Double? = nil,
        demo: Bool? = nil,
        profileMode: String? = nil,
        lockCommand: String? = nil,
        lockLabel: String? = nil,
        lockEnabled: Bool? = nil,
        climateCommand: String? = nil,
        climateLabel: String? = nil,
        climateEnabled: Bool? = nil,
        chargeCommand: String? = nil,
        chargeLabel: String? = nil,
        chargeEnabled: Bool? = nil,
        savedAt: Double? = nil
    ) {
        self.empty = empty
        self.title = title
        self.message = message
        self.vin = vin
        self.colourHex = colourHex
        self.hasCustomImage = hasCustomImage
        self.soc = soc
        self.rangeKm = rangeKm
        self.targetSoc = targetSoc
        self.locked = locked
        self.climateOn = climateOn
        self.charging = charging
        self.gunConnected = gunConnected
        self.driving = driving
        self.chargingPowerKw = chargingPowerKw
        self.chargeRemainingMin = chargeRemainingMin
        self.isDc = isDc
        self.etaLabel = etaLabel
        self.updatedAt = updatedAt
        self.demo = demo
        self.profileMode = profileMode
        self.lockCommand = lockCommand
        self.lockLabel = lockLabel
        self.lockEnabled = lockEnabled
        self.climateCommand = climateCommand
        self.climateLabel = climateLabel
        self.climateEnabled = climateEnabled
        self.chargeCommand = chargeCommand
        self.chargeLabel = chargeLabel
        self.chargeEnabled = chargeEnabled
        self.savedAt = savedAt
    }

    public var resolvedTitle: String {
        if let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
            return trimmed
        }
        return "MG Takip"
    }
}

public struct WidgetDiagnostics: Codable, Sendable {
    public var appGroupIdApp: String?
    public var appGroupIdWidget: String?
    public var lastWidgetTimelineAt: Double?
    public var lastWidgetTimelineStatus: String?
    public var widgetReloadTimestamps24h: [Double]
    public var bgResolvedTaskId: String?
    public var bgBundleId: String?
    public var bgBundlePrefixMatches: Bool?
    public var bgRegisterOk: Bool?
    public var bgSubmitError: String?
    public var lastBgTaskRunAt: Double?
    public var lastBgTaskResult: String?
    public var lastLiveActivityUpdateAt: Double?
    public var lastLiveActivityError: String?

    public init(
        appGroupIdApp: String? = nil,
        appGroupIdWidget: String? = nil,
        lastWidgetTimelineAt: Double? = nil,
        lastWidgetTimelineStatus: String? = nil,
        widgetReloadTimestamps24h: [Double] = [],
        bgResolvedTaskId: String? = nil,
        bgBundleId: String? = nil,
        bgBundlePrefixMatches: Bool? = nil,
        bgRegisterOk: Bool? = nil,
        bgSubmitError: String? = nil,
        lastBgTaskRunAt: Double? = nil,
        lastBgTaskResult: String? = nil,
        lastLiveActivityUpdateAt: Double? = nil,
        lastLiveActivityError: String? = nil
    ) {
        self.appGroupIdApp = appGroupIdApp
        self.appGroupIdWidget = appGroupIdWidget
        self.lastWidgetTimelineAt = lastWidgetTimelineAt
        self.lastWidgetTimelineStatus = lastWidgetTimelineStatus
        self.widgetReloadTimestamps24h = widgetReloadTimestamps24h
        self.bgResolvedTaskId = bgResolvedTaskId
        self.bgBundleId = bgBundleId
        self.bgBundlePrefixMatches = bgBundlePrefixMatches
        self.bgRegisterOk = bgRegisterOk
        self.bgSubmitError = bgSubmitError
        self.lastBgTaskRunAt = lastBgTaskRunAt
        self.lastBgTaskResult = lastBgTaskResult
        self.lastLiveActivityUpdateAt = lastLiveActivityUpdateAt
        self.lastLiveActivityError = lastLiveActivityError
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        appGroupIdApp = try? c.decodeIfPresent(String.self, forKey: .appGroupIdApp)
        appGroupIdWidget = try? c.decodeIfPresent(String.self, forKey: .appGroupIdWidget)
        lastWidgetTimelineAt = try? c.decodeIfPresent(Double.self, forKey: .lastWidgetTimelineAt)
        lastWidgetTimelineStatus = try? c.decodeIfPresent(String.self, forKey: .lastWidgetTimelineStatus)
        widgetReloadTimestamps24h = (try? c.decodeIfPresent([Double].self, forKey: .widgetReloadTimestamps24h)) ?? []
        bgResolvedTaskId = try? c.decodeIfPresent(String.self, forKey: .bgResolvedTaskId)
        bgBundleId = try? c.decodeIfPresent(String.self, forKey: .bgBundleId)
        bgBundlePrefixMatches = try? c.decodeIfPresent(Bool.self, forKey: .bgBundlePrefixMatches)
        bgRegisterOk = try? c.decodeIfPresent(Bool.self, forKey: .bgRegisterOk)
        bgSubmitError = try? c.decodeIfPresent(String.self, forKey: .bgSubmitError)
        lastBgTaskRunAt = try? c.decodeIfPresent(Double.self, forKey: .lastBgTaskRunAt)
        lastBgTaskResult = try? c.decodeIfPresent(String.self, forKey: .lastBgTaskResult)
        lastLiveActivityUpdateAt = try? c.decodeIfPresent(Double.self, forKey: .lastLiveActivityUpdateAt)
        lastLiveActivityError = try? c.decodeIfPresent(String.self, forKey: .lastLiveActivityError)
    }
}

public struct MgtNotificationPrefs: Codable, Sendable {
    public var chargeComplete: Bool
    public var automationRan: Bool
    public var commandFailed: Bool
    public var lowBattery: Bool

    public init(
        chargeComplete: Bool = true,
        automationRan: Bool = true,
        commandFailed: Bool = true,
        lowBattery: Bool = true
    ) {
        self.chargeComplete = chargeComplete
        self.automationRan = automationRan
        self.commandFailed = commandFailed
        self.lowBattery = lowBattery
    }
}

public struct BackgroundSessionConfig: Codable, Sendable {
    public var mode: String
    public var serverUrl: String
    public var vin: String
    public var vehicleTitle: String
    public var colourHex: String
    public var allowWrite: Bool
    public var allowSensitive: Bool
    public var demo: Bool
    public var targetSoc: Double?
    public var baseUri: String
    public var regionCode: String
    public var tenantId: String
    public var username: String
    public var usernameIsEmail: Bool
    public var phoneCountryCode: String?
    public var ismartPassword: String
    public var ismartToken: String
    public var tokenExpiresAt: Double?
    public var accountToken: String
    public var notificationPrefs: MgtNotificationPrefs?
    public var targetClimateTemp: Int?

    public var effectiveServerUrl: String {
        MgtServerClient.normalizeServerUrl(serverUrl) ?? MgtServerClient.defaultServerUrl
    }
}

public struct NativeSyncUpdate: Codable, Sendable {
    public var id: String
    public var ts: Double
    public var kind: String // "token" | "telemetry" | "command"
    public var vin: String?
    public var token: String?
    public var tokenExpiresAt: Double?
    public var soc: Double?
    public var rangeKm: Double?
    public var locked: Int?
    public var climateOn: Int?
    public var charging: Bool?
    public var gunConnected: Bool?
    public var chargingPowerKw: Double?
    public var chargeRemainingMin: Double?
    public var targetSoc: Double?
    public var command: String?
    public var ok: Bool?
    public var message: String?
}

public struct WidgetSendingState: Codable, Sendable {
    public var vin: String
    public var slot: String
    public var untilMs: Double
}

public final class MgtSharedStore: @unchecked Sendable {
    public static let shared = MgtSharedStore()

    private let ioQueue = DispatchQueue(label: "com.mgtakip.sharedstore.io")
    public let appGroupId: String
    private let defaults: UserDefaults
    private let baseDirectory: URL

    private let snapshotFile = "widget_snapshot.json"
    private let queueFile = "native_sync_queue.json"
    private let sessionFile = ".mgt_sess.bin"
    private let sessionKeyFile = ".mgt_sess.key"
    private let sendingKey = "mgt.widget.sending"
    private let lastBgRefreshKey = "mgt.bg.lastRefreshAt"
    private let diagnosticsKey = "mgt.diag.v1"

    private init() {
        let resolved = Self.resolveAppGroupId()
        self.appGroupId = resolved
        if let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: resolved) {
            self.baseDirectory = container.appendingPathComponent("MgtShared", isDirectory: true)
            self.defaults = UserDefaults(suiteName: resolved) ?? .standard
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.baseDirectory = appSupport.appendingPathComponent("MgtShared", isDirectory: true)
            self.defaults = .standard
        }
        try? FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
    }

    /// Reads the active App Group from `embedded.mobileprovision` so AltStore/SideStore
    /// Team ID rewrites (`group.com.mgtakip.app.<TEAM_ID>`) work automatically.
    public static func resolveAppGroupId() -> String {
        if let profileUrl = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
           let raw = try? Data(contentsOf: profileUrl),
           let text = String(data: raw, encoding: .isoLatin1),
           let start = text.range(of: "<?xml"),
           let end = text.range(of: "</plist>") {
            let plistString = String(text[start.lowerBound..<end.upperBound])
            if let plistData = plistString.data(using: .utf8),
               let plist = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any],
               let entitlements = plist["Entitlements"] as? [String: Any],
               let groups = entitlements["com.apple.security.application-groups"] as? [String],
               let first = groups.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                return first
            }
        }
        if let configured = Bundle.main.object(forInfoDictionaryKey: "MgtAppGroup") as? String,
           !configured.isEmpty {
            return configured
        }
        return "group.com.mgtakip.app"
    }

    private func fileURL(_ name: String) -> URL {
        baseDirectory.appendingPathComponent(name)
    }

    private func writeProtected(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        try data.write(to: url, options: [.atomic])
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
    }

    // MARK: - Snapshot

    public func saveSnapshot(_ snapshot: WidgetSnapshot) {
        ioQueue.sync {
            var copy = snapshot
            copy.savedAt = Date().timeIntervalSince1970 * 1000.0
            if let data = try? JSONEncoder().encode(copy) {
                try? writeProtected(data, to: fileURL(snapshotFile))
            }
        }
    }

    public func saveRawSnapshotJSON(_ json: String) {
        guard let data = json.data(using: .utf8) else { return }
        ioQueue.sync {
            try? writeProtected(data, to: fileURL(snapshotFile))
        }
    }

    public func loadSnapshot() -> WidgetSnapshot {
        ioQueue.sync {
            guard let data = try? Data(contentsOf: fileURL(snapshotFile)),
                  let snap = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else {
                return .placeholder
            }
            return snap.demo == true ? .placeholder : snap
        }
    }

    // MARK: - Vehicle Images

    private func safeVin(_ vin: String) -> String {
        let allowed = CharacterSet.alphanumerics
        return String(vin.unicodeScalars.filter { allowed.contains($0) })
    }

    public func vehicleImageURL(for vin: String) -> URL {
        fileURL("vehicle_\(safeVin(vin)).img")
    }

    public func saveVehicleImage(vin: String, dataUrl: String) throws {
        let target = vehicleImageURL(for: vin)
        if dataUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try? FileManager.default.removeItem(at: target)
            return
        }
        let encoded: String
        if let comma = dataUrl.firstIndex(of: ",") {
            encoded = String(dataUrl[dataUrl.index(after: comma)...])
        } else {
            encoded = dataUrl
        }
        guard let bytes = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters),
              !bytes.isEmpty, bytes.count <= 2_500_000 else {
            throw NSError(domain: "MgtSharedStore", code: 1, userInfo: [NSLocalizedDescriptionKey: "Geçersiz görsel verisi"])
        }
        try ioQueue.sync {
            try writeProtected(bytes, to: target)
        }
    }

    public func saveVehicleImage(data: Data?, for vin: String) {
        let target = vehicleImageURL(for: vin)
        guard let data, !data.isEmpty, data.count <= 2_500_000 else {
            ioQueue.sync {
                try? FileManager.default.removeItem(at: target)
            }
            return
        }
        ioQueue.sync {
            try? writeProtected(data, to: target)
        }
    }

    public func loadVehicleImageData(for vin: String) -> Data? {
        ioQueue.sync {
            try? Data(contentsOf: vehicleImageURL(for: vin))
        }
    }

    // MARK: - Sending state

    public func markSending(vin: String, slot: String, timeoutMs: Double = 10_000) {
        let state = WidgetSendingState(
            vin: vin,
            slot: slot,
            untilMs: Date().timeIntervalSince1970 * 1000.0 + timeoutMs
        )
        if let data = try? JSONEncoder().encode(state) {
            defaults.set(data, forKey: sendingKey)
        }
    }

    public func clearSending() {
        defaults.removeObject(forKey: sendingKey)
    }

    public func activeSendingState() -> WidgetSendingState? {
        guard let data = defaults.data(forKey: sendingKey),
              let state = try? JSONDecoder().decode(WidgetSendingState.self, from: data) else {
            return nil
        }
        if state.untilMs <= Date().timeIntervalSince1970 * 1000.0 {
            defaults.removeObject(forKey: sendingKey)
            return nil
        }
        return state
    }

    // MARK: - Background refresh timestamp

    public func setLastBackgroundRefreshAt(_ tsMs: Double) {
        defaults.set(tsMs, forKey: lastBgRefreshKey)
    }

    public func lastBackgroundRefreshAt() -> Double? {
        let val = defaults.double(forKey: lastBgRefreshKey)
        return val > 0 ? val : nil
    }

    // MARK: - Encrypted Background Session (CryptoKit AES-GCM)

    private func loadOrCreateSessionKey() throws -> SymmetricKey {
        let url = fileURL(sessionKeyFile)
        if let data = try? Data(contentsOf: url), data.count == 32 {
            return SymmetricKey(data: data)
        }
        let key = SymmetricKey(size: .bits256)
        let raw = key.withUnsafeBytes { Data($0) }
        try writeProtected(raw, to: url)
        return key
    }

    public func saveSession(_ config: BackgroundSessionConfig) throws {
        try ioQueue.sync {
            let key = try loadOrCreateSessionKey()
            let plain = try JSONEncoder().encode(config)
            let sealed = try AES.GCM.seal(plain, using: key)
            guard let combined = sealed.combined else {
                throw NSError(domain: "MgtSharedStore", code: 2, userInfo: [NSLocalizedDescriptionKey: "Oturum şifrelenemedi"])
            }
            try writeProtected(combined, to: fileURL(sessionFile))
        }
    }

    public func saveSessionJSON(_ json: String) throws {
        guard let data = json.data(using: .utf8) else { return }
        let decoded = try JSONDecoder().decode(BackgroundSessionConfig.self, from: data)
        try saveSession(decoded)
    }

    public func loadSession() -> BackgroundSessionConfig? {
        ioQueue.sync {
            guard let keyData = try? Data(contentsOf: fileURL(sessionKeyFile)),
                  keyData.count == 32,
                  let combined = try? Data(contentsOf: fileURL(sessionFile)) else {
                return nil
            }
            let key = SymmetricKey(data: keyData)
            guard let box = try? AES.GCM.SealedBox(combined: combined),
                  let plain = try? AES.GCM.open(box, using: key),
                  let config = try? JSONDecoder().decode(BackgroundSessionConfig.self, from: plain) else {
                return nil
            }
            return config.demo || config.vin.uppercased().hasPrefix("DEMO") ? nil : config
        }
    }

    public func clearSession() {
        ioQueue.sync {
            try? FileManager.default.removeItem(at: fileURL(sessionFile))
            try? FileManager.default.removeItem(at: fileURL(sessionKeyFile))
        }
    }

    // MARK: - Native Sync Queue

    public func enqueueUpdate(_ item: NativeSyncUpdate) {
        ioQueue.sync {
            var list = readQueueUnlocked()
            list.append(item)
            if list.count > 100 {
                list = Array(list.suffix(100))
            }
            if let data = try? JSONEncoder().encode(list) {
                try? writeProtected(data, to: fileURL(queueFile))
            }
        }
    }

    public func drainUpdates() -> [NativeSyncUpdate] {
        ioQueue.sync {
            let list = readQueueUnlocked()
            if !list.isEmpty {
                try? FileManager.default.removeItem(at: fileURL(queueFile))
            }
            return list
        }
    }

    private func readQueueUnlocked() -> [NativeSyncUpdate] {
        guard let data = try? Data(contentsOf: fileURL(queueFile)),
              let list = try? JSONDecoder().decode([NativeSyncUpdate].self, from: data) else {
            return []
        }
        return list
    }

    // MARK: - Notification deduplication state

    public func boolFlag(_ key: String, defaultValue: Bool) -> Bool {
        if defaults.object(forKey: key) == nil { return defaultValue }
        return defaults.bool(forKey: key)
    }

    public func setBoolFlag(_ key: String, value: Bool) {
        defaults.set(value, forKey: key)
    }

    public func doubleValue(_ key: String) -> Double {
        defaults.double(forKey: key)
    }

    public func setDoubleValue(_ key: String, value: Double) {
        defaults.set(value, forKey: key)
    }

    // MARK: - Diagnostics

    public func loadDiagnostics() -> WidgetDiagnostics {
        ioQueue.sync {
            guard let data = defaults.data(forKey: diagnosticsKey),
                  let decoded = try? JSONDecoder().decode(WidgetDiagnostics.self, from: data) else {
                return WidgetDiagnostics()
            }
            return decoded
        }
    }

    public func updateDiagnostics(_ mutate: (inout WidgetDiagnostics) -> Void) {
        ioQueue.sync {
            var diag: WidgetDiagnostics
            if let data = defaults.data(forKey: diagnosticsKey),
               let decoded = try? JSONDecoder().decode(WidgetDiagnostics.self, from: data) {
                diag = decoded
            } else {
                diag = WidgetDiagnostics()
            }
            mutate(&diag)
            let cutoff = Date().timeIntervalSince1970 * 1000.0 - 86_400_000.0
            diag.widgetReloadTimestamps24h = Array(
                diag.widgetReloadTimestamps24h
                    .filter { $0.isFinite && $0 >= cutoff }
                    .suffix(120)
            )
            if let data = try? JSONEncoder().encode(diag) {
                defaults.set(data, forKey: diagnosticsKey)
            }
        }
    }

    public func recordWidgetTimeline(
        nowMs: Double = Date().timeIntervalSince1970 * 1000.0,
        status: String,
        countedNetworkFetch: Bool,
        appGroupId: String? = nil
    ) {
        updateDiagnostics { diag in
            if let appGroupId, !appGroupId.isEmpty {
                diag.appGroupIdWidget = appGroupId
            }
            diag.lastWidgetTimelineAt = nowMs
            diag.lastWidgetTimelineStatus = status
            if countedNetworkFetch {
                diag.widgetReloadTimestamps24h.append(nowMs)
            }
        }
    }

    public func widgetReloadCountLast24h(nowMs: Double = Date().timeIntervalSince1970 * 1000.0) -> Int {
        let cutoff = nowMs - 86_400_000.0
        return loadDiagnostics().widgetReloadTimestamps24h.filter { $0.isFinite && $0 >= cutoff }.count
    }
}
