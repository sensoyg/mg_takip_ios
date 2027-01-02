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
    if let str = try? container.decode(String.self, forKey: key) {
        let lower = str.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower == "true" || lower == "1" { return true }
        if lower == "false" || lower == "0" { return false }
    }
    return nil
}

private func decodeLossyBinaryFlag<K: CodingKey>(
    _ container: KeyedDecodingContainer<K>,
    forKey key: K
) -> Int? {
    if let val = try? container.decode(Bool.self, forKey: key) {
        return val ? 1 : 0
    }
    if let val = try? container.decode(Int.self, forKey: key) {
        return (val == 0 || val == 1) ? val : nil
    }
    if let val = try? container.decode(Double.self, forKey: key), val.isFinite {
        if val == 0 { return 0 }
        if val == 1 { return 1 }
        return nil
    }
    if let str = try? container.decode(String.self, forKey: key) {
        let lower = str.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower == "1" || lower == "true" { return 1 }
        if lower == "0" || lower == "false" { return 0 }
    }
    return nil
}

private func decodeLossyCount0To4<K: CodingKey>(
    _ container: KeyedDecodingContainer<K>,
    forKey key: K
) -> Int? {
    if (try? container.decode(Bool.self, forKey: key)) != nil {
        return nil
    }
    guard let val = decodeLossyInt(container, forKey: key), (0...4).contains(val) else {
        return nil
    }
    return val
}

private func decodeLossyString<K: CodingKey>(
    _ container: KeyedDecodingContainer<K>,
    forKey key: K
) -> String? {
    if let val = try? container.decode(String.self, forKey: key) {
        return val
    }
    if let val = try? container.decode(Int.self, forKey: key) {
        return String(val)
    }
    if let val = try? container.decode(Double.self, forKey: key), val.isFinite {
        return String(Int(val.rounded()))
    }
    return nil
}

private func decodeLossyTimestampMap<K: CodingKey>(
    _ container: KeyedDecodingContainer<K>,
    forKey key: K
) -> [String: Double]? {
    guard let map = try? container.nestedContainer(keyedBy: DynamicCodingKey.self, forKey: key) else {
        return nil
    }
    var out: [String: Double] = [:]
    out.reserveCapacity(map.allKeys.count)
    for k in map.allKeys {
        if let v = decodeLossyDouble(map, forKey: k), v.isFinite, v > 0 {
            out[k.stringValue] = v
        }
    }
    return out.isEmpty ? nil : out
}

private struct DynamicCodingKey: CodingKey {
    var stringValue: String
    var intValue: Int?

    init(_ stringValue: String) {
        self.stringValue = stringValue
        self.intValue = nil
    }

    init?(stringValue: String) {
        self.stringValue = stringValue
        self.intValue = nil
    }

