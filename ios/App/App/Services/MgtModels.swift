import CoreLocation
import Foundation

// MARK: - SAIC Regions

enum MgtRegion: String, CaseIterable, Identifiable, Codable, Sendable {
    case tr = "TR"
    case eu = "EU"
    case au = "AU"
    case br = "BR"
    case il = "IL"
    case th = "TH"
    case cn = "CN"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .tr: return "Türkiye"
        case .eu: return "Avrupa"
        case .au: return "Avustralya"
        case .br: return "Brezilya"
        case .il: return "İsrail"
        case .th: return "Tayland"
        case .cn: return "Çin"
        }
    }

    var baseUri: String {
        switch self {
        case .tr: return "https://gateway-mg-tr.soimt.com/api.app/v1/"
        case .eu: return "https://gateway-mg-eu.soimt.com/api.app/v1/"
        case .au: return "https://gateway-mg-au.soimt.com/api.app/v1/"
        case .br: return "https://gateway-mg-br.soimt.com/api.app/v1/"
        case .il: return "https://gateway-mg-il.soimt.com/api.app/v1/"
        case .th: return "https://gateway-mg-th.soimt.com/api.app/v1/"
        case .cn: return "https://tap-cn.soimt.com/api.app/v1/"
        }
    }

    var regionCode: String { rawValue.lowercased() }
    var tenantId: String { "459771" }

    static func resolve(_ raw: String?) -> MgtRegion {
        MgtRegion(rawValue: (raw ?? "TR").uppercased()) ?? .tr
    }
}

// MARK: - Persistent Store Models (Exact JSON Compatibility with existing SQLite DB)

struct MgtIsmartAccount: Codable, Sendable {
    var username: String
    var usernameIsEmail: Bool
    var phoneCountryCode: String?
    var region: String
    var status: String
    var lastError: String?
    var lastLoginAt: Double?
    var tokenExpiresAt: Double?
    var hasPassword: Bool
}

struct MgtProfile: Codable, Sendable {
    var mode: String = "local" // "local" | "server"
    var localOnly: Bool = false
    var email: String?
    var userId: String?
    var isAdmin: Bool = false
    var createdAt: Double?
    var lastLoginAt: Double?
    var ismart: MgtIsmartAccount?
    var frozen: Bool = false
    var frozenEmail: String?
    var serverSyncedAt: Double?
    var serverCursor: String?

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = (try? c.decodeIfPresent(String.self, forKey: .mode)) ?? "local"
        localOnly = (try? c.decodeIfPresent(Bool.self, forKey: .localOnly)) ?? false
        email = try? c.decodeIfPresent(String.self, forKey: .email)
        userId = try? c.decodeIfPresent(String.self, forKey: .userId)
        isAdmin = (try? c.decodeIfPresent(Bool.self, forKey: .isAdmin)) ?? false
        createdAt = try? c.decodeIfPresent(Double.self, forKey: .createdAt)
        lastLoginAt = try? c.decodeIfPresent(Double.self, forKey: .lastLoginAt)
        ismart = try? c.decodeIfPresent(MgtIsmartAccount.self, forKey: .ismart)
        frozen = (try? c.decodeIfPresent(Bool.self, forKey: .frozen)) ?? false
        frozenEmail = try? c.decodeIfPresent(String.self, forKey: .frozenEmail)
        serverSyncedAt = try? c.decodeIfPresent(Double.self, forKey: .serverSyncedAt)
        serverCursor = try? c.decodeIfPresent(String.self, forKey: .serverCursor)
    }
}

struct MgtVehicle: Codable, Identifiable, Hashable, Sendable {
    var vin: String
    var accountId: String?
    var name: String?
    var brand: String?
    var model: String?
    var modelYear: String?
    var colour: String?
    var series: String?
    var active: Int?
    var capabilities: MgtVehicleCapabilities? = nil

    var id: String { vin }

    static func == (lhs: MgtVehicle, rhs: MgtVehicle) -> Bool {
        lhs.vin == rhs.vin &&
            lhs.accountId == rhs.accountId &&
            lhs.name == rhs.name &&
            lhs.brand == rhs.brand &&
            lhs.model == rhs.model &&
            lhs.modelYear == rhs.modelYear &&
            lhs.colour == rhs.colour &&
            lhs.series == rhs.series &&
            lhs.active == rhs.active &&
            lhs.capabilities == rhs.capabilities
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(vin)
        hasher.combine(name)
        hasher.combine(model)
        hasher.combine(series)
        hasher.combine(active)
    }

    var displayTitle: String {
        if let n = name?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty {
            return n
        }
        let parts = [brand, model].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if !parts.isEmpty {
            return parts.joined(separator: " ")
        }
        return "MG \(vin.suffix(6))"
    }

    var isDemo: Bool {
        vin.uppercased().hasPrefix("DEMO")
    }

    var isMg4Series: Bool {
        let s = (series ?? "").uppercased()
        let m = (model ?? "").uppercased()
        let n = (name ?? "").uppercased()
        return s.hasPrefix("EH32") || m.contains("MG4") || n.contains("MG4")
    }

    var hasSunroof: Bool? {
        if let cap = capabilities?.sunroof { return cap }
        return isMg4Series ? false : nil
    }

    var supportsRemoteWindows: Bool? {
        if let cap = capabilities?.remoteWindows { return cap }
        return isMg4Series ? false : nil
    }

    var hasEpb: Bool {
        if let cap = capabilities?.epb { return cap }
        let s = (series ?? "").uppercased()
        return isMg4Series || s.hasPrefix("AH4EM") || s.hasPrefix("MZS3E") || s.hasPrefix("EC32") || s.hasPrefix("EP2") || s.hasPrefix("ZS EV")
    }

