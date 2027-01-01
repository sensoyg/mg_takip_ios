import Foundation

// MARK: - Lossy Decoding Helpers (SharedCore-safe, Foundation only)

private func decodeLossyDouble<K: CodingKey>(
    _ container: KeyedDecodingContainer<K>,
    forKey key: K
) -> Double? {
    if let val = try? container.decode(Double.self, forKey: key) {
        return val.isFinite ? val : nil
    }
    if let val = try? container.decode(Int.self, forKey: key) {
        return Double(val)
    }
    if let str = try? container.decode(String.self, forKey: key),
       let parsed = Double(str), parsed.isFinite {
        return parsed
    }
    return nil
}

private func decodeLossyInt<K: CodingKey>(
    _ container: KeyedDecodingContainer<K>,
    forKey key: K
) -> Int? {
    if let val = try? container.decode(Int.self, forKey: key) {
        return val
    }
    if let val = try? container.decode(Bool.self, forKey: key) {
        return val ? 1 : 0
    }
    if let val = try? container.decode(Double.self, forKey: key), val.isFinite {
        return Int(val.rounded())
    }
    if let str = try? container.decode(String.self, forKey: key),
       let parsed = Int(str) {
        return parsed
    }
    return nil
}

private func decodeLossyBool<K: CodingKey>(
    _ container: KeyedDecodingContainer<K>,
    forKey key: K
) -> Bool? {
    if let val = try? container.decode(Bool.self, forKey: key) {
        return val
    }
    if let val = try? container.decode(Int.self, forKey: key) {
        return val != 0
    }
    return nil
}

// MARK: - Common / Overview DTOs

public struct MgtServerSimpleOkResponse: Codable, Sendable, Equatable {
    public var ok: Bool

    public init(ok: Bool) {
        self.ok = ok
    }
}

public struct MgtServerUser: Codable, Sendable, Equatable {
    public var email: String
    public var isAdmin: Bool

    public init(email: String, isAdmin: Bool) {
        self.email = email
        self.isAdmin = isAdmin
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        email = (try? c.decodeIfPresent(String.self, forKey: .email)) ?? ""
        isAdmin = decodeLossyBool(c, forKey: .isAdmin) ?? false
    }
}

public struct MgtVehicleCapabilities: Codable, Sendable, Equatable {
    public var sunroof: Bool?
    public var remoteWindows: Bool?
    public var frontHeatedSeats: Bool?
    public var rearHeatedSeats: Bool?
    public var targetSoc: Bool?
    public var epb: Bool?
    public var rawConfig: [String: String]?

    public init(
        sunroof: Bool? = nil,
        remoteWindows: Bool? = nil,
        frontHeatedSeats: Bool? = nil,
        rearHeatedSeats: Bool? = nil,
        targetSoc: Bool? = nil,
        epb: Bool? = nil,
        rawConfig: [String: String]? = nil
    ) {
        self.sunroof = sunroof
        self.remoteWindows = remoteWindows
        self.frontHeatedSeats = frontHeatedSeats
        self.rearHeatedSeats = rearHeatedSeats
        self.targetSoc = targetSoc
        self.epb = epb
        self.rawConfig = rawConfig
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sunroof = decodeLossyBool(c, forKey: .sunroof)
        remoteWindows = decodeLossyBool(c, forKey: .remoteWindows)
        frontHeatedSeats = decodeLossyBool(c, forKey: .frontHeatedSeats)
        rearHeatedSeats = decodeLossyBool(c, forKey: .rearHeatedSeats)
        targetSoc = decodeLossyBool(c, forKey: .targetSoc)
        epb = decodeLossyBool(c, forKey: .epb)
        rawConfig = try? c.decodeIfPresent([String: String].self, forKey: .rawConfig)
    }
}

public struct MgtServerSavedPlace: Codable, Identifiable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var lat: Double
    public var lon: Double
    public var radiusM: Double
    public var icon: String

    public init(
        id: String = UUID().uuidString,
        name: String,
        lat: Double,
        lon: Double,
        radiusM: Double = 150,
        icon: String = "mappin"
    ) {
        self.id = id
        self.name = name
        self.lat = lat
        self.lon = lon
        self.radiusM = radiusM
        self.icon = icon
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? UUID().uuidString
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        lat = decodeLossyDouble(c, forKey: .lat) ?? 0
        lon = decodeLossyDouble(c, forKey: .lon) ?? 0
        radiusM = decodeLossyDouble(c, forKey: .radiusM) ?? 150
        icon = (try? c.decodeIfPresent(String.self, forKey: .icon)) ?? "mappin"
    }
}

public struct MgtServerVehicle: Codable, Identifiable, Sendable, Equatable {
    public var vin: String
    public var name: String?
    public var brand: String?
    public var model: String?
    public var modelYear: String?
    public var colour: String?
    public var series: String?
    public var batteryCapacityKwh: Double?
    public var capabilities: MgtVehicleCapabilities?
    public var active: Int?

    public var id: String { vin }

    public init(
        vin: String,
        name: String? = nil,
        brand: String? = nil,
        model: String? = nil,
        modelYear: String? = nil,
        colour: String? = nil,
        series: String? = nil,
        batteryCapacityKwh: Double? = nil,
        capabilities: MgtVehicleCapabilities? = nil,
        active: Int? = 1
    ) {
        self.vin = vin
        self.name = name
        self.brand = brand
        self.model = model
        self.modelYear = modelYear
        self.colour = colour
        self.series = series
        self.batteryCapacityKwh = batteryCapacityKwh
        self.capabilities = capabilities
        self.active = active
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        vin = try c.decode(String.self, forKey: .vin)
        name = try? c.decodeIfPresent(String.self, forKey: .name)
        brand = try? c.decodeIfPresent(String.self, forKey: .brand)
        model = try? c.decodeIfPresent(String.self, forKey: .model)
        modelYear = try? c.decodeIfPresent(String.self, forKey: .modelYear)
        colour = try? c.decodeIfPresent(String.self, forKey: .colour)
        series = try? c.decodeIfPresent(String.self, forKey: .series)
        batteryCapacityKwh = decodeLossyDouble(c, forKey: .batteryCapacityKwh)
        capabilities = try? c.decodeIfPresent(MgtVehicleCapabilities.self, forKey: .capabilities)
        active = decodeLossyInt(c, forKey: .active)
    }
}