    init?(intValue: Int) {
        self.stringValue = String(intValue)
        self.intValue = intValue
    }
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
    public var altitudeM: Double?
    public var powerKw: Double?
    public var voltageV: Double?
    public var currentA: Double?
    public var consumedKwh: Double?
    public var regenKwh: Double?
    public var ready: Int?
    public var readySessionId: String?
    public var gear: String?
    public var inPark: Int?
    public var onePedal: Int?
    public var hvacFanLevel: Int?
    public var hvacAcOn: Int?
    public var hvacAutoOn: Int?
    public var hvacEcoOn: Int?
    public var hvacLoopMode: Int?
    public var hvacDefrostFront: Int?
    public var hvacDefrostRear: Int?
    public var hvacAirFlow: Int?
    public var batteryHeat: Int?
    public var isDc: Int?
    public var acCurrentCode: Int?
    public var chargeCurrentLimitLabel: String?
    public var chargePortLocked: Int?
    public var chargingVoltageV: Double?
    public var chargingCurrentA: Double?

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        vin = try? c.decodeIfPresent(String.self, forKey: .vin)
        ts = decodeLossyDouble(c, forKey: .ts)
        source = try? c.decodeIfPresent(String.self, forKey: .source)
        statusTs = decodeLossyDouble(c, forKey: .statusTs)
        sensorTs = decodeLossyTimestampMap(c, forKey: .sensorTs)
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
        driveMode = decodeLossyString(c, forKey: .driveMode)
        regenLevel = decodeLossyString(c, forKey: .regenLevel)
        hvacSetpointC = decodeLossyDouble(c, forKey: .hvacSetpointC)
        locked = decodeLossyBinaryFlag(c, forKey: .locked)
        doorsOpen = decodeLossyCount0To4(c, forKey: .doorsOpen)
        windowsOpen = decodeLossyCount0To4(c, forKey: .windowsOpen)
        doorsOpenMask = decodeLossyInt(c, forKey: .doorsOpenMask)
        windowsOpenMask = decodeLossyInt(c, forKey: .windowsOpenMask)
        bonnetOpen = decodeLossyBinaryFlag(c, forKey: .bonnetOpen)
        bootOpen = decodeLossyBinaryFlag(c, forKey: .bootOpen)
        sunroofOpen = decodeLossyBinaryFlag(c, forKey: .sunroofOpen)
        handbrake = decodeLossyBinaryFlag(c, forKey: .handbrake)
        engineOn = decodeLossyBinaryFlag(c, forKey: .engineOn)
        powerMode = decodeLossyInt(c, forKey: .powerMode)
        speedKmh = decodeLossyDouble(c, forKey: .speedKmh)
        climateOn = decodeLossyBinaryFlag(c, forKey: .climateOn)
        seatHeatLeft = decodeLossyInt(c, forKey: .seatHeatLeft)
        seatHeatRight = decodeLossyInt(c, forKey: .seatHeatRight)
        steeringHeat = decodeLossyBinaryFlag(c, forKey: .steeringHeat)
        charging = decodeLossyBinaryFlag(c, forKey: .charging)
        chargeCode = decodeLossyInt(c, forKey: .chargeCode)
        gunConnected = decodeLossyBinaryFlag(c, forKey: .gunConnected)
        chargingPowerKw = decodeLossyDouble(c, forKey: .chargingPowerKw)
        chargeRemainingMin = decodeLossyDouble(c, forKey: .chargeRemainingMin)
        chargeCurrentLimitA = decodeLossyInt(c, forKey: .chargeCurrentLimitA)
        targetSoc = decodeLossyDouble(c, forKey: .targetSoc)
        batteryCapacityKwh = decodeLossyDouble(c, forKey: .batteryCapacityKwh)
        lat = decodeLossyDouble(c, forKey: .lat)
        lon = decodeLossyDouble(c, forKey: .lon)
        heading = decodeLossyDouble(c, forKey: .heading)
        altitudeM = decodeLossyDouble(c, forKey: .altitudeM)
        powerKw = decodeLossyDouble(c, forKey: .powerKw)
        voltageV = decodeLossyDouble(c, forKey: .voltageV)
        currentA = decodeLossyDouble(c, forKey: .currentA)
        consumedKwh = decodeLossyDouble(c, forKey: .consumedKwh)
        regenKwh = decodeLossyDouble(c, forKey: .regenKwh)
        ready = decodeLossyBinaryFlag(c, forKey: .ready)
        readySessionId = decodeLossyString(c, forKey: .readySessionId)
        gear = decodeLossyString(c, forKey: .gear)
        inPark = decodeLossyBinaryFlag(c, forKey: .inPark)
        onePedal = decodeLossyBinaryFlag(c, forKey: .onePedal)
        hvacFanLevel = decodeLossyInt(c, forKey: .hvacFanLevel)
        hvacAcOn = decodeLossyBinaryFlag(c, forKey: .hvacAcOn)
        hvacAutoOn = decodeLossyBinaryFlag(c, forKey: .hvacAutoOn)
        hvacEcoOn = decodeLossyBinaryFlag(c, forKey: .hvacEcoOn)
        hvacLoopMode = decodeLossyInt(c, forKey: .hvacLoopMode)
        hvacDefrostFront = decodeLossyBinaryFlag(c, forKey: .hvacDefrostFront)
        hvacDefrostRear = decodeLossyBinaryFlag(c, forKey: .hvacDefrostRear)
        hvacAirFlow = decodeLossyInt(c, forKey: .hvacAirFlow)
        batteryHeat = decodeLossyBinaryFlag(c, forKey: .batteryHeat)
        isDc = decodeLossyBinaryFlag(c, forKey: .isDc)
        acCurrentCode = decodeLossyInt(c, forKey: .acCurrentCode)
        chargeCurrentLimitLabel = decodeLossyString(c, forKey: .chargeCurrentLimitLabel)
        chargePortLocked = decodeLossyBinaryFlag(c, forKey: .chargePortLocked)
        chargingVoltageV = decodeLossyDouble(c, forKey: .chargingVoltageV)
        chargingCurrentA = decodeLossyDouble(c, forKey: .chargingCurrentA)
    }
}