    var isComfortTrim: Bool {
        let s = (series ?? "").lowercased()
        let m = (model ?? "").lowercased()
        return s.contains("comfort") || m.contains("comfort")
    }

    var isLuxuryTrim: Bool {
        let s = (series ?? "").lowercased()
        return s.contains("luxury") || s.contains("trophy") || s.contains("exclusive")
    }

    var climateRange: ClosedRange<Int> {
        17...33
    }
}

struct MgtPollSettings: Codable, Sendable {
    var idleMin: Int = 15
    var idleOff: Bool = false
    var chargingMin: Int = 2
    var chargingOff: Bool = false
    var poweredMin: Int = 2
    var poweredOff: Bool = false
    var holidayMin: Int = 120
    var holiday: Bool = false
    var quietEnabled: Bool = false
    var quietStart: String = "23:00"
    var quietEnd: String = "07:00"
    var retentionDays: Int = 365
    var cacheWatchMin: Int = 2
    var pressureUnit: String = "bar" // "bar" | "psi" | "kPa"
    var allowWrite: Bool = true
    var allowSensitive: Bool = true
    var shareWithAdmin: Bool = false
    var dataPaused: Bool = false
    var saveLocations: Bool = false
    var demo: Bool = false
    var minTripDistanceKm: Double = 0.3

    static func clampMinTripDistance(_ km: Double) -> Double {
        guard km.isFinite else { return 0.3 }
        return min(50.0, max(0.0, km))
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        idleMin = (try? c.decodeIfPresent(Int.self, forKey: .idleMin)) ?? 15
        idleOff = (try? c.decodeIfPresent(Bool.self, forKey: .idleOff)) ?? false
        chargingMin = (try? c.decodeIfPresent(Int.self, forKey: .chargingMin)) ?? 2
        chargingOff = (try? c.decodeIfPresent(Bool.self, forKey: .chargingOff)) ?? false
        poweredMin = (try? c.decodeIfPresent(Int.self, forKey: .poweredMin)) ?? 2
        poweredOff = (try? c.decodeIfPresent(Bool.self, forKey: .poweredOff)) ?? false
        holidayMin = (try? c.decodeIfPresent(Int.self, forKey: .holidayMin)) ?? 120
        holiday = (try? c.decodeIfPresent(Bool.self, forKey: .holiday)) ?? false
        quietEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .quietEnabled)) ?? false
        quietStart = (try? c.decodeIfPresent(String.self, forKey: .quietStart)) ?? "23:00"
        quietEnd = (try? c.decodeIfPresent(String.self, forKey: .quietEnd)) ?? "07:00"
        retentionDays = (try? c.decodeIfPresent(Int.self, forKey: .retentionDays)) ?? 365
        cacheWatchMin = (try? c.decodeIfPresent(Int.self, forKey: .cacheWatchMin)) ?? 2
        pressureUnit = (try? c.decodeIfPresent(String.self, forKey: .pressureUnit)) ?? "bar"
        allowWrite = (try? c.decodeIfPresent(Bool.self, forKey: .allowWrite)) ?? true
        allowSensitive = (try? c.decodeIfPresent(Bool.self, forKey: .allowSensitive)) ?? true
        shareWithAdmin = (try? c.decodeIfPresent(Bool.self, forKey: .shareWithAdmin)) ?? false
        dataPaused = (try? c.decodeIfPresent(Bool.self, forKey: .dataPaused)) ?? false
        saveLocations = (try? c.decodeIfPresent(Bool.self, forKey: .saveLocations)) ?? false
        demo = (try? c.decodeIfPresent(Bool.self, forKey: .demo)) ?? false
        let rawMinDist = (try? c.decodeIfPresent(Double.self, forKey: .minTripDistanceKm)) ?? 0.3
        minTripDistanceKm = Self.clampMinTripDistance(rawMinDist)
    }
}

struct MgtSample: Codable, Identifiable, Sendable {
    var vin: String
    var ts: Double
    var source: String
    var statusTs: Double?
    var soc: Double?
    var rangeKm: Double?
    var fuelPct: Double?
    var fuelRangeKm: Double?
    var odometerKm: Double?
    var auxV: Double?
    var extTempC: Double?
    var intTempC: Double?
    var tyreFlBar: Double?
    var tyreFrBar: Double?
    var tyreRlBar: Double?
    var tyreRrBar: Double?
    var locked: Int?
    var doorsOpen: Int?
    var windowsOpen: Int?
    var doorsOpenMask: Int?
    var windowsOpenMask: Int?
    var bonnetOpen: Int?
    var bootOpen: Int?
    var sunroofOpen: Int?
    var handbrake: Int?
    var engineOn: Int?
    var powerMode: Int?
    var speedKmh: Double?
    var journeyId: Int?
    var journeyDistanceKm: Double?
    var climateOn: Int?
    var seatHeatLeft: Int?
    var seatHeatRight: Int?
    var steeringHeat: Int?
    var charging: Int?
    var chargeCode: Int?
    var gunConnected: Int?
    var chargingPowerKw: Double?
    var chargingVoltageV: Double?
    var chargingCurrentA: Double?
    var chargeAcVoltageV: Double?
    var chargeAcCurrentA: Double?
    var chargeRequestedCurrentA: Double?
    var chargeCurrentLimitA: Int?
    var batteryHeat: Int?
    var chargeRemainingMin: Double?
    var targetSoc: Double?
    var chargingDurationMin: Double?
    var mileageSinceChargeKm: Double?
    var energySinceChargeKwh: Double?
    var batteryCapacityKwh: Double?
    var lat: Double?
    var lon: Double?
    var heading: Double? = nil
    var battTempC: Double? = nil
    var sohPct: Double? = nil
    var tyreFlTempC: Double? = nil
    var tyreFrTempC: Double? = nil
    var tyreRlTempC: Double? = nil
    var tyreRrTempC: Double? = nil
    var driveMode: String? = nil
    var regenLevel: String? = nil
    var hvacSetpointC: Double? = nil
    var hvacFanLevel: Int? = nil
    var hvacAcOn: Int? = nil
    var hvacAutoOn: Int? = nil
    var hvacEcoOn: Int? = nil
    var hvacLoopMode: Int? = nil
    var hvacDefrostFront: Int? = nil
    var hvacDefrostRear: Int? = nil
    var hvacAirFlow: Int? = nil
    var chargePortLocked: Int? = nil
    var gear: String? = nil
    var inPark: Int? = nil
    var onePedal: Int? = nil
    var acCurrentCode: Int? = nil
    var chargeCurrentLimitLabel: String? = nil
    var sensorTs: [String: Double]? = nil