public struct MgtServerVehiclePatchResponse: Codable, Sendable, Equatable {
    public var ok: Bool
    public var vehicle: MgtServerVehicle

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = decodeLossyBool(c, forKey: .ok) ?? false
        vehicle = try c.decode(MgtServerVehicle.self, forKey: .vehicle)
    }
}

public struct MgtServerLatestSample: Codable, Sendable, Equatable {
    public var sensorTs: [String: Double]?
    public var vin: String?
    public var ts: Double?
    public var source: String?
    public var statusTs: Double?
    public var soc: Double?
    public var rangeKm: Double?
    public var odometerKm: Double?
    public var auxV: Double?
    public var extTempC: Double?
    public var intTempC: Double?
    public var tyreFlBar: Double?
    public var tyreFrBar: Double?
    public var tyreRlBar: Double?
    public var tyreRrBar: Double?
    public var tyreFlTempC: Double?
    public var tyreFrTempC: Double?
    public var tyreRlTempC: Double?
    public var tyreRrTempC: Double?
    public var battTempC: Double?
    public var sohPct: Double?
    public var driveMode: String?
    public var regenLevel: String?
    public var hvacSetpointC: Double?
    public var locked: Int?
    public var doorsOpen: Int?
    public var windowsOpen: Int?
    public var doorsOpenMask: Int?
    public var windowsOpenMask: Int?
    public var bonnetOpen: Int?
    public var bootOpen: Int?
    public var sunroofOpen: Int?
    public var handbrake: Int?
    public var engineOn: Int?
    public var powerMode: Int?
    public var speedKmh: Double?
    public var climateOn: Int?
    public var seatHeatLeft: Int?
    public var seatHeatRight: Int?
    public var steeringHeat: Int?
    public var charging: Int?
    public var chargeCode: Int?
    public var gunConnected: Int?
    public var chargingPowerKw: Double?
    public var chargeRemainingMin: Double?
    public var chargeCurrentLimitA: Int?
    public var targetSoc: Double?
    public var batteryCapacityKwh: Double?
    public var lat: Double?
    public var lon: Double?
    public var heading: Double?

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        vin = try? c.decodeIfPresent(String.self, forKey: .vin)
        ts = decodeLossyDouble(c, forKey: .ts)
        source = try? c.decodeIfPresent(String.self, forKey: .source)
        statusTs = decodeLossyDouble(c, forKey: .statusTs)
        sensorTs = try? c.decodeIfPresent([String: Double].self, forKey: .sensorTs)
        soc = decodeLossyDouble(c, forKey: .soc)
        rangeKm = decodeLossyDouble(c, forKey: .rangeKm)
        odometerKm = decodeLossyDouble(c, forKey: .odometerKm)
        auxV = decodeLossyDouble(c, forKey: .auxV)
        extTempC = decodeLossyDouble(c, forKey: .extTempC)
        intTempC = decodeLossyDouble(c, forKey: .intTempC)
        tyreFlBar = decodeLossyDouble(c, forKey: .tyreFlBar)
        tyreFrBar = decodeLossyDouble(c, forKey: .tyreFrBar)
        tyreRlBar = decodeLossyDouble(c, forKey: .tyreRlBar)
        tyreRrBar = decodeLossyDouble(c, forKey: .tyreRrBar)
        tyreFlTempC = decodeLossyDouble(c, forKey: .tyreFlTempC)
        tyreFrTempC = decodeLossyDouble(c, forKey: .tyreFrTempC)
        tyreRlTempC = decodeLossyDouble(c, forKey: .tyreRlTempC)
        tyreRrTempC = decodeLossyDouble(c, forKey: .tyreRrTempC)
        battTempC = decodeLossyDouble(c, forKey: .battTempC)
        sohPct = decodeLossyDouble(c, forKey: .sohPct)
        driveMode = try? c.decodeIfPresent(String.self, forKey: .driveMode)
        regenLevel = try? c.decodeIfPresent(String.self, forKey: .regenLevel)
        hvacSetpointC = decodeLossyDouble(c, forKey: .hvacSetpointC)
        locked = decodeLossyInt(c, forKey: .locked)
        doorsOpen = decodeLossyInt(c, forKey: .doorsOpen)
        windowsOpen = decodeLossyInt(c, forKey: .windowsOpen)
        doorsOpenMask = decodeLossyInt(c, forKey: .doorsOpenMask)
        windowsOpenMask = decodeLossyInt(c, forKey: .windowsOpenMask)
        bonnetOpen = decodeLossyInt(c, forKey: .bonnetOpen)
        bootOpen = decodeLossyInt(c, forKey: .bootOpen)
        sunroofOpen = decodeLossyInt(c, forKey: .sunroofOpen)
        handbrake = decodeLossyInt(c, forKey: .handbrake)
        engineOn = decodeLossyInt(c, forKey: .engineOn)
        powerMode = decodeLossyInt(c, forKey: .powerMode)
        speedKmh = decodeLossyDouble(c, forKey: .speedKmh)
        climateOn = decodeLossyInt(c, forKey: .climateOn)
        seatHeatLeft = decodeLossyInt(c, forKey: .seatHeatLeft)
        seatHeatRight = decodeLossyInt(c, forKey: .seatHeatRight)
        steeringHeat = decodeLossyInt(c, forKey: .steeringHeat)
        charging = decodeLossyInt(c, forKey: .charging)
        chargeCode = decodeLossyInt(c, forKey: .chargeCode)
        gunConnected = decodeLossyInt(c, forKey: .gunConnected)
        chargingPowerKw = decodeLossyDouble(c, forKey: .chargingPowerKw)
        chargeRemainingMin = decodeLossyDouble(c, forKey: .chargeRemainingMin)
        chargeCurrentLimitA = decodeLossyInt(c, forKey: .chargeCurrentLimitA)
        targetSoc = decodeLossyDouble(c, forKey: .targetSoc)
        batteryCapacityKwh = decodeLossyDouble(c, forKey: .batteryCapacityKwh)
        lat = decodeLossyDouble(c, forKey: .lat)
        lon = decodeLossyDouble(c, forKey: .lon)
        heading = decodeLossyDouble(c, forKey: .heading)
    }
}