/// Raw `telemetry_1hz` row returned by `/api/v1/overview` using snake_case DB column names,
/// with optional VHAL live fields accepting either snake_case or camelCase on decode.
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
    public var ready: Int?
    public var readySessionId: String?
    public var gear: String?
    public var inPark: Int?
    public var onePedal: Int?
    public var climateOn: Int?
    public var hvacFanLevel: Int?
    public var hvacAcOn: Int?
    public var hvacAutoOn: Int?
    public var hvacEcoOn: Int?
    public var hvacLoopMode: Int?
    public var hvacDefrostFront: Int?
    public var hvacDefrostRear: Int?
    public var hvacAirFlow: Int?
    public var seatHeatLeft: Int?
    public var seatHeatRight: Int?
    public var steeringHeat: Int?
    public var batteryHeat: Int?
    public var chargeCode: Int?
    public var gunConnected: Int?
    public var targetSoc: Double?
    public var chargeCurrentLimitA: Int?
    public var acCurrentCode: Int?
    public var chargeCurrentLimitLabel: String?
    public var chargePortLocked: Int?
    public var chargingPowerKw: Double?
    public var chargingVoltageV: Double?
    public var chargingCurrentA: Double?
    public var locked: Int?
    public var doorsOpen: Int?
    public var doorsOpenMask: Int?
    public var windowsOpen: Int?
    public var windowsOpenMask: Int?
    public var bonnetOpen: Int?
    public var bootOpen: Int?
    public var sunroofOpen: Int?
    public var handbrake: Int?
    public var auxV: Double?
    public var sensorTs: [String: Double]?

    enum CodingKeys: String, CodingKey {
        case vin, ts, lat, lon, heading, soc, charging, ready, gear, locked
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
        case readySessionId = "ready_session_id"
        case inPark = "in_park"
        case onePedal = "one_pedal"
        case climateOn = "climate_on"
        case hvacFanLevel = "hvac_fan_level"
        case hvacAcOn = "hvac_ac_on"
        case hvacAutoOn = "hvac_auto_on"
        case hvacEcoOn = "hvac_eco_on"
        case hvacLoopMode = "hvac_loop_mode"
        case hvacDefrostFront = "hvac_defrost_front"
        case hvacDefrostRear = "hvac_defrost_rear"
        case hvacAirFlow = "hvac_air_flow"
        case seatHeatLeft = "seat_heat_left"
        case seatHeatRight = "seat_heat_right"
        case steeringHeat = "steering_heat"
        case batteryHeat = "battery_heat"
        case chargeCode = "charge_code"
        case gunConnected = "gun_connected"
        case targetSoc = "target_soc"
        case chargeCurrentLimitA = "charge_current_limit_a"
        case acCurrentCode = "ac_current_code"
        case chargeCurrentLimitLabel = "charge_current_limit_label"
        case chargePortLocked = "charge_port_locked"
        case chargingPowerKw = "charging_power_kw"
        case chargingVoltageV = "charging_voltage_v"
        case chargingCurrentA = "charging_current_a"
        case doorsOpen = "doors_open"
        case doorsOpenMask = "doors_open_mask"
        case windowsOpen = "windows_open"
        case windowsOpenMask = "windows_open_mask"
        case bonnetOpen = "bonnet_open"
        case bootOpen = "boot_open"
        case sunroofOpen = "sunroof_open"
        case handbrake
        case auxV = "aux_v"
        case sensorTs = "sensor_ts"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let alt = try decoder.container(keyedBy: DynamicCodingKey.self)

        func dbl(_ key: CodingKeys, _ fallbacks: String...) -> Double? {
            if let v = decodeLossyDouble(c, forKey: key) { return v }
            for name in fallbacks {
                if let v = decodeLossyDouble(alt, forKey: DynamicCodingKey(name)) { return v }
            }
            return nil
        }
        func integer(_ key: CodingKeys, _ fallbacks: String...) -> Int? {
            if let v = decodeLossyInt(c, forKey: key) { return v }
            for name in fallbacks {
                if let v = decodeLossyInt(alt, forKey: DynamicCodingKey(name)) { return v }
            }
            return nil
        }
        func flag(_ key: CodingKeys, _ fallbacks: String...) -> Int? {
            if let v = decodeLossyBinaryFlag(c, forKey: key) { return v }
            for name in fallbacks {
                if let v = decodeLossyBinaryFlag(alt, forKey: DynamicCodingKey(name)) { return v }
            }
            return nil
        }
        func doorCount(_ key: CodingKeys, _ fallbacks: String...) -> Int? {
            if let v = decodeLossyCount0To4(c, forKey: key) { return v }
            for name in fallbacks {
                if let v = decodeLossyCount0To4(alt, forKey: DynamicCodingKey(name)) { return v }
            }
            return nil
        }
        func str(_ key: CodingKeys, _ fallbacks: String...) -> String? {
            if let v = decodeLossyString(c, forKey: key) { return v }
            for name in fallbacks {
                if let v = decodeLossyString(alt, forKey: DynamicCodingKey(name)) { return v }
            }
            return nil
        }

        vin = try? c.decodeIfPresent(String.self, forKey: .vin)
        ts = decodeLossyDouble(c, forKey: .ts)
        tripId = str(.tripId, "tripId")
        chargeId = str(.chargeId, "chargeId")
        lat = decodeLossyDouble(c, forKey: .lat)
        lon = decodeLossyDouble(c, forKey: .lon)
        heading = decodeLossyDouble(c, forKey: .heading)
        altitudeM = dbl(.altitudeM, "altitudeM")
        speedKmh = dbl(.speedKmh, "speedKmh")
        powerKw = dbl(.powerKw, "powerKw")
        soc = decodeLossyDouble(c, forKey: .soc)
        rangeKm = dbl(.rangeKm, "rangeKm")
        odometerKm = dbl(.odometerKm, "odometerKm")
        voltageV = dbl(.voltageV, "voltageV")
        currentA = dbl(.currentA, "currentA")
        battTempC = dbl(.battTempC, "battTempC")
        outsideTempC = dbl(.outsideTempC, "outsideTempC", "extTempC")
        insideTempC = dbl(.insideTempC, "insideTempC", "intTempC")
        consumedKwh = dbl(.consumedKwh, "consumedKwh")
        regenKwh = dbl(.regenKwh, "regenKwh")
        sohPct = dbl(.sohPct, "sohPct")
        tyreFlBar = dbl(.tyreFlBar, "tyreFlBar")
        tyreFrBar = dbl(.tyreFrBar, "tyreFrBar")
        tyreRlBar = dbl(.tyreRlBar, "tyreRlBar")
        tyreRrBar = dbl(.tyreRrBar, "tyreRrBar")
        tyreFlTempC = dbl(.tyreFlTempC, "tyreFlTempC")
        tyreFrTempC = dbl(.tyreFrTempC, "tyreFrTempC")
        tyreRlTempC = dbl(.tyreRlTempC, "tyreRlTempC")
        tyreRrTempC = dbl(.tyreRrTempC, "tyreRrTempC")
        charging = flag(.charging)
        isDc = flag(.isDc, "isDc")
        driveMode = str(.driveMode, "driveMode")
        regenLevel = str(.regenLevel, "regenLevel")
        hvacSetpointC = dbl(.hvacSetpointC, "hvacSetpointC")
        ready = flag(.ready)
        readySessionId = str(.readySessionId, "readySessionId")
        gear = str(.gear)
        inPark = flag(.inPark, "inPark")
        onePedal = flag(.onePedal, "onePedal")
        climateOn = flag(.climateOn, "climateOn")
        hvacFanLevel = integer(.hvacFanLevel, "hvacFanLevel")
        hvacAcOn = flag(.hvacAcOn, "hvacAcOn")
        hvacAutoOn = flag(.hvacAutoOn, "hvacAutoOn")
        hvacEcoOn = flag(.hvacEcoOn, "hvacEcoOn")
        hvacLoopMode = integer(.hvacLoopMode, "hvacLoopMode")
        hvacDefrostFront = flag(.hvacDefrostFront, "hvacDefrostFront")
        hvacDefrostRear = flag(.hvacDefrostRear, "hvacDefrostRear")
        hvacAirFlow = integer(.hvacAirFlow, "hvacAirFlow")
        seatHeatLeft = integer(.seatHeatLeft, "seatHeatLeft")
        seatHeatRight = integer(.seatHeatRight, "seatHeatRight")
        steeringHeat = flag(.steeringHeat, "steeringHeat")
        batteryHeat = flag(.batteryHeat, "batteryHeat")
        chargeCode = integer(.chargeCode, "chargeCode")
        gunConnected = flag(.gunConnected, "gunConnected")
        targetSoc = dbl(.targetSoc, "targetSoc")
        chargeCurrentLimitA = integer(.chargeCurrentLimitA, "chargeCurrentLimitA")
        acCurrentCode = integer(.acCurrentCode, "acCurrentCode")
        chargeCurrentLimitLabel = str(.chargeCurrentLimitLabel, "chargeCurrentLimitLabel")
        chargePortLocked = flag(.chargePortLocked, "chargePortLocked")
        chargingPowerKw = dbl(.chargingPowerKw, "chargingPowerKw")
        chargingVoltageV = dbl(.chargingVoltageV, "chargingVoltageV")
        chargingCurrentA = dbl(.chargingCurrentA, "chargingCurrentA")
        locked = flag(.locked)
        doorsOpen = doorCount(.doorsOpen, "doorsOpen")
        doorsOpenMask = integer(.doorsOpenMask, "doorsOpenMask")
        windowsOpen = doorCount(.windowsOpen, "windowsOpen")
        windowsOpenMask = integer(.windowsOpenMask, "windowsOpenMask")
        bonnetOpen = flag(.bonnetOpen, "bonnetOpen")
        bootOpen = flag(.bootOpen, "bootOpen")
        sunroofOpen = flag(.sunroofOpen, "sunroofOpen")
        handbrake = flag(.handbrake)
        auxV = dbl(.auxV, "auxV")
        sensorTs = decodeLossyTimestampMap(c, forKey: .sensorTs)
            ?? decodeLossyTimestampMap(alt, forKey: DynamicCodingKey("sensorTs"))
    }
}