    func observedAt(_ field: String) -> Double? {
        if let value = sensorTs?[field] { return value > 0 ? value : nil }
        if source == "cached" || source == "live" {
            if let time = statusTs, time > 0 { return time < 1e12 ? time * 1000 : time }
            if source == "cached" { return nil }
        }
        return ts > 0 ? ts : nil
    }

    mutating func stamp(_ field: String, _ time: Double?) {
        if sensorTs == nil { sensorTs = [:] }
        sensorTs?[field] = time ?? 0
    }

    var id: String { "\(vin)-\(Int64(ts))" }
    var isCharging: Bool { charging == 1 }
    var isDcCharge: Bool { chargeCode == 10 || chargeCode == 11 || chargeCode == 12 }
    var isMoving: Bool { (speedKmh ?? 0) > 1.0 }
    var isPowered: Bool { engineOn == 1 || (powerMode ?? 0) > 0 }

    /// Resolves Electronic Parking Brake (EPB) engagement safely for MG4 / EPB-equipped EVs
    /// where `basicVehicleStatus.handBrake` often reports `0` while parked.
    func resolvedHandbrakeEngaged(for vehicle: MgtVehicle?) -> Bool? {
        if handbrake == 1 { return true }
        let hasEpb = vehicle?.hasEpb ?? false
        if hasEpb {
            if isMoving { return false }
            if locked == 1 || isCharging { return true }
            if engineOn == 0 && (speedKmh ?? 0) <= 0.5 { return true }
            if engineOn == 1 && handbrake == 0 { return false }
        }
        if handbrake == 0 { return false }
        return nil
    }

    var acInputKw: Double? {
        guard let v = chargeAcVoltageV, let a = chargeAcCurrentA, v > 0, a > 0 else { return nil }
        let kw = (v * a) / 1000.0
        return kw.isFinite && kw > 0 ? kw : nil
    }

    var expectedPowerKw: Double? {
        guard let reqA = chargeRequestedCurrentA, let v = chargingVoltageV, reqA > 0, v > 0 else { return nil }
        let kw = (reqA * v) / 1000.0
        return kw.isFinite && kw > 0 ? kw : nil
    }

    var chargeLossKw: Double? {
        guard !isDcCharge, let input = acInputKw, let pack = chargingPowerKw, pack >= 0 else { return nil }
        let loss = input - pack
        return loss.isFinite && loss >= 0 ? loss : 0
    }