/// Raw `telemetry_1hz` row returned by `/api/v1/overview` using snake_case DB column names.
public struct MgtServerLatest1Hz: Codable, Sendable, Equatable {
    public var vin: String?
    public var ts: Double?
    public var tripId: String?
    public var chargeId: String?
    public var lat: Double?
    public var lon: Double?
    public var heading: Double?
    public var altitudeM: Double?
    public var speedKmh: Double?
    public var powerKw: Double?
    public var soc: Double?
    public var rangeKm: Double?
    public var odometerKm: Double?
    public var voltageV: Double?
    public var currentA: Double?
    public var battTempC: Double?
    public var outsideTempC: Double?
    public var insideTempC: Double?
    public var consumedKwh: Double?
    public var regenKwh: Double?
    public var sohPct: Double?
    public var tyreFlBar: Double?
    public var tyreFrBar: Double?
    public var tyreRlBar: Double?
    public var tyreRrBar: Double?
    public var tyreFlTempC: Double?
    public var tyreFrTempC: Double?
    public var tyreRlTempC: Double?
    public var tyreRrTempC: Double?
    public var charging: Int?
    public var isDc: Int?
    public var driveMode: String?
    public var regenLevel: String?
    public var hvacSetpointC: Double?

    enum CodingKeys: String, CodingKey {
        case vin, ts, lat, lon, heading, soc, charging
        case tripId = "trip_id"
        case chargeId = "charge_id"
        case altitudeM = "altitude_m"
        case speedKmh = "speed_kmh"
        case powerKw = "power_kw"
        case rangeKm = "range_km"
        case odometerKm = "odometer_km"
        case voltageV = "voltage_v"
        case currentA = "current_a"
        case battTempC = "batt_temp_c"
        case outsideTempC = "outside_temp_c"
        case insideTempC = "inside_temp_c"
        case consumedKwh = "consumed_kwh"
        case regenKwh = "regen_kwh"
        case sohPct = "soh_pct"
        case tyreFlBar = "tyre_fl_bar"
        case tyreFrBar = "tyre_fr_bar"
        case tyreRlBar = "tyre_rl_bar"
        case tyreRrBar = "tyre_rr_bar"
        case tyreFlTempC = "tyre_fl_temp_c"
        case tyreFrTempC = "tyre_fr_temp_c"
        case tyreRlTempC = "tyre_rl_temp_c"
        case tyreRrTempC = "tyre_rr_temp_c"
        case isDc = "is_dc"
        case driveMode = "drive_mode"
        case regenLevel = "regen_level"
        case hvacSetpointC = "hvac_setpoint_c"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        vin = try? c.decodeIfPresent(String.self, forKey: .vin)
        ts = decodeLossyDouble(c, forKey: .ts)
        tripId = try? c.decodeIfPresent(String.self, forKey: .tripId)
        chargeId = try? c.decodeIfPresent(String.self, forKey: .chargeId)
        lat = decodeLossyDouble(c, forKey: .lat)
        lon = decodeLossyDouble(c, forKey: .lon)
        heading = decodeLossyDouble(c, forKey: .heading)
        altitudeM = decodeLossyDouble(c, forKey: .altitudeM)
        speedKmh = decodeLossyDouble(c, forKey: .speedKmh)
        powerKw = decodeLossyDouble(c, forKey: .powerKw)
        soc = decodeLossyDouble(c, forKey: .soc)
        rangeKm = decodeLossyDouble(c, forKey: .rangeKm)
        odometerKm = decodeLossyDouble(c, forKey: .odometerKm)
        voltageV = decodeLossyDouble(c, forKey: .voltageV)
        currentA = decodeLossyDouble(c, forKey: .currentA)
        battTempC = decodeLossyDouble(c, forKey: .battTempC)
        outsideTempC = decodeLossyDouble(c, forKey: .outsideTempC)
        insideTempC = decodeLossyDouble(c, forKey: .insideTempC)
        consumedKwh = decodeLossyDouble(c, forKey: .consumedKwh)
        regenKwh = decodeLossyDouble(c, forKey: .regenKwh)
        sohPct = decodeLossyDouble(c, forKey: .sohPct)
        tyreFlBar = decodeLossyDouble(c, forKey: .tyreFlBar)
        tyreFrBar = decodeLossyDouble(c, forKey: .tyreFrBar)
        tyreRlBar = decodeLossyDouble(c, forKey: .tyreRlBar)
        tyreRrBar = decodeLossyDouble(c, forKey: .tyreRrBar)
        tyreFlTempC = decodeLossyDouble(c, forKey: .tyreFlTempC)
        tyreFrTempC = decodeLossyDouble(c, forKey: .tyreFrTempC)
        tyreRlTempC = decodeLossyDouble(c, forKey: .tyreRlTempC)
        tyreRrTempC = decodeLossyDouble(c, forKey: .tyreRrTempC)
        charging = decodeLossyInt(c, forKey: .charging)
        isDc = decodeLossyInt(c, forKey: .isDc)
        driveMode = try? c.decodeIfPresent(String.self, forKey: .driveMode)
        regenLevel = try? c.decodeIfPresent(String.self, forKey: .regenLevel)
        hvacSetpointC = decodeLossyDouble(c, forKey: .hvacSetpointC)
    }
}

public struct MgtServerIsmartSummary: Codable, Sendable, Equatable {
    public var linked: Bool
    public var region: String?
    public var username: String?
    public var status: String
    public var lastError: String?
    public var tokenExpiresAt: Double?

    public init(
        linked: Bool = false,
        region: String? = nil,
        username: String? = nil,
        status: String = "unconfigured",
        lastError: String? = nil,
        tokenExpiresAt: Double? = nil
    ) {
        self.linked = linked
        self.region = region
        self.username = username
        self.status = status
        self.lastError = lastError
        self.tokenExpiresAt = tokenExpiresAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        linked = decodeLossyBool(c, forKey: .linked) ?? false
        region = try? c.decodeIfPresent(String.self, forKey: .region)
        username = try? c.decodeIfPresent(String.self, forKey: .username)
        status = (try? c.decodeIfPresent(String.self, forKey: .status)) ?? "unconfigured"
        lastError = try? c.decodeIfPresent(String.self, forKey: .lastError)
        tokenExpiresAt = decodeLossyDouble(c, forKey: .tokenExpiresAt)
    }
}