/// Canonical 1 Hz live frame carried by `/api/v1/live/ws` (`live_frame`, `status.data`)
/// and `/api/mobile/action` (`liveState`). All fields are optional camelCase with lossy decoding.
public struct MgtServerLiveFrame: Codable, Sendable, Equatable {
    public var ts: Double?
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
    public var extTempC: Double?
    public var intTempC: Double?
    public var sohPct: Double?
    public var consumedKwh: Double?
    public var regenKwh: Double?
    public var ready: Int?
    public var readySessionId: String?
    public var driveMode: String?
    public var regenLevel: String?
    public var gear: String?
    public var inPark: Int?
    public var onePedal: Int?
    public var climateOn: Int?
    public var hvacSetpointC: Double?
    public var hvacFanLevel: Int?
    public var hvacAcOn: Int?
    public var hvacAutoOn: Int?
    public var hvacEcoOn: Int?
    public var hvacLoopMode: Int?
    public var hvacDefrostFront: Int?
    public var hvacDefrostRear: Int?
    public var hvacAirFlow: Int?
    public var seatHeatLeft: Int?
    public var seatHeatRight: Int?
    public var steeringHeat: Int?
    public var batteryHeat: Int?
    public var charging: Int?
    public var isDc: Int?
    public var chargeCode: Int?
    public var gunConnected: Int?
    public var targetSoc: Double?
    public var chargeCurrentLimitA: Int?
    public var acCurrentCode: Int?
    public var chargeCurrentLimitLabel: String?
    public var chargePortLocked: Int?
    public var chargingPowerKw: Double?
    public var chargingVoltageV: Double?
    public var chargingCurrentA: Double?
    public var locked: Int?
    public var doorsOpen: Int?
    public var doorsOpenMask: Int?
    public var windowsOpen: Int?
    public var windowsOpenMask: Int?
    public var bonnetOpen: Int?
    public var bootOpen: Int?
    public var sunroofOpen: Int?
    public var handbrake: Int?
    public var auxV: Double?
    public var tyreFlBar: Double?
    public var tyreFrBar: Double?
    public var tyreRlBar: Double?
    public var tyreRrBar: Double?
    public var tyreFlTempC: Double?
    public var tyreFrTempC: Double?
    public var tyreRlTempC: Double?
    public var tyreRrTempC: Double?
    public var sensorTs: [String: Double]?

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ts = decodeLossyDouble(c, forKey: .ts)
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
        extTempC = decodeLossyDouble(c, forKey: .extTempC)
        intTempC = decodeLossyDouble(c, forKey: .intTempC)
        sohPct = decodeLossyDouble(c, forKey: .sohPct)
        consumedKwh = decodeLossyDouble(c, forKey: .consumedKwh)
        regenKwh = decodeLossyDouble(c, forKey: .regenKwh)
        ready = decodeLossyBinaryFlag(c, forKey: .ready)
        readySessionId = decodeLossyString(c, forKey: .readySessionId)
        driveMode = decodeLossyString(c, forKey: .driveMode)
        regenLevel = decodeLossyString(c, forKey: .regenLevel)
        gear = decodeLossyString(c, forKey: .gear)
        inPark = decodeLossyBinaryFlag(c, forKey: .inPark)
        onePedal = decodeLossyBinaryFlag(c, forKey: .onePedal)
        climateOn = decodeLossyBinaryFlag(c, forKey: .climateOn)
        hvacSetpointC = decodeLossyDouble(c, forKey: .hvacSetpointC)
        hvacFanLevel = decodeLossyInt(c, forKey: .hvacFanLevel)
        hvacAcOn = decodeLossyBinaryFlag(c, forKey: .hvacAcOn)
        hvacAutoOn = decodeLossyBinaryFlag(c, forKey: .hvacAutoOn)
        hvacEcoOn = decodeLossyBinaryFlag(c, forKey: .hvacEcoOn)
        hvacLoopMode = decodeLossyInt(c, forKey: .hvacLoopMode)
        hvacDefrostFront = decodeLossyBinaryFlag(c, forKey: .hvacDefrostFront)
        hvacDefrostRear = decodeLossyBinaryFlag(c, forKey: .hvacDefrostRear)
        hvacAirFlow = decodeLossyInt(c, forKey: .hvacAirFlow)
        seatHeatLeft = decodeLossyInt(c, forKey: .seatHeatLeft)
        seatHeatRight = decodeLossyInt(c, forKey: .seatHeatRight)
        steeringHeat = decodeLossyBinaryFlag(c, forKey: .steeringHeat)
        batteryHeat = decodeLossyBinaryFlag(c, forKey: .batteryHeat)
        charging = decodeLossyBinaryFlag(c, forKey: .charging)
        isDc = decodeLossyBinaryFlag(c, forKey: .isDc)
        chargeCode = decodeLossyInt(c, forKey: .chargeCode)
        gunConnected = decodeLossyBinaryFlag(c, forKey: .gunConnected)
        targetSoc = decodeLossyDouble(c, forKey: .targetSoc)
        chargeCurrentLimitA = decodeLossyInt(c, forKey: .chargeCurrentLimitA)
        acCurrentCode = decodeLossyInt(c, forKey: .acCurrentCode)
        chargeCurrentLimitLabel = decodeLossyString(c, forKey: .chargeCurrentLimitLabel)
        chargePortLocked = decodeLossyBinaryFlag(c, forKey: .chargePortLocked)
        chargingPowerKw = decodeLossyDouble(c, forKey: .chargingPowerKw)
        chargingVoltageV = decodeLossyDouble(c, forKey: .chargingVoltageV)
        chargingCurrentA = decodeLossyDouble(c, forKey: .chargingCurrentA)
        locked = decodeLossyBinaryFlag(c, forKey: .locked)
        doorsOpen = decodeLossyCount0To4(c, forKey: .doorsOpen)
        doorsOpenMask = decodeLossyInt(c, forKey: .doorsOpenMask)
        windowsOpen = decodeLossyCount0To4(c, forKey: .windowsOpen)
        windowsOpenMask = decodeLossyInt(c, forKey: .windowsOpenMask)
        bonnetOpen = decodeLossyBinaryFlag(c, forKey: .bonnetOpen)
        bootOpen = decodeLossyBinaryFlag(c, forKey: .bootOpen)
        sunroofOpen = decodeLossyBinaryFlag(c, forKey: .sunroofOpen)
        handbrake = decodeLossyBinaryFlag(c, forKey: .handbrake)
        auxV = decodeLossyDouble(c, forKey: .auxV)
        tyreFlBar = decodeLossyDouble(c, forKey: .tyreFlBar)
        tyreFrBar = decodeLossyDouble(c, forKey: .tyreFrBar)
        tyreRlBar = decodeLossyDouble(c, forKey: .tyreRlBar)
        tyreRrBar = decodeLossyDouble(c, forKey: .tyreRrBar)
        tyreFlTempC = decodeLossyDouble(c, forKey: .tyreFlTempC)
        tyreFrTempC = decodeLossyDouble(c, forKey: .tyreFrTempC)
        tyreRlTempC = decodeLossyDouble(c, forKey: .tyreRlTempC)
        tyreRrTempC = decodeLossyDouble(c, forKey: .tyreRrTempC)
        sensorTs = decodeLossyTimestampMap(c, forKey: .sensorTs)
    }

    public func fieldTimestamp(_ field: String) -> Double {
        let raw = sensorTs?[field] ?? ts ?? 0
        guard raw.isFinite, raw > 0 else { return 0 }
        return raw < 1e12 ? raw * 1000.0 : raw
    }

    /// Merges non-nil fields from `incoming` into `self` per field timestamp, keeping
    /// previously received values when a partial frame omits them or carries older data.
    public func merging(incoming: MgtServerLiveFrame) -> MgtServerLiveFrame {
        var out = self
        var mergedTs = out.sensorTs ?? [:]
        let outBase = out.fieldTimestamp("ts")
        let inBase = incoming.fieldTimestamp("ts")

        func mergeField<T>(_ field: String, _ kp: WritableKeyPath<MgtServerLiveFrame, T?>) {
            if out[keyPath: kp] != nil, mergedTs[field] == nil, outBase > 0 {
                mergedTs[field] = outBase
            }
            guard let newVal = incoming[keyPath: kp] else { return }
            let oldTime = out.fieldTimestamp(field)
            let newTime = incoming.fieldTimestamp(field)
            if out[keyPath: kp] == nil || (newTime > 0 && newTime >= oldTime) {
                out[keyPath: kp] = newVal
                if newTime > 0 { mergedTs[field] = newTime }
            }
        }

        mergeField("lat", \.lat)
        mergeField("lon", \.lon)
        mergeField("heading", \.heading)
        mergeField("altitudeM", \.altitudeM)
        mergeField("speedKmh", \.speedKmh)
        mergeField("powerKw", \.powerKw)
        mergeField("soc", \.soc)
        mergeField("rangeKm", \.rangeKm)
        mergeField("odometerKm", \.odometerKm)
        mergeField("voltageV", \.voltageV)
        mergeField("currentA", \.currentA)
        mergeField("battTempC", \.battTempC)
        mergeField("extTempC", \.extTempC)
        mergeField("intTempC", \.intTempC)
        mergeField("sohPct", \.sohPct)
        mergeField("consumedKwh", \.consumedKwh)
        mergeField("regenKwh", \.regenKwh)
        mergeField("ready", \.ready)
        mergeField("readySessionId", \.readySessionId)
        mergeField("driveMode", \.driveMode)
        mergeField("regenLevel", \.regenLevel)
        mergeField("gear", \.gear)
        mergeField("inPark", \.inPark)
        mergeField("onePedal", \.onePedal)
        mergeField("climateOn", \.climateOn)
        mergeField("hvacSetpointC", \.hvacSetpointC)
        mergeField("hvacFanLevel", \.hvacFanLevel)
        mergeField("hvacAcOn", \.hvacAcOn)
        mergeField("hvacAutoOn", \.hvacAutoOn)
        mergeField("hvacEcoOn", \.hvacEcoOn)
        mergeField("hvacLoopMode", \.hvacLoopMode)
        mergeField("hvacDefrostFront", \.hvacDefrostFront)
        mergeField("hvacDefrostRear", \.hvacDefrostRear)
        mergeField("hvacAirFlow", \.hvacAirFlow)
        mergeField("seatHeatLeft", \.seatHeatLeft)
        mergeField("seatHeatRight", \.seatHeatRight)
        mergeField("steeringHeat", \.steeringHeat)
        mergeField("batteryHeat", \.batteryHeat)
        mergeField("charging", \.charging)
        mergeField("isDc", \.isDc)
        mergeField("chargeCode", \.chargeCode)
        mergeField("gunConnected", \.gunConnected)
        mergeField("targetSoc", \.targetSoc)
        mergeField("chargeCurrentLimitA", \.chargeCurrentLimitA)
        mergeField("acCurrentCode", \.acCurrentCode)
        mergeField("chargeCurrentLimitLabel", \.chargeCurrentLimitLabel)
        mergeField("chargePortLocked", \.chargePortLocked)
        mergeField("chargingPowerKw", \.chargingPowerKw)
        mergeField("chargingVoltageV", \.chargingVoltageV)
        mergeField("chargingCurrentA", \.chargingCurrentA)
        mergeField("locked", \.locked)

        if let newDoors = incoming.doorsOpen {
            let oldTime = self.fieldTimestamp("doorsOpen")
            let newTime = incoming.fieldTimestamp("doorsOpen")
            if out.doorsOpen == nil || (newTime > 0 && newTime >= oldTime) {
                let prevDoors = out.doorsOpen
                let prevMask = out.doorsOpenMask
                out.doorsOpen = newDoors
                if newTime > 0 { mergedTs["doorsOpen"] = newTime }
                if newDoors == 0 {
                    out.doorsOpenMask = 0
                    if newTime > 0 { mergedTs["doorsOpenMask"] = newTime }
                } else if let mask = incoming.doorsOpenMask {
                    out.doorsOpenMask = mask
                    let maskTime = incoming.fieldTimestamp("doorsOpenMask")
                    if maskTime > 0 { mergedTs["doorsOpenMask"] = maskTime }
                } else if prevMask == 0 || (prevDoors != nil && prevDoors != newDoors) {
                    out.doorsOpenMask = nil
                    mergedTs.removeValue(forKey: "doorsOpenMask")
                }
            }
        }
        if let newWindows = incoming.windowsOpen {
            let oldTime = self.fieldTimestamp("windowsOpen")
            let newTime = incoming.fieldTimestamp("windowsOpen")
            if out.windowsOpen == nil || (newTime > 0 && newTime >= oldTime) {
                let prevWindows = out.windowsOpen
                let prevMask = out.windowsOpenMask
                out.windowsOpen = newWindows
                if newTime > 0 { mergedTs["windowsOpen"] = newTime }
                if newWindows == 0 {
                    out.windowsOpenMask = 0
                    if newTime > 0 { mergedTs["windowsOpenMask"] = newTime }
                } else if let mask = incoming.windowsOpenMask {
                    out.windowsOpenMask = mask
                    let maskTime = incoming.fieldTimestamp("windowsOpenMask")
                    if maskTime > 0 { mergedTs["windowsOpenMask"] = maskTime }
                } else if prevMask == 0 || (prevWindows != nil && prevWindows != newWindows) {
                    out.windowsOpenMask = nil
                    mergedTs.removeValue(forKey: "windowsOpenMask")
                }
            }
        }

        mergeField("bonnetOpen", \.bonnetOpen)
        mergeField("bootOpen", \.bootOpen)
        mergeField("sunroofOpen", \.sunroofOpen)
        mergeField("handbrake", \.handbrake)
        mergeField("auxV", \.auxV)
        mergeField("tyreFlBar", \.tyreFlBar)
        mergeField("tyreFrBar", \.tyreFrBar)
        mergeField("tyreRlBar", \.tyreRlBar)
        mergeField("tyreRrBar", \.tyreRrBar)
        mergeField("tyreFlTempC", \.tyreFlTempC)
        mergeField("tyreFrTempC", \.tyreFrTempC)
        mergeField("tyreRlTempC", \.tyreRlTempC)
        mergeField("tyreRrTempC", \.tyreRrTempC)

        // Clearing rule: MAX (acCurrentCode == 4 or label "MAX") supersedes stale chargeCurrentLimitA.
        let acIsMax = incoming.acCurrentCode == 4
        let labelIsMax = incoming.chargeCurrentLimitLabel?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased() == "MAX"
        if acIsMax || labelIsMax {
            let maxTime = max(
                acIsMax ? incoming.fieldTimestamp("acCurrentCode") : 0,
                labelIsMax ? incoming.fieldTimestamp("chargeCurrentLimitLabel") : 0
            )
            let prevLimitTime = self.chargeCurrentLimitA != nil ? self.fieldTimestamp("chargeCurrentLimitA") : 0
            let incomingLimitIsNilOrZero = incoming.chargeCurrentLimitA == nil || incoming.chargeCurrentLimitA == 0
            let incomingLimitNotNewer = incoming.chargeCurrentLimitA != nil && maxTime >= incoming.fieldTimestamp("chargeCurrentLimitA")
            if (incomingLimitIsNilOrZero || incomingLimitNotNewer),
               maxTime > 0, maxTime >= prevLimitTime {
                out.chargeCurrentLimitA = nil
                mergedTs.removeValue(forKey: "chargeCurrentLimitA")
            }
        } else if out.acCurrentCode == 4 || out.chargeCurrentLimitLabel?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased() == "MAX", out.chargeCurrentLimitA != nil {
            let outAcTime = out.acCurrentCode == 4 ? (mergedTs["acCurrentCode"] ?? outBase) : 0
            let outLabelTime = out.chargeCurrentLimitLabel?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased() == "MAX" ? (mergedTs["chargeCurrentLimitLabel"] ?? outBase) : 0
            let maxTime = max(outAcTime, outLabelTime)
            if maxTime > 0 && (mergedTs["chargeCurrentLimitA"] ?? 0) <= maxTime {
                out.chargeCurrentLimitA = nil
                mergedTs.removeValue(forKey: "chargeCurrentLimitA")
            }
        }

        // Clearing rule: charging == 0 clears stale charging power/voltage/current readings.
        if incoming.charging == 0 {
            let chgTime = incoming.fieldTimestamp("charging")
            func clearChargingMetric(_ field: String, _ kp: WritableKeyPath<MgtServerLiveFrame, Double?>) {
                let incomingMetricTime = incoming[keyPath: kp] != nil ? incoming.fieldTimestamp(field) : 0
                if incomingMetricTime > chgTime { return }
                let prevMetricTime = self[keyPath: kp] != nil ? self.fieldTimestamp(field) : 0
                if chgTime > 0 && chgTime >= prevMetricTime {
                    out[keyPath: kp] = nil
                    mergedTs.removeValue(forKey: field)
                }
            }
            clearChargingMetric("chargingPowerKw", \.chargingPowerKw)
            clearChargingMetric("chargingVoltageV", \.chargingVoltageV)
            clearChargingMetric("chargingCurrentA", \.chargingCurrentA)
        } else if out.charging == 0 {
            let chgTime = mergedTs["charging"] ?? outBase
            if chgTime > 0 {
                func clearStaleMetric(_ field: String, _ kp: WritableKeyPath<MgtServerLiveFrame, Double?>) {
                    if out[keyPath: kp] != nil && (mergedTs[field] ?? 0) <= chgTime {
                        out[keyPath: kp] = nil
                        mergedTs.removeValue(forKey: field)
                    }
                }
                clearStaleMetric("chargingPowerKw", \.chargingPowerKw)
                clearStaleMetric("chargingVoltageV", \.chargingVoltageV)
                clearStaleMetric("chargingCurrentA", \.chargingCurrentA)
            }
        }

        if inBase >= outBase && inBase > 0 {
            out.ts = inBase
        }
        out.sensorTs = mergedTs.isEmpty ? nil : mergedTs
        return out
    }
}