    /// Fills sleeping/omitted vehicle state and sensor fields from an older sample
    /// without overriding genuine newer transitions (e.g. charging `1->0`, power clearing).
    /// Door/window counts and their bitmasks are coalesced together so they never disagree.
    func coalesced(with previous: MgtSample?) -> MgtSample {
        guard let prev = previous else { return self }
        var out = self
        if out.doorsOpen == nil {
            if out.locked == 1 && prev.locked != 1 && (prev.doorsOpen ?? 0) > 0 {
                out.doorsOpen = 0
                out.doorsOpenMask = 0
                out.stamp("doorsOpen", nil)
            } else {
                out.doorsOpen = prev.doorsOpen
            if prev.doorsOpen != nil { out.stamp("doorsOpen", prev.observedAt("doorsOpen")) }
                out.doorsOpenMask = prev.doorsOpenMask
            }
        }
        if out.windowsOpen == nil {
            out.windowsOpen = prev.windowsOpen
            if prev.windowsOpen != nil { out.stamp("windowsOpen", prev.observedAt("windowsOpen")) }
            out.windowsOpenMask = prev.windowsOpenMask
        }
        if out.bootOpen == nil, let value = prev.bootOpen {
            out.bootOpen = value
            out.stamp("bootOpen", prev.observedAt("bootOpen"))
        }
        if out.bonnetOpen == nil, let value = prev.bonnetOpen {
            out.bonnetOpen = value
            out.stamp("bonnetOpen", prev.observedAt("bonnetOpen"))
        }
        if out.sunroofOpen == nil, let value = prev.sunroofOpen {
            out.sunroofOpen = value
            out.stamp("sunroofOpen", prev.observedAt("sunroofOpen"))
        }
        if out.handbrake == nil, let value = prev.handbrake {
            out.handbrake = value
            out.stamp("handbrake", prev.observedAt("handbrake"))
        }
        if out.tyreFlBar == nil, let value = prev.tyreFlBar {
            out.tyreFlBar = value
            out.stamp("tyreFlBar", prev.observedAt("tyreFlBar"))
        }
        if out.tyreFrBar == nil, let value = prev.tyreFrBar {
            out.tyreFrBar = value
            out.stamp("tyreFrBar", prev.observedAt("tyreFrBar"))
        }
        if out.tyreRlBar == nil, let value = prev.tyreRlBar {
            out.tyreRlBar = value
            out.stamp("tyreRlBar", prev.observedAt("tyreRlBar"))
        }
        if out.tyreRrBar == nil, let value = prev.tyreRrBar {
            out.tyreRrBar = value
            out.stamp("tyreRrBar", prev.observedAt("tyreRrBar"))
        }
        if out.tyreFlTempC == nil, let value = prev.tyreFlTempC {
            out.tyreFlTempC = value
            out.stamp("tyreFlTempC", prev.observedAt("tyreFlTempC"))
        }
        if out.tyreFrTempC == nil, let value = prev.tyreFrTempC {
            out.tyreFrTempC = value
            out.stamp("tyreFrTempC", prev.observedAt("tyreFrTempC"))
        }
        if out.tyreRlTempC == nil, let value = prev.tyreRlTempC {
            out.tyreRlTempC = value
            out.stamp("tyreRlTempC", prev.observedAt("tyreRlTempC"))
        }
        if out.tyreRrTempC == nil, let value = prev.tyreRrTempC {
            out.tyreRrTempC = value
            out.stamp("tyreRrTempC", prev.observedAt("tyreRrTempC"))
        }
        if out.battTempC == nil, let value = prev.battTempC {
            out.battTempC = value
            out.stamp("battTempC", prev.observedAt("battTempC"))
        }
        if out.sohPct == nil, let value = prev.sohPct {
            out.sohPct = value
            out.stamp("sohPct", prev.observedAt("sohPct"))
        }
        if out.driveMode == nil, let value = prev.driveMode {
            out.driveMode = value
            out.stamp("driveMode", prev.observedAt("driveMode"))
        }
        if out.regenLevel == nil, let value = prev.regenLevel {
            out.regenLevel = value
            out.stamp("regenLevel", prev.observedAt("regenLevel"))
        }
        if out.hvacSetpointC == nil, let value = prev.hvacSetpointC {
            out.hvacSetpointC = value
            out.stamp("hvacSetpointC", prev.observedAt("hvacSetpointC"))
        }
        if out.hvacFanLevel == nil, let value = prev.hvacFanLevel {
            out.hvacFanLevel = value
            out.stamp("hvacFanLevel", prev.observedAt("hvacFanLevel"))
        }
        if out.hvacAcOn == nil, let value = prev.hvacAcOn {
            out.hvacAcOn = value
            out.stamp("hvacAcOn", prev.observedAt("hvacAcOn"))
        }
        if out.hvacAutoOn == nil, let value = prev.hvacAutoOn {
            out.hvacAutoOn = value
            out.stamp("hvacAutoOn", prev.observedAt("hvacAutoOn"))
        }
        if out.hvacEcoOn == nil, let value = prev.hvacEcoOn {
            out.hvacEcoOn = value
            out.stamp("hvacEcoOn", prev.observedAt("hvacEcoOn"))
        }
        if out.hvacLoopMode == nil, let value = prev.hvacLoopMode {
            out.hvacLoopMode = value
            out.stamp("hvacLoopMode", prev.observedAt("hvacLoopMode"))
        }
        if out.hvacDefrostFront == nil, let value = prev.hvacDefrostFront {
            out.hvacDefrostFront = value
            out.stamp("hvacDefrostFront", prev.observedAt("hvacDefrostFront"))
        }
        if out.hvacDefrostRear == nil, let value = prev.hvacDefrostRear {
            out.hvacDefrostRear = value
            out.stamp("hvacDefrostRear", prev.observedAt("hvacDefrostRear"))
        }
        if out.hvacAirFlow == nil, let value = prev.hvacAirFlow {
            out.hvacAirFlow = value
            out.stamp("hvacAirFlow", prev.observedAt("hvacAirFlow"))
        }
        if out.chargePortLocked == nil, let value = prev.chargePortLocked {
            out.chargePortLocked = value
            out.stamp("chargePortLocked", prev.observedAt("chargePortLocked"))
        }
        if out.gear == nil, let value = prev.gear {
            out.gear = value
            out.stamp("gear", prev.observedAt("gear"))
        }
        if out.inPark == nil, let value = prev.inPark {
            out.inPark = value
            out.stamp("inPark", prev.observedAt("inPark"))
        }
        if out.onePedal == nil, let value = prev.onePedal {
            out.onePedal = value
            out.stamp("onePedal", prev.observedAt("onePedal"))
        }
        if out.acCurrentCode == nil, let value = prev.acCurrentCode {
            out.acCurrentCode = value
            out.stamp("acCurrentCode", prev.observedAt("acCurrentCode"))
        }
        if out.chargeCurrentLimitLabel == nil, let value = prev.chargeCurrentLimitLabel {
            out.chargeCurrentLimitLabel = value
            out.stamp("chargeCurrentLimitLabel", prev.observedAt("chargeCurrentLimitLabel"))
        }
        if out.auxV == nil, let value = prev.auxV {
            out.auxV = value
            out.stamp("auxV", prev.observedAt("auxV"))
        }
        if out.locked == nil, let value = prev.locked {
            out.locked = value
            out.stamp("locked", prev.observedAt("locked"))
        }
        if out.climateOn == nil, let value = prev.climateOn {
            out.climateOn = value
            out.stamp("climateOn", prev.observedAt("climateOn"))
        }
        if out.batteryHeat == nil, let value = prev.batteryHeat {
            out.batteryHeat = value
            out.stamp("batteryHeat", prev.observedAt("batteryHeat"))
        }
        if out.gunConnected == nil, let value = prev.gunConnected {
            out.gunConnected = value
            out.stamp("gunConnected", prev.observedAt("gunConnected"))
        }
        if out.targetSoc == nil, let value = prev.targetSoc {
            out.targetSoc = value
            out.stamp("targetSoc", prev.observedAt("targetSoc"))
        }
        if out.chargeCurrentLimitA == nil, let value = prev.chargeCurrentLimitA {
            out.chargeCurrentLimitA = value
            out.stamp("chargeCurrentLimitA", prev.observedAt("chargeCurrentLimitA"))
        }
        if out.seatHeatLeft == nil, let value = prev.seatHeatLeft {
            out.seatHeatLeft = value
            out.stamp("seatHeatLeft", prev.observedAt("seatHeatLeft"))
        }
        if out.seatHeatRight == nil, let value = prev.seatHeatRight {
            out.seatHeatRight = value
            out.stamp("seatHeatRight", prev.observedAt("seatHeatRight"))
        }
        if out.steeringHeat == nil, let value = prev.steeringHeat {
            out.steeringHeat = value
            out.stamp("steeringHeat", prev.observedAt("steeringHeat"))
        }
        if out.heading == nil, let value = prev.heading {
            out.heading = value
            out.stamp("heading", prev.observedAt("heading"))
        }
        if out.extTempC == nil, let value = prev.extTempC {
            out.extTempC = value
            out.stamp("extTempC", prev.observedAt("extTempC"))
        }
        if out.intTempC == nil, let value = prev.intTempC {
            out.intTempC = value
            out.stamp("intTempC", prev.observedAt("intTempC"))
        }
        if out.odometerKm == nil || (out.odometerKm ?? 0) <= 0, let prevOdo = prev.odometerKm, prevOdo > 0 {
            out.odometerKm = prevOdo
            out.stamp("odometerKm", prev.observedAt("odometerKm"))
        }
        if out.soc == nil, let value = prev.soc {
            out.soc = value
            out.stamp("soc", prev.observedAt("soc"))
        }
        if out.rangeKm == nil, let value = prev.rangeKm {
            out.rangeKm = value
            out.stamp("rangeKm", prev.observedAt("rangeKm"))
        }
        if out.lat == nil || out.lon == nil, let pLat = prev.lat, let pLon = prev.lon {
            out.lat = pLat
            out.lon = pLon
            out.stamp("lat", prev.observedAt("lat"))
            out.stamp("lon", prev.observedAt("lon"))
        }
        return out
    }