public struct MgtServerPollerStatus: Codable, Sendable, Equatable {
    public var running: Bool
    public var lastCycleAt: Double?
    public var nextPollAt: Double?
    public var paused: Bool
    public var lastError: String?
    public var skippedLive: Bool

    public init(
        running: Bool = false,
        lastCycleAt: Double? = nil,
        nextPollAt: Double? = nil,
        paused: Bool = false,
        lastError: String? = nil,
        skippedLive: Bool = false
    ) {
        self.running = running
        self.lastCycleAt = lastCycleAt
        self.nextPollAt = nextPollAt
        self.paused = paused
        self.lastError = lastError
        self.skippedLive = skippedLive
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        running = decodeLossyBool(c, forKey: .running) ?? false
        lastCycleAt = decodeLossyDouble(c, forKey: .lastCycleAt)
        nextPollAt = decodeLossyDouble(c, forKey: .nextPollAt)
        paused = decodeLossyBool(c, forKey: .paused) ?? false
        lastError = try? c.decodeIfPresent(String.self, forKey: .lastError)
        skippedLive = decodeLossyBool(c, forKey: .skippedLive) ?? false
    }
}

public struct MgtServerTotals: Codable, Sendable, Equatable {
    public var tripCount: Int
    public var distanceKm: Double
    public var netKwh: Double
    public var regenKwh: Double
    public var tripCostTry: Double
    public var chargeCount: Int
    public var chargedKwh: Double
    public var chargeCostTry: Double
    public var raw1hzPoints: Int
    public var weightedEnergyPriceTry: Double

    public init(
        tripCount: Int = 0,
        distanceKm: Double = 0,
        netKwh: Double = 0,
        regenKwh: Double = 0,
        tripCostTry: Double = 0,
        chargeCount: Int = 0,
        chargedKwh: Double = 0,
        chargeCostTry: Double = 0,
        raw1hzPoints: Int = 0,
        weightedEnergyPriceTry: Double = 0
    ) {
        self.tripCount = tripCount
        self.distanceKm = distanceKm
        self.netKwh = netKwh
        self.regenKwh = regenKwh
        self.tripCostTry = tripCostTry
        self.chargeCount = chargeCount
        self.chargedKwh = chargedKwh
        self.chargeCostTry = chargeCostTry
        self.raw1hzPoints = raw1hzPoints
        self.weightedEnergyPriceTry = weightedEnergyPriceTry
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tripCount = decodeLossyInt(c, forKey: .tripCount) ?? 0
        distanceKm = decodeLossyDouble(c, forKey: .distanceKm) ?? 0
        netKwh = decodeLossyDouble(c, forKey: .netKwh) ?? 0
        regenKwh = decodeLossyDouble(c, forKey: .regenKwh) ?? 0
        tripCostTry = decodeLossyDouble(c, forKey: .tripCostTry) ?? 0
        chargeCount = decodeLossyInt(c, forKey: .chargeCount) ?? 0
        chargedKwh = decodeLossyDouble(c, forKey: .chargedKwh) ?? 0
        chargeCostTry = decodeLossyDouble(c, forKey: .chargeCostTry) ?? 0
        raw1hzPoints = decodeLossyInt(c, forKey: .raw1hzPoints) ?? 0
        weightedEnergyPriceTry = decodeLossyDouble(c, forKey: .weightedEnergyPriceTry) ?? 0
    }
}

public struct MgtServerStorage: Codable, Sendable, Equatable {
    public var dbSizeBytes: Int64
    public var backupCount: Int
    public var latestBackupAt: Double?

    public init(dbSizeBytes: Int64 = 0, backupCount: Int = 0, latestBackupAt: Double? = nil) {
        self.dbSizeBytes = dbSizeBytes
        self.backupCount = backupCount
        self.latestBackupAt = latestBackupAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dbSizeBytes = (try? c.decodeIfPresent(Int64.self, forKey: .dbSizeBytes)) ?? 0
        backupCount = decodeLossyInt(c, forKey: .backupCount) ?? 0
        latestBackupAt = decodeLossyDouble(c, forKey: .latestBackupAt)
    }
}

public struct MgtServerOverview: Codable, Sendable, Equatable {
    public var ok: Bool
    public var user: MgtServerUser?
    public var vehicles: [MgtServerVehicle]
    public var activeVin: String?
    public var latestSample: MgtServerLatestSample?
    public var latest1hz: MgtServerLatest1Hz?
    public var mg4controlLastSeenAt: Double?
    public var mg4controlLive: Bool
    public var poller: MgtServerPollerStatus?
    public var ismart: MgtServerIsmartSummary?
    public var totals: MgtServerTotals
    public var storage: MgtServerStorage
    public var serverTime: Double

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = decodeLossyBool(c, forKey: .ok) ?? false
        user = try? c.decodeIfPresent(MgtServerUser.self, forKey: .user)
        vehicles = (try? c.decodeIfPresent([MgtServerVehicle].self, forKey: .vehicles)) ?? []
        activeVin = try? c.decodeIfPresent(String.self, forKey: .activeVin)
        latestSample = try? c.decodeIfPresent(MgtServerLatestSample.self, forKey: .latestSample)
        latest1hz = try? c.decodeIfPresent(MgtServerLatest1Hz.self, forKey: .latest1hz)
        mg4controlLastSeenAt = decodeLossyDouble(c, forKey: .mg4controlLastSeenAt)
        mg4controlLive = decodeLossyBool(c, forKey: .mg4controlLive) ?? false
        poller = try? c.decodeIfPresent(MgtServerPollerStatus.self, forKey: .poller)
        ismart = try? c.decodeIfPresent(MgtServerIsmartSummary.self, forKey: .ismart)
        totals = (try? c.decodeIfPresent(MgtServerTotals.self, forKey: .totals)) ?? MgtServerTotals()
        storage = (try? c.decodeIfPresent(MgtServerStorage.self, forKey: .storage)) ?? MgtServerStorage()
        serverTime = decodeLossyDouble(c, forKey: .serverTime) ?? 0
    }
}