public struct MgtServerActionResponse: Codable, Sendable, Equatable {
    public var ok: Bool
    public var via: String?
    public var verified: Bool?
    public var rejected: Bool?
    public var reason: String?
    public var error: String?
    public var message: String?
    public var fallbackReason: String?
    public var verifyDelaysSec: [Double]?
    public var requestId: String?
    public var liveState: MgtServerLiveFrame?

    public init(
        ok: Bool,
        via: String? = nil,
        verified: Bool? = nil,
        rejected: Bool? = nil,
        reason: String? = nil,
        error: String? = nil,
        message: String? = nil,
        fallbackReason: String? = nil,
        verifyDelaysSec: [Double]? = nil,
        requestId: String? = nil,
        liveState: MgtServerLiveFrame? = nil
    ) {
        self.ok = ok
        self.via = via
        self.verified = verified
        self.rejected = rejected
        self.reason = reason
        self.error = error
        self.message = message
        self.fallbackReason = fallbackReason
        self.verifyDelaysSec = verifyDelaysSec
        self.requestId = requestId
        self.liveState = liveState
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = decodeLossyBool(c, forKey: .ok) ?? false
        via = try? c.decodeIfPresent(String.self, forKey: .via)
        verified = decodeLossyBool(c, forKey: .verified)
        rejected = decodeLossyBool(c, forKey: .rejected)
        reason = try? c.decodeIfPresent(String.self, forKey: .reason)
        error = try? c.decodeIfPresent(String.self, forKey: .error)
        message = try? c.decodeIfPresent(String.self, forKey: .message)
        fallbackReason = try? c.decodeIfPresent(String.self, forKey: .fallbackReason)
        if let rawDelays = try? c.decodeIfPresent([Double].self, forKey: .verifyDelaysSec) {
            verifyDelaysSec = rawDelays.filter(\.isFinite)
        } else {
            verifyDelaysSec = nil
        }
        requestId = try? c.decodeIfPresent(String.self, forKey: .requestId)
        liveState = try? c.decodeIfPresent(MgtServerLiveFrame.self, forKey: .liveState)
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
    public var mg4controlConnected: Bool?
    public var liveViewers: Int?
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
        mg4controlConnected = decodeLossyBool(c, forKey: .mg4controlConnected)
        liveViewers = decodeLossyInt(c, forKey: .liveViewers)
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
    public var pollChargingMin: Int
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
        pollChargingMin: Int = 5,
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
        self.pollChargingMin = pollChargingMin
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
        pollChargingMin = min(60, max(2, decodeLossyInt(c, forKey: .pollChargingMin) ?? 5))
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
    public var pollChargingMin: Int?
    public var mg4controlActiveWindowMin: Int?
    public var minTripDistanceKm: Double?
    public var dataPaused: Bool?
    public var savedPlaces: [MgtServerSavedPlace]?

    public init(
        acPriceTry: Double? = nil,
        dcPriceTry: Double? = nil,
        pollIdleMin: Int? = nil,
        pollNightMin: Int? = nil,
        pollChargingMin: Int? = nil,
        mg4controlActiveWindowMin: Int? = nil,
        minTripDistanceKm: Double? = nil,
        dataPaused: Bool? = nil,
        savedPlaces: [MgtServerSavedPlace]? = nil
    ) {
        self.acPriceTry = acPriceTry
        self.dcPriceTry = dcPriceTry
        self.pollIdleMin = pollIdleMin
        self.pollNightMin = pollNightMin
        self.pollChargingMin = pollChargingMin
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
        if let pollChargingMin { try c.encode(pollChargingMin, forKey: .pollChargingMin) }
        if let mg4controlActiveWindowMin { try c.encode(mg4controlActiveWindowMin, forKey: .mg4controlActiveWindowMin) }
        if let minTripDistanceKm { try c.encode(minTripDistanceKm, forKey: .minTripDistanceKm) }
        if let dataPaused { try c.encode(dataPaused, forKey: .dataPaused) }
        if let savedPlaces { try c.encode(savedPlaces, forKey: .savedPlaces) }
    }
}

public struct MgtServerWidgetSummary: Codable, Sendable, Equatable {
    public var ok: Bool
    public var activeVin: String?
    public var vehicleTitle: String?
    public var soc: Double?
    public var rangeKm: Double?
    public var targetSoc: Double?
    public var locked: Int?
    public var climateOn: Int?
    public var charging: Int?
    public var gunConnected: Int?
    public var isDc: Int?
    public var chargingPowerKw: Double?
    public var chargeRemainingMin: Double?
    public var chargeRemainingTs: Double?
    public var speedKmh: Double?
    public var updatedAt: Double?
    public var mg4controlLive: Bool
    public var mg4controlConnected: Bool?
    public var serverTime: Double