    private var hasAllCoalescedFields: Bool {
        doorsOpen != nil &&
            windowsOpen != nil &&
            bootOpen != nil &&
            bonnetOpen != nil &&
            sunroofOpen != nil &&
            handbrake != nil &&
            tyreFlBar != nil &&
            tyreFrBar != nil &&
            tyreRlBar != nil &&
            tyreRrBar != nil &&
            tyreFlTempC != nil &&
            tyreFrTempC != nil &&
            tyreRlTempC != nil &&
            tyreRrTempC != nil &&
            battTempC != nil &&
            sohPct != nil &&
            auxV != nil &&
            locked != nil &&
            climateOn != nil &&
            batteryHeat != nil &&
            gunConnected != nil &&
            targetSoc != nil &&
            chargeCurrentLimitA != nil &&
            seatHeatLeft != nil &&
            seatHeatRight != nil &&
            steeringHeat != nil &&
            extTempC != nil &&
            intTempC != nil &&
            (odometerKm ?? 0) > 0
    }

    /// Walks backward through stored samples (oldest-to-newest order expected, sorted if needed)
    /// and retains the last-known-valid value for sleeping/omitted vehicle state fields.
    static func coalesceLastValid(samples: [MgtSample]) -> MgtSample? {
        guard !samples.isEmpty else { return nil }
        let ordered: [MgtSample]
        if zip(samples, samples.dropFirst()).allSatisfy({ $0.ts <= $1.ts }) {
            ordered = samples
        } else {
            ordered = samples.sorted { $0.ts < $1.ts }
        }
        guard var latest = ordered.last else { return nil }
        if ordered.count == 1 || latest.hasAllCoalescedFields {
            return latest
        }
        for prev in ordered.dropLast().reversed() {
            latest = latest.coalesced(with: prev)
            if latest.hasAllCoalescedFields {
                break
            }
        }
        return latest
    }
}

struct MgtSavedPlace: Codable, Identifiable, Equatable, Hashable, Sendable {
    var id: String
    var name: String
    var lat: Double
    var lon: Double
    var radiusM: Double
    var icon: String

    init(
        id: String = UUID().uuidString,
        name: String,
        lat: Double,
        lon: Double,
        radiusM: Double = 150,
        icon: String = "mappin.circle.fill"
    ) {
        self.id = id
        self.name = name
        self.lat = lat
        self.lon = lon
        self.radiusM = max(10, radiusM.isFinite ? radiusM : 150)
        self.icon = icon
    }

    func distanceMeters(lat: Double, lon: Double) -> CLLocationDistance {
        CLLocation(latitude: self.lat, longitude: self.lon)
            .distance(from: CLLocation(latitude: lat, longitude: lon))
    }

    func contains(lat: Double, lon: Double) -> Bool {
        guard MgtSaicClient.isValidCoordinate(lat: lat, lon: lon),
              MgtSaicClient.isValidCoordinate(lat: self.lat, lon: self.lon) else {
            return false
        }
        return distanceMeters(lat: lat, lon: lon) <= radiusM
    }
}

extension Collection where Element == MgtSavedPlace {
    func matchingPlace(lat: Double, lon: Double) -> MgtSavedPlace? {
        guard MgtSaicClient.isValidCoordinate(lat: lat, lon: lon) else { return nil }
        return self
            .filter { $0.contains(lat: lat, lon: lon) }
            .min(by: { $0.distanceMeters(lat: lat, lon: lon) < $1.distanceMeters(lat: lat, lon: lon) })
    }
}

struct MgtVehicleLocation: Codable, Sendable, Equatable {
    var lat: Double
    var lon: Double
    var ts: Double
    var heading: Double?
    var speedKmh: Double?
    var source: String
}