// MARK: - Trips DTOs

public struct MgtServerTrip: Codable, Identifiable, Sendable, Equatable, Hashable {
    public var id: String
    public var vin: String
    public var source: String?
    public var startTs: Double
    public var endTs: Double?
    public var distanceKm: Double
    public var durationS: Double
    public var startSoc: Double?
    public var endSoc: Double?
    public var consumedKwh: Double?
    public var regenKwh: Double?
    public var netKwh: Double?
    public var avgKwhPer100km: Double?
    public var maxSpeedKmh: Double?
    public var avgSpeedKmh: Double?
    public var ascentM: Double?
    public var descentM: Double?
    public var startLat: Double?
    public var startLon: Double?
    public var endLat: Double?
    public var endLon: Double?
    public var costTry: Double?
    public var unitPriceTry: Double?
    public var costSource: String?
    public var outsideTempAvgC: Double?
    public var battTempAvgC: Double?
    public var sohPct: Double?
    public var profileName: String?
    public var pointCount: Int

    public var durationMinutes: Double {
        max(0, durationS / 60.0)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        vin = (try? c.decodeIfPresent(String.self, forKey: .vin)) ?? ""
        source = try? c.decodeIfPresent(String.self, forKey: .source)
        startTs = decodeLossyDouble(c, forKey: .startTs) ?? 0
        endTs = decodeLossyDouble(c, forKey: .endTs)
        distanceKm = decodeLossyDouble(c, forKey: .distanceKm) ?? 0
        durationS = decodeLossyDouble(c, forKey: .durationS) ?? 0
        startSoc = decodeLossyDouble(c, forKey: .startSoc)
        endSoc = decodeLossyDouble(c, forKey: .endSoc)
        consumedKwh = decodeLossyDouble(c, forKey: .consumedKwh)
        regenKwh = decodeLossyDouble(c, forKey: .regenKwh)
        netKwh = decodeLossyDouble(c, forKey: .netKwh)
        avgKwhPer100km = decodeLossyDouble(c, forKey: .avgKwhPer100km)
        maxSpeedKmh = decodeLossyDouble(c, forKey: .maxSpeedKmh)
        avgSpeedKmh = decodeLossyDouble(c, forKey: .avgSpeedKmh)
        ascentM = decodeLossyDouble(c, forKey: .ascentM)
        descentM = decodeLossyDouble(c, forKey: .descentM)
        startLat = decodeLossyDouble(c, forKey: .startLat)
        startLon = decodeLossyDouble(c, forKey: .startLon)
        endLat = decodeLossyDouble(c, forKey: .endLat)
        endLon = decodeLossyDouble(c, forKey: .endLon)
        costTry = decodeLossyDouble(c, forKey: .costTry)
        unitPriceTry = decodeLossyDouble(c, forKey: .unitPriceTry)
        costSource = try? c.decodeIfPresent(String.self, forKey: .costSource)
        outsideTempAvgC = decodeLossyDouble(c, forKey: .outsideTempAvgC)
        battTempAvgC = decodeLossyDouble(c, forKey: .battTempAvgC)
        sohPct = decodeLossyDouble(c, forKey: .sohPct)
        profileName = try? c.decodeIfPresent(String.self, forKey: .profileName)
        pointCount = decodeLossyInt(c, forKey: .pointCount) ?? 0
    }
}

public struct MgtServerTripPoint: Codable, Identifiable, Sendable, Equatable {
    public var ts: Double
    public var lat: Double?
    public var lon: Double?
    public var heading: Double?
    public var altitudeM: Double?
    public var speedKmh: Double?
    public var powerKw: Double?
    public var soc: Double?
    public var consumedKwh: Double?
    public var regenKwh: Double?
    public var battTempC: Double?
    public var outsideTempC: Double?

    public var id: Int64 { Int64(ts) }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ts = decodeLossyDouble(c, forKey: .ts) ?? 0
        lat = decodeLossyDouble(c, forKey: .lat)
        lon = decodeLossyDouble(c, forKey: .lon)
        heading = decodeLossyDouble(c, forKey: .heading)
        altitudeM = decodeLossyDouble(c, forKey: .altitudeM)
        speedKmh = decodeLossyDouble(c, forKey: .speedKmh)
        powerKw = decodeLossyDouble(c, forKey: .powerKw)
        soc = decodeLossyDouble(c, forKey: .soc)
        consumedKwh = decodeLossyDouble(c, forKey: .consumedKwh)
        regenKwh = decodeLossyDouble(c, forKey: .regenKwh)
        battTempC = decodeLossyDouble(c, forKey: .battTempC)
        outsideTempC = decodeLossyDouble(c, forKey: .outsideTempC)
    }
}

public struct MgtServerTripsResponse: Codable, Sendable, Equatable {
    public var ok: Bool
    public var trips: [MgtServerTrip]
    public var nextCursor: String?

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = decodeLossyBool(c, forKey: .ok) ?? false
        trips = try c.decode([MgtServerTrip].self, forKey: .trips)
        nextCursor = try c.decodeIfPresent(String.self, forKey: .nextCursor)
    }
}

public struct MgtServerTripDetailResponse: Codable, Sendable, Equatable {
    public var ok: Bool
    public var trip: MgtServerTrip
    public var points: [MgtServerTripPoint]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = decodeLossyBool(c, forKey: .ok) ?? false
        trip = try c.decode(MgtServerTrip.self, forKey: .trip)
        points = (try? c.decodeIfPresent([MgtServerTripPoint].self, forKey: .points)) ?? []
    }
}

// MARK: - Charges DTOs

public struct MgtServerCharge: Codable, Identifiable, Sendable, Equatable, Hashable {
    public var id: String
    public var vin: String
    public var source: String?
    public var startTs: Double
    public var endTs: Double?
    public var isDc: Bool
    public var startSoc: Double?
    public var endSoc: Double?
    public var peakKw: Double?
    public var avgKw: Double?
    public var energyKwh: Double?
    public var durationS: Double
    public var lat: Double?
    public var lon: Double?
    public var battTempStartC: Double?
    public var battTempEndC: Double?
    public var battTempMaxC: Double?
    public var outsideTempC: Double?
    public var costTry: Double?
    public var unitPriceTry: Double?
    public var costOverride: Bool
    public var currency: String
    public var sohPct: Double?
    public var pointCount: Int