    public init(
        ok: Bool = true,
        activeVin: String? = nil,
        vehicleTitle: String? = nil,
        soc: Double? = nil,
        rangeKm: Double? = nil,
        targetSoc: Double? = nil,
        locked: Int? = nil,
        climateOn: Int? = nil,
        charging: Int? = nil,
        gunConnected: Int? = nil,
        isDc: Int? = nil,
        chargingPowerKw: Double? = nil,
        chargeRemainingMin: Double? = nil,
        chargeRemainingTs: Double? = nil,
        speedKmh: Double? = nil,
        updatedAt: Double? = nil,
        mg4controlLive: Bool = false,
        mg4controlConnected: Bool? = nil,
        serverTime: Double = 0
    ) {
        self.ok = ok
        self.activeVin = activeVin
        self.vehicleTitle = vehicleTitle
        self.soc = soc
        self.rangeKm = rangeKm
        self.targetSoc = targetSoc
        self.locked = locked
        self.climateOn = climateOn
        self.charging = charging
        self.gunConnected = gunConnected
        self.isDc = isDc
        self.chargingPowerKw = chargingPowerKw
        self.chargeRemainingMin = chargeRemainingMin
        self.chargeRemainingTs = chargeRemainingTs
        self.speedKmh = speedKmh
        self.updatedAt = updatedAt
        self.mg4controlLive = mg4controlLive
        self.mg4controlConnected = mg4controlConnected
        self.serverTime = serverTime
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = decodeLossyBool(c, forKey: .ok) ?? false
        activeVin = try? c.decodeIfPresent(String.self, forKey: .activeVin)
        vehicleTitle = try? c.decodeIfPresent(String.self, forKey: .vehicleTitle)
        soc = decodeLossyDouble(c, forKey: .soc)
        rangeKm = decodeLossyDouble(c, forKey: .rangeKm)
        targetSoc = decodeLossyDouble(c, forKey: .targetSoc)
        locked = decodeLossyBinaryFlag(c, forKey: .locked)
        climateOn = decodeLossyBinaryFlag(c, forKey: .climateOn)
        charging = decodeLossyBinaryFlag(c, forKey: .charging)
        gunConnected = decodeLossyBinaryFlag(c, forKey: .gunConnected)
        isDc = decodeLossyBinaryFlag(c, forKey: .isDc)
        chargingPowerKw = decodeLossyDouble(c, forKey: .chargingPowerKw)
        chargeRemainingMin = decodeLossyDouble(c, forKey: .chargeRemainingMin)
        chargeRemainingTs = decodeLossyDouble(c, forKey: .chargeRemainingTs)
        speedKmh = decodeLossyDouble(c, forKey: .speedKmh)
        updatedAt = decodeLossyDouble(c, forKey: .updatedAt)
        mg4controlLive = decodeLossyBool(c, forKey: .mg4controlLive) ?? false
        mg4controlConnected = decodeLossyBool(c, forKey: .mg4controlConnected)
        serverTime = decodeLossyDouble(c, forKey: .serverTime) ?? 0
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