struct MgtAutomationCondition: Codable, Hashable, Sendable {
    var field: String // "soc" | "outsideTemp"
    var op: String    // "lt" | "lte" | "gt" | "gte"
    var value: Double
}

struct MgtAutomationAction: Codable, Hashable, Identifiable, Sendable {
    var id: UUID = UUID()
    var type: String
    var temperature: Int?
    var targetSoc: Int?
    var currentLimitA: Int?
    var seatLeft: Int?
    var seatRight: Int?

    enum CodingKeys: String, CodingKey {
        case type, temperature, targetSoc, currentLimitA, seatLeft, seatRight
    }

    var label: String {
        switch type {
        case "charge_start": return "Şarjı başlat"
        case "charge_stop": return "Şarjı durdur"
        case "climate_on": return "Klima aç (\(temperature ?? 22)°C)"
        case "climate_off": return "Klima kapat"
        case "defrost": return "Ön cam çöz"
        case "heated_seats": return "Koltuk ısıtma"
        case "steering_wheel_heat": return "Direksiyon ısıtma"
        case "target_soc": return "Hedef şarj %\(targetSoc ?? 80)"
        case "charge_current": return "Şarj akımı \((currentLimitA ?? 0) == 0 ? "Maks" : "\(currentLimitA!) A")"
        case "battery_heat_on": return "Pil ısıtma aç"
        case "battery_heat_off": return "Pil ısıtma kapat"
        default: return type
        }
    }
}

struct MgtAutomation: Codable, Identifiable, Hashable, Sendable {
    var id: Int
    var userId: String?
    var vin: String
    var name: String?
    var kind: String?
    var time: String
    var days: [Int] // 0 = Sun ... 6 = Sat
    var actions: [MgtAutomationAction]
    var conditions: [MgtAutomationCondition]
    var enabled: Bool
    var lastFiredKey: String?
    var createdAt: Double?
}

struct MgtQuickAction: Codable, Sendable {
    var name: String
    var actions: [MgtAutomationAction]
}

struct MgtChargeCostMeta: Codable, Sendable {
    var energyKwh: Double?
    var unitPrice: Double?
}

struct MgtToast: Identifiable, Equatable {
    let id = UUID()
    let message: String
    let isError: Bool
}

// MARK: - Derived History Models

struct MgtChargeSession: Identifiable, Sendable {
    var id: String { "\(vin)-\(Int64(startTs))" }
    var vin: String
    var startTs: Double
    var endTs: Double?
    var startSoc: Double?
    var endSoc: Double?
    var peakKw: Double?
    var isDc: Bool
    var samples: [MgtSample]

    var durationMinutes: Double {
        let end = endTs ?? (samples.last?.ts ?? startTs)
        return max(1, (end - startTs) / 60_000.0)
    }

    var estimatedEnergyKwh: Double? {
        if let dsoc = endSoc.flatMap({ e in startSoc.map { e - $0 } }), dsoc > 0 {
            let cap = samples.compactMap(\.batteryCapacityKwh).last ?? 61.7
            return max(0.2, (dsoc / 100.0) * cap)
        }
        return nil
    }
}

struct MgtTripSession: Identifiable, Sendable {
    var id: String { "\(vin)-\(Int64(startTs))" }
    var vin: String
    var startTs: Double
    var endTs: Double?
    var distanceKm: Double
    var startSoc: Double?
    var endSoc: Double?
    var maxSpeedKmh: Double?
    var avgSpeedKmh: Double?
    var samples: [MgtSample]

    var durationMinutes: Double {
        let end = endTs ?? (samples.last?.ts ?? startTs)
        return max(1, (end - startTs) / 60_000.0)
    }

    var consumptionKwhPer100: Double? {
        guard distanceKm >= 0.5, let s = startSoc, let e = endSoc, s > e else { return nil }
        let cap = samples.compactMap(\.batteryCapacityKwh).last ?? 61.7
        let energy = ((s - e) / 100.0) * cap
        return (energy / distanceKm) * 100.0
    }
}

struct MgtIdleSession: Identifiable, Sendable {
    var id: String { "\(vin)-\(Int64(startTs))" }
    var vin: String
    var startTs: Double
    var endTs: Double
    var kind: String
    var startSoc: Double?
    var endSoc: Double?
    var cabinTempC: Double?

    var durationMinutes: Double {
        max(1, (endTs - startTs) / 60_000.0)
    }
}

// MARK: - Pure Analytics Helpers

enum MgtAnalytics {
    static let bodySlots = ["Sol ön", "Sağ ön", "Sol arka", "Sağ arka"]

    static func openBodyLabel(count: Int?, mask: Int?, noun: String) -> String {
        guard let count else { return "—" }
        if count <= 0 { return "Kapalı" }
        if let mask {
            let parts = bodySlots.enumerated().compactMap { idx, name in
                (mask & (1 << idx)) != 0 ? name : nil
            }
            if parts.count == 1 { return "\(parts[0]) \(noun) açık" }
            if parts.count > 1 { return "\(parts.joined(separator: ", ")) açık" }
        }
        return "\(count) \(noun) açık"
    }

    static func formatPressure(bar: Double?, unit: String) -> String {
        guard let bar, bar.isFinite, bar > 0 else { return "—" }
        switch unit {
        case "psi":
            return "\(Int((bar * 14.5038).rounded())) psi"
        case "kPa":
            return "\(Int((bar * 100.0).rounded())) kPa"
        default:
            return "\(CarFormatters.decimal(bar, digits: 2)) bar"
        }
    }

    static func isPressureAbnormal(bar: Double?) -> Bool {
        guard let bar, bar.isFinite, bar > 0 else { return false }
        return bar < 2.0 || bar > 3.1
    }