    public var durationMinutes: Double {
        max(0, durationS / 60.0)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        vin = (try? c.decodeIfPresent(String.self, forKey: .vin)) ?? ""
        source = try? c.decodeIfPresent(String.self, forKey: .source)
        startTs = decodeLossyDouble(c, forKey: .startTs) ?? 0
        endTs = decodeLossyDouble(c, forKey: .endTs)
        isDc = decodeLossyBool(c, forKey: .isDc) ?? false
        startSoc = decodeLossyDouble(c, forKey: .startSoc)
        endSoc = decodeLossyDouble(c, forKey: .endSoc)
        peakKw = decodeLossyDouble(c, forKey: .peakKw)
        avgKw = decodeLossyDouble(c, forKey: .avgKw)
        energyKwh = decodeLossyDouble(c, forKey: .energyKwh)
        durationS = decodeLossyDouble(c, forKey: .durationS) ?? 0
        lat = decodeLossyDouble(c, forKey: .lat)
        lon = decodeLossyDouble(c, forKey: .lon)
        battTempStartC = decodeLossyDouble(c, forKey: .battTempStartC)
        battTempEndC = decodeLossyDouble(c, forKey: .battTempEndC)
        battTempMaxC = decodeLossyDouble(c, forKey: .battTempMaxC)
        outsideTempC = decodeLossyDouble(c, forKey: .outsideTempC)
        costTry = decodeLossyDouble(c, forKey: .costTry)
        unitPriceTry = decodeLossyDouble(c, forKey: .unitPriceTry)
        costOverride = decodeLossyBool(c, forKey: .costOverride) ?? false
        currency = (try? c.decodeIfPresent(String.self, forKey: .currency)) ?? "TRY"
        sohPct = decodeLossyDouble(c, forKey: .sohPct)
        pointCount = decodeLossyInt(c, forKey: .pointCount) ?? 0
    }
}

public struct MgtServerChargePoint: Codable, Identifiable, Sendable, Equatable {
    public var ts: Double
    public var soc: Double?
    public var powerKw: Double?
    public var voltageV: Double?
    public var currentA: Double?
    public var battTempC: Double?
    public var outsideTempC: Double?

    public var id: Int64 { Int64(ts) }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ts = decodeLossyDouble(c, forKey: .ts) ?? 0
        soc = decodeLossyDouble(c, forKey: .soc)
        powerKw = decodeLossyDouble(c, forKey: .powerKw)
        voltageV = decodeLossyDouble(c, forKey: .voltageV)
        currentA = decodeLossyDouble(c, forKey: .currentA)
        battTempC = decodeLossyDouble(c, forKey: .battTempC)
        outsideTempC = decodeLossyDouble(c, forKey: .outsideTempC)
    }
}

public struct MgtServerChargesResponse: Codable, Sendable, Equatable {
    public var ok: Bool
    public var charges: [MgtServerCharge]
    public var nextCursor: String?

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = decodeLossyBool(c, forKey: .ok) ?? false
        charges = try c.decode([MgtServerCharge].self, forKey: .charges)
        nextCursor = try c.decodeIfPresent(String.self, forKey: .nextCursor)
    }
}

public struct MgtServerChargeDetailResponse: Codable, Sendable, Equatable {
    public var ok: Bool
    public var charge: MgtServerCharge
    public var points: [MgtServerChargePoint]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = decodeLossyBool(c, forKey: .ok) ?? false
        charge = try c.decode(MgtServerCharge.self, forKey: .charge)
        points = (try? c.decodeIfPresent([MgtServerChargePoint].self, forKey: .points)) ?? []
    }
}

public struct MgtServerChargeCostResponse: Codable, Sendable, Equatable {
    public var ok: Bool
    public var charge: MgtServerCharge
}

public struct MgtServerChargeCompareBin: Codable, Identifiable, Sendable, Equatable {
    public var soc: Int
    public var kw: Double?
    public var battTempC: Double?

    public var id: Int { soc }

    public init(soc: Int, kw: Double? = nil, battTempC: Double? = nil) {
        self.soc = soc
        self.kw = kw
        self.battTempC = battTempC
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        soc = decodeLossyInt(c, forKey: .soc) ?? 0
        kw = decodeLossyDouble(c, forKey: .kw)
        battTempC = decodeLossyDouble(c, forKey: .battTempC)
    }
}

public struct MgtServerChargeCompareSide: Codable, Sendable, Equatable {
    public var charge: MgtServerCharge
    public var bins: [MgtServerChargeCompareBin]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        charge = try c.decode(MgtServerCharge.self, forKey: .charge)
        bins = (try? c.decodeIfPresent([MgtServerChargeCompareBin].self, forKey: .bins)) ?? []
    }
}

public struct MgtServerChargeCompareResponse: Codable, Sendable, Equatable {
    public var ok: Bool
    public var a: MgtServerChargeCompareSide
    public var b: MgtServerChargeCompareSide
}

// MARK: - Health Report DTOs

public struct MgtServerSohPoint: Codable, Identifiable, Sendable, Equatable {
    public var ts: Double
    public var sohPct: Double

    public var id: Int64 { Int64(ts) }

    public init(ts: Double, sohPct: Double) {
        self.ts = ts
        self.sohPct = sohPct
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ts = decodeLossyDouble(c, forKey: .ts) ?? 0
        sohPct = decodeLossyDouble(c, forKey: .sohPct) ?? 0
    }
}

public struct MgtServerTyreReading: Codable, Sendable, Equatable {
    public var bar: Double?
    public var tempC: Double?

    public init(bar: Double? = nil, tempC: Double? = nil) {
        self.bar = bar
        self.tempC = tempC
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bar = decodeLossyDouble(c, forKey: .bar)
        tempC = decodeLossyDouble(c, forKey: .tempC)
    }
}