    static func buildChargeSessions(from samples: [MgtSample]) -> [MgtChargeSession] {
        let sorted = samples.sorted { $0.ts < $1.ts }
        var sessions: [MgtChargeSession] = []
        var active: [MgtSample] = []

        func flush() {
            guard let first = active.first, let last = active.last else { return }
            let peak = active.compactMap(\.chargingPowerKw).max()
            let dc = active.contains(where: \.isDcCharge)
            sessions.append(
                MgtChargeSession(
                    vin: first.vin,
                    startTs: first.ts,
                    endTs: last.ts == first.ts ? nil : last.ts,
                    startSoc: first.soc,
                    endSoc: last.soc,
                    peakKw: peak,
                    isDc: dc,
                    samples: active
                )
            )
            active.removeAll(keepingCapacity: true)
        }

        for sample in sorted {
            if sample.isCharging {
                if let prev = active.last, sample.ts - prev.ts > 45 * 60_000 {
                    flush()
                }
                active.append(sample)
            } else if !active.isEmpty {
                flush()
            }
        }
        flush()
        return sessions.reversed()
    }

    static func buildTrips(from samples: [MgtSample], minDistanceKm: Double = 0.3) -> [MgtTripSession] {
        let threshold = MgtPollSettings.clampMinTripDistance(minDistanceKm)
        let sorted = samples.sorted { $0.ts < $1.ts }
        var trips: [MgtTripSession] = []
        var active: [MgtSample] = []

        func gpsDistanceKm(for points: [MgtSample]) -> Double {
            var totalMeters: CLLocationDistance = 0
            var prevLoc: CLLocation?
            for pt in points {
                guard let lat = pt.lat, let lon = pt.lon,
                      MgtSaicClient.isValidCoordinate(lat: lat, lon: lon) else {
                    continue
                }
                let loc = CLLocation(latitude: lat, longitude: lon)
                if let prev = prevLoc {
                    let seg = loc.distance(from: prev)
                    if seg > 0 && seg < 2_000 {
                        totalMeters += seg
                    }
                }
                prevLoc = loc
            }
            return totalMeters / 1_000.0
        }

        func flush() {
            guard let first = active.first, let last = active.last else { return }
            let odoDiff: Double = {
                if let a = first.odometerKm, let b = last.odometerKm, b >= a {
                    return b - a
                }
                return active.compactMap(\.journeyDistanceKm).max() ?? 0
            }()
            let distanceKm = odoDiff > 0 ? odoDiff : gpsDistanceKm(for: active)
            let maxSpeed = active.compactMap(\.speedKmh).max() ?? 0
            let passesThreshold = threshold > 0
                ? distanceKm >= threshold
                : (distanceKm > 0 || maxSpeed > 0.5)
            guard passesThreshold else {
                active.removeAll(keepingCapacity: true)
                return
            }
            let movingSpeeds = active.compactMap(\.speedKmh).filter { $0 > 0 }
            let avgSpeed = movingSpeeds.isEmpty ? nil : movingSpeeds.reduce(0, +) / Double(movingSpeeds.count)
            trips.append(
                MgtTripSession(
                    vin: first.vin,
                    startTs: first.ts,
                    endTs: last.ts,
                    distanceKm: distanceKm,
                    startSoc: first.soc,
                    endSoc: last.soc,
                    maxSpeedKmh: active.compactMap(\.speedKmh).max(),
                    avgSpeedKmh: avgSpeed,
                    samples: active
                )
            )
            active.removeAll(keepingCapacity: true)
        }

        for sample in sorted {
            if sample.isMoving || (sample.isPowered && !sample.isCharging) {
                if let prev = active.last, sample.ts - prev.ts > 35 * 60_000 {
                    flush()
                }
                active.append(sample)
            } else if !active.isEmpty {
                flush()
            }
        }
        flush()
        return trips.reversed()
    }

    static func buildIdleSessions(from samples: [MgtSample]) -> [MgtIdleSession] {
        let sorted = samples.sorted { $0.ts < $1.ts }
        var out: [MgtIdleSession] = []
        var active: [MgtSample] = []

        func flush() {
            guard let first = active.first, let last = active.last, last.ts > first.ts else {
                active.removeAll(keepingCapacity: true)
                return
            }
            out.append(
                MgtIdleSession(
                    vin: first.vin,
                    startTs: first.ts,
                    endTs: last.ts,
                    kind: active.contains(where: { $0.climateOn == 1 }) ? "Klima" : "Bekleme",
                    startSoc: first.soc,
                    endSoc: last.soc,
                    cabinTempC: last.intTempC ?? first.intTempC
                )
            )
            active.removeAll(keepingCapacity: true)
        }

        for s in sorted {
            if !s.isMoving && !s.isCharging && s.climateOn == 1 {
                if let prev = active.last, s.ts - prev.ts > 45 * 60_000 {
                    flush()
                }
                active.append(s)
            } else if !active.isEmpty {
                flush()
            }
        }
        flush()
        return out.reversed()
    }

    static func buildDailyBalance(
        from samples: [MgtSample],
        days: Int,
        minTripDistanceKm: Double
    ) -> [MgtDailyBalancePoint] {
        let cal = Calendar.current
        let now = Date()
        let startOfToday = cal.startOfDay(for: now)
        guard let cutoffDate = cal.date(byAdding: .day, value: -max(1, days - 1), to: startOfToday) else {
            return []
        }
        let cutoffMs = cutoffDate.timeIntervalSince1970 * 1000.0
        let filtered = samples.filter { $0.ts >= cutoffMs }
        let trips = buildTrips(from: filtered, minDistanceKm: minTripDistanceKm)
        let idles = buildIdleSessions(from: filtered)

        var driveByDay: [Date: Double] = [:]
        var idleByDay: [Date: Double] = [:]
        for t in trips {
            let day = cal.startOfDay(for: Date(timeIntervalSince1970: t.startTs / 1000.0))
            driveByDay[day, default: 0] += t.durationMinutes
        }
        for i in idles {
            let day = cal.startOfDay(for: Date(timeIntervalSince1970: i.startTs / 1000.0))
            idleByDay[day, default: 0] += i.durationMinutes
        }

        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd"

        var result: [MgtDailyBalancePoint] = []
        let allDays = Set(driveByDay.keys).union(idleByDay.keys).sorted()
        for day in allDays {
            result.append(
                MgtDailyBalancePoint(
                    id: fmt.string(from: day),
                    date: day,
                    driveMin: driveByDay[day] ?? 0,
                    idleMin: idleByDay[day] ?? 0
                )
            )
        }
        return result
    }