public struct MgtServerTyresSnapshot: Codable, Sendable, Equatable {
    public var ts: Double
    public var fl: MgtServerTyreReading
    public var fr: MgtServerTyreReading
    public var rl: MgtServerTyreReading
    public var rr: MgtServerTyreReading

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ts = decodeLossyDouble(c, forKey: .ts) ?? 0
        fl = (try? c.decodeIfPresent(MgtServerTyreReading.self, forKey: .fl)) ?? MgtServerTyreReading()
        fr = (try? c.decodeIfPresent(MgtServerTyreReading.self, forKey: .fr)) ?? MgtServerTyreReading()
        rl = (try? c.decodeIfPresent(MgtServerTyreReading.self, forKey: .rl)) ?? MgtServerTyreReading()
        rr = (try? c.decodeIfPresent(MgtServerTyreReading.self, forKey: .rr)) ?? MgtServerTyreReading()
    }
}

public struct MgtServerBatteryTempStats: Codable, Sendable, Equatable {
    public var minC: Double
    public var avgC: Double
    public var maxC: Double

    public init(minC: Double, avgC: Double, maxC: Double) {
        self.minC = minC
        self.avgC = avgC
        self.maxC = maxC
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        minC = decodeLossyDouble(c, forKey: .minC) ?? 0
        avgC = decodeLossyDouble(c, forKey: .avgC) ?? 0
        maxC = decodeLossyDouble(c, forKey: .maxC) ?? 0
    }
}

public struct MgtServerMonthlySummary: Codable, Identifiable, Sendable, Equatable {
    public var month: String
    public var distanceKm: Double
    public var consumedKwh: Double
    public var regenKwh: Double
    public var netKwh: Double
    public var tripCostTry: Double
    public var chargedKwh: Double
    public var chargeCostTry: Double
    public var tripCount: Int
    public var chargeCount: Int
    public var avgKwhPer100km: Double?

    public var id: String { month }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        month = (try? c.decodeIfPresent(String.self, forKey: .month)) ?? ""
        distanceKm = decodeLossyDouble(c, forKey: .distanceKm) ?? 0
        consumedKwh = decodeLossyDouble(c, forKey: .consumedKwh) ?? 0
        regenKwh = decodeLossyDouble(c, forKey: .regenKwh) ?? 0
        netKwh = decodeLossyDouble(c, forKey: .netKwh) ?? 0
        tripCostTry = decodeLossyDouble(c, forKey: .tripCostTry) ?? 0
        chargedKwh = decodeLossyDouble(c, forKey: .chargedKwh) ?? 0
        chargeCostTry = decodeLossyDouble(c, forKey: .chargeCostTry) ?? 0
        tripCount = decodeLossyInt(c, forKey: .tripCount) ?? 0
        chargeCount = decodeLossyInt(c, forKey: .chargeCount) ?? 0
        avgKwhPer100km = decodeLossyDouble(c, forKey: .avgKwhPer100km)
    }
}

public struct MgtServerHealthReport: Codable, Sendable, Equatable {
    public var ok: Bool
    public var vin: String?
    public var latestSohPct: Double?
    public var sohTrend: [MgtServerSohPoint]
    public var tyres: MgtServerTyresSnapshot?
    public var batteryTemp: MgtServerBatteryTempStats?
    public var weightedEnergyPriceTry: Double
    public var monthly: [MgtServerMonthlySummary]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = decodeLossyBool(c, forKey: .ok) ?? false
        vin = try? c.decodeIfPresent(String.self, forKey: .vin)
        latestSohPct = decodeLossyDouble(c, forKey: .latestSohPct)
        sohTrend = (try? c.decodeIfPresent([MgtServerSohPoint].self, forKey: .sohTrend)) ?? []
        tyres = try? c.decodeIfPresent(MgtServerTyresSnapshot.self, forKey: .tyres)
        batteryTemp = try? c.decodeIfPresent(MgtServerBatteryTempStats.self, forKey: .batteryTemp)
        weightedEnergyPriceTry = decodeLossyDouble(c, forKey: .weightedEnergyPriceTry) ?? 0
        monthly = (try? c.decodeIfPresent([MgtServerMonthlySummary].self, forKey: .monthly)) ?? []
    }
}

// MARK: - Settings DTOs

public struct MgtServerSettings: Codable, Sendable, Equatable {
    public var acPriceTry: Double
    public var dcPriceTry: Double
    public var pollIdleMin: Int
    public var pollNightMin: Int
    public var mg4controlActiveWindowMin: Int
    public var minTripDistanceKm: Double
    public var dataPaused: Bool
    public var savedPlaces: [MgtServerSavedPlace]
    public var timezone: String
    public var domain: String
    public var backupRetainCount: Int

    public init(
        acPriceTry: Double = 2.6,
        dcPriceTry: Double = 10.5,
        pollIdleMin: Int = 20,
        pollNightMin: Int = 60,
        mg4controlActiveWindowMin: Int = 5,
        minTripDistanceKm: Double = 0.3,
        dataPaused: Bool = false,
        savedPlaces: [MgtServerSavedPlace] = [],
        timezone: String = "Europe/Istanbul",
        domain: String = "",
        backupRetainCount: Int = 7
    ) {
        self.acPriceTry = acPriceTry
        self.dcPriceTry = dcPriceTry
        self.pollIdleMin = pollIdleMin
        self.pollNightMin = pollNightMin
        self.mg4controlActiveWindowMin = mg4controlActiveWindowMin
        self.minTripDistanceKm = minTripDistanceKm
        self.dataPaused = dataPaused
        self.savedPlaces = savedPlaces
        self.timezone = timezone
        self.domain = domain
        self.backupRetainCount = backupRetainCount
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        acPriceTry = decodeLossyDouble(c, forKey: .acPriceTry) ?? 2.6
        dcPriceTry = decodeLossyDouble(c, forKey: .dcPriceTry) ?? 10.5
        pollIdleMin = decodeLossyInt(c, forKey: .pollIdleMin) ?? 20
        pollNightMin = decodeLossyInt(c, forKey: .pollNightMin) ?? 60
        mg4controlActiveWindowMin = decodeLossyInt(c, forKey: .mg4controlActiveWindowMin) ?? 5
        let rawMin = decodeLossyDouble(c, forKey: .minTripDistanceKm) ?? 0.3
        minTripDistanceKm = min(50.0, max(0.0, rawMin))
        dataPaused = decodeLossyBool(c, forKey: .dataPaused) ?? false
        savedPlaces = (try? c.decodeIfPresent([MgtServerSavedPlace].self, forKey: .savedPlaces)) ?? []
        timezone = (try? c.decodeIfPresent(String.self, forKey: .timezone)) ?? "Europe/Istanbul"
        domain = (try? c.decodeIfPresent(String.self, forKey: .domain)) ?? ""
        backupRetainCount = decodeLossyInt(c, forKey: .backupRetainCount) ?? 7
    }
}