    static func bearingDegrees(fromLat: Double, fromLon: Double, toLat: Double, toLon: Double) -> Double {
        let lat1 = fromLat * .pi / 180.0
        let lon1 = fromLon * .pi / 180.0
        let lat2 = toLat * .pi / 180.0
        let lon2 = toLon * .pi / 180.0
        let dLon = lon2 - lon1
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        let rad = atan2(y, x)
        let deg = rad * 180.0 / .pi
        return ((deg.truncatingRemainder(dividingBy: 360.0)) + 360.0).truncatingRemainder(dividingBy: 360.0)
    }

    static func fallbackBearing(from samples: [MgtSample]) -> Double? {
        let valid = samples
            .filter { MgtSaicClient.isValidCoordinate(lat: $0.lat, lon: $0.lon) }
            .sorted { $0.ts < $1.ts }
            .suffix(40)
        let pts = Array(valid)
        guard pts.count >= 2,
              let endSample = pts.last,
              let endLat = endSample.lat, let endLon = endSample.lon else {
            return nil
        }
        let endLoc = CLLocation(latitude: endLat, longitude: endLon)
        for prev in pts.dropLast().reversed() {
            guard let pLat = prev.lat, let pLon = prev.lon else { continue }
            let dist = CLLocation(latitude: pLat, longitude: pLon).distance(from: endLoc)
            if dist >= 5.0 {
                return bearingDegrees(fromLat: pLat, fromLon: pLon, toLat: endLat, toLon: endLon)
            }
        }
        return nil
    }
}

// MARK: - Command Status, API Usage & Adaptive Polling

enum MgtCommandState: String, Sendable, Equatable {
    case sending
    case verifying
    case done
    case failed
    case unconfirmed
}

struct MgtCommandStatus: Identifiable, Equatable, Sendable {
    var id: UUID = UUID()
    var command: String
    var label: String
    var state: MgtCommandState
    var message: String
    var startedAt: Double = Date().timeIntervalSince1970 * 1000.0
    var via: String? = nil
}

struct MgtApiUsageStats: Codable, Sendable {
    var requests: Int = 0
    var bytes: Int = 0
    var errors: Int = 0
    var windowStartMs: Double = Date().timeIntervalSince1970 * 1000.0
}

struct MgtDailyBalancePoint: Identifiable, Sendable {
    let id: String
    let date: Date
    let driveMin: Double
    let idleMin: Double
}

enum MgtPollPlanner {
    static let watchdogMinutes: Double = 360.0

    private static func minutesSinceMidnight(_ hhmm: String) -> Int? {
        let parts = hhmm.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":")
        guard parts.count == 2,
              let h = Int(parts[0]), (0...23).contains(h),
              let m = Int(parts[1]), (0...59).contains(m) else {
            return nil
        }
        return h * 60 + m
    }

    static func inQuietHours(now: Date = Date(), start: String, end: String) -> Bool {
        guard let startMin = minutesSinceMidnight(start),
              let endMin = minutesSinceMidnight(end),
              startMin != endMin else {
            return false
        }
        let comps = Calendar.current.dateComponents([.hour, .minute], from: now)
        let curMin = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        if startMin < endMin {
            return curMin >= startMin && curMin < endMin
        }
        return curMin >= startMin || curMin < endMin
    }

    static func intervalMinutes(settings: MgtPollSettings, sample: MgtSample?, now: Date = Date()) -> Double? {
        if let sample {
            if sample.climateOn == 1 {
                return 5.0
            }
            if sample.isCharging {
                return settings.chargingOff ? nil : max(5.0, Double(settings.chargingMin))
            }
            if sample.isMoving || sample.isPowered {
                return settings.poweredOff ? nil : max(5.0, Double(settings.poweredMin))
            }
        }
        if settings.quietEnabled && inQuietHours(now: now, start: settings.quietStart, end: settings.quietEnd) {
            return nil
        }
        if settings.holiday {
            return max(15.0, Double(settings.holidayMin))
        }
        return settings.idleOff ? nil : max(5.0, Double(settings.idleMin))
    }

    static func nextPollTimestamp(
        nowMs: Double,
        settings: MgtPollSettings,
        sample: MgtSample?,
        failures: Int
    ) -> Double {
        let now = Date(timeIntervalSince1970: nowMs / 1000.0)
        let liveBase = intervalMinutes(settings: settings, sample: sample, now: now) ?? watchdogMinutes
        let parkedOrSleeping = sample == nil || (!sample!.isCharging && !sample!.isMoving && !sample!.isPowered && sample!.climateOn != 1)
        let chosen: Double
        if parkedOrSleeping && settings.cacheWatchMin >= 2 && Double(settings.cacheWatchMin) < liveBase {
            chosen = max(2.0, Double(settings.cacheWatchMin))
        } else {
            chosen = liveBase
        }
        let backoff = failures > 0 ? min(180.0, chosen * pow(2.0, Double(min(failures, 4)))) : chosen
        return nowMs + backoff * 60_000.0
    }
}