public struct MgtServerSettingsResponse: Codable, Sendable, Equatable {
    public var ok: Bool
    public var settings: MgtServerSettings
    public var weightedEnergyPriceTry: Double

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = decodeLossyBool(c, forKey: .ok) ?? false
        settings = try c.decode(MgtServerSettings.self, forKey: .settings)
        weightedEnergyPriceTry = decodeLossyDouble(c, forKey: .weightedEnergyPriceTry) ?? settings.acPriceTry
    }
}

/// Encodes only non-nil fields so partial PATCH updates never transmit null values.
public struct MgtServerSettingsPatch: Codable, Sendable, Equatable {
    public var acPriceTry: Double?
    public var dcPriceTry: Double?
    public var pollIdleMin: Int?
    public var pollNightMin: Int?
    public var mg4controlActiveWindowMin: Int?
    public var minTripDistanceKm: Double?
    public var dataPaused: Bool?
    public var savedPlaces: [MgtServerSavedPlace]?

    public init(
        acPriceTry: Double? = nil,
        dcPriceTry: Double? = nil,
        pollIdleMin: Int? = nil,
        pollNightMin: Int? = nil,
        mg4controlActiveWindowMin: Int? = nil,
        minTripDistanceKm: Double? = nil,
        dataPaused: Bool? = nil,
        savedPlaces: [MgtServerSavedPlace]? = nil
    ) {
        self.acPriceTry = acPriceTry
        self.dcPriceTry = dcPriceTry
        self.pollIdleMin = pollIdleMin
        self.pollNightMin = pollNightMin
        self.mg4controlActiveWindowMin = mg4controlActiveWindowMin
        self.minTripDistanceKm = minTripDistanceKm
        self.dataPaused = dataPaused
        self.savedPlaces = savedPlaces
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let acPriceTry { try c.encode(acPriceTry, forKey: .acPriceTry) }
        if let dcPriceTry { try c.encode(dcPriceTry, forKey: .dcPriceTry) }
        if let pollIdleMin { try c.encode(pollIdleMin, forKey: .pollIdleMin) }
        if let pollNightMin { try c.encode(pollNightMin, forKey: .pollNightMin) }
        if let mg4controlActiveWindowMin { try c.encode(mg4controlActiveWindowMin, forKey: .mg4controlActiveWindowMin) }
        if let minTripDistanceKm { try c.encode(minTripDistanceKm, forKey: .minTripDistanceKm) }
        if let dataPaused { try c.encode(dataPaused, forKey: .dataPaused) }
        if let savedPlaces { try c.encode(savedPlaces, forKey: .savedPlaces) }
    }
}

// MARK: - Device Keys DTOs

public struct MgtServerDeviceKey: Codable, Identifiable, Sendable, Equatable {
    public var id: String
    public var label: String
    public var keyPrefix: String
    public var vin: String?
    public var createdAt: Double?
    public var lastUsedAt: Double?
    public var revoked: Bool

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? "MG4Control"
        keyPrefix = (try? c.decodeIfPresent(String.self, forKey: .keyPrefix)) ?? ""
        vin = try? c.decodeIfPresent(String.self, forKey: .vin)
        createdAt = decodeLossyDouble(c, forKey: .createdAt)
        lastUsedAt = decodeLossyDouble(c, forKey: .lastUsedAt)
        revoked = decodeLossyBool(c, forKey: .revoked) ?? false
    }
}

public struct MgtServerCreatedDeviceKey: Codable, Identifiable, Sendable, Equatable {
    public var id: String
    public var label: String
    public var keyPrefix: String
    public var key: String
    public var vin: String?
    public var createdAt: Double?

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? "MG4Control"
        keyPrefix = (try? c.decodeIfPresent(String.self, forKey: .keyPrefix)) ?? ""
        key = try c.decode(String.self, forKey: .key)
        vin = try? c.decodeIfPresent(String.self, forKey: .vin)
        createdAt = decodeLossyDouble(c, forKey: .createdAt)
    }
}

public struct MgtServerDeviceKeysResponse: Codable, Sendable, Equatable {
    public var ok: Bool
    public var keys: [MgtServerDeviceKey]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = decodeLossyBool(c, forKey: .ok) ?? false
        keys = (try? c.decodeIfPresent([MgtServerDeviceKey].self, forKey: .keys)) ?? []
    }
}

public struct MgtServerCreateDeviceKeyResponse: Codable, Sendable, Equatable {
    public var ok: Bool
    public var key: MgtServerCreatedDeviceKey
}

// MARK: - Backups DTOs

public struct MgtServerBackup: Codable, Identifiable, Sendable, Equatable {
    public var filename: String
    public var size: Int64
    public var createdAt: Double

    public var id: String { filename }

    public init(filename: String, size: Int64, createdAt: Double) {
        self.filename = filename
        self.size = size
        self.createdAt = createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        filename = try c.decode(String.self, forKey: .filename)
        size = (try? c.decodeIfPresent(Int64.self, forKey: .size)) ?? 0
        createdAt = decodeLossyDouble(c, forKey: .createdAt) ?? 0
    }
}

public struct MgtServerBackupsResponse: Codable, Sendable, Equatable {
    public var ok: Bool
    public var backups: [MgtServerBackup]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = decodeLossyBool(c, forKey: .ok) ?? false
        backups = (try? c.decodeIfPresent([MgtServerBackup].self, forKey: .backups)) ?? []
    }
}

public struct MgtServerRunBackupResponse: Codable, Sendable, Equatable {
    public var ok: Bool
    public var created: MgtServerBackup
    public var backups: [MgtServerBackup]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = decodeLossyBool(c, forKey: .ok) ?? false
        created = try c.decode(MgtServerBackup.self, forKey: .created)
        backups = (try? c.decodeIfPresent([MgtServerBackup].self, forKey: .backups)) ?? []
    }
}
