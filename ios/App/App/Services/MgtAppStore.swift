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
    var liveFrameByVin: [String: MgtServerLiveFrame] = [:]
    var liveWsConnected = false
    var mg4controlConnected: Bool? = nil

    var navigationPath: [MgtRoute] = []
    var activeSheet: MgtSheet?
    var isRefreshing = false
    private var vehicleRefreshPending = false
    var isLocationRefreshing = false
    var sendingSlots: Set<String> = []
    var lastPollAt: Double?
    var nextPollAt: Double?
    var lastError: String?
    var toast: MgtToast?
    var commandStatus: MgtCommandStatus?
    var apiUsage = MgtApiUsageStats()
    var targetClimateTemp: Int = 22
    var notificationsGranted = false
    var liveActivitiesEnabled = false
    var backgroundRefreshStatusLabel: String = "Bilinmiyor"
    var lastBackgroundRefreshAt: Double?
    var dbSizeBytes: Int64 = 0
    var oldestSampleTs: Double?

    // MARK: - Private
    private let db = MgtLocalDatabase.shared
    private let shared = MgtSharedStore.shared
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private let liveStream = MgtLiveStreamClient()
    private var isLiveStreamConfigured = false
    private var isForeground = true
    private var liveFrameReceivedAtMsByVin: [String: Double] = [:]
    private var pendingLivePersistLocationByVin: [String: MgtVehicleLocation] = [:]
    private var lastWidgetLiveSyncAt: Double = 0
    private var lastPersistedLiveLocationAt: Double = 0
    private var lastWidgetReloadKey: String = ""
    private var lastObservedChargingForBg: Bool? = nil
    private var pollTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var commandDismissTask: Task<Void, Never>?
    private var verifyTasksByFamily: [String: Task<Void, Never>] = [:]
    private var rateLimitUntilMs: Double = 0
    private var consecutivePollFailures: Int = 0
    private var quickActionObserver: NSObjectProtocol?
    private var meta: [String: Any] = [:]
    private var lastHistoryFetch = Date.distantPast
    private var lastServerSyncAttemptMs: Double = 0
    private var hasSyncedPlacesFromServer = false

    // MARK: - Computed Properties
    var currentServerUrl: String {
        MgtServerClient.normalizeServerUrl(serverUrl) ?? MgtServerClient.defaultServerUrl
    }

    var isServerMode: Bool {
        profile.mode == "server" && !MgtKeychain.get("account_token").isEmpty
    }

    var isMg4ControlLive: Bool {
        if mg4controlConnected == true { return true }
        guard let ov = serverOverview, ov.mg4controlLive else { return false }
        guard let curVin = currentVehicle?.vin, let ovVin = ov.activeVin, !ovVin.isEmpty else {
            return ov.mg4controlLive
        }
        return normalizedVinKey(curVin) == normalizedVinKey(ovVin)
    }

    var isSignedIn: Bool {
        if profile.ismart != nil { return true }
        if profile.mode == "server", !MgtKeychain.get("account_token").isEmpty { return true }
        return false
    }

    var visibleVehicles: [MgtVehicle] {
        vehicles
            .filter { ($0.active ?? 1) == 1 && !$0.isDemo }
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
        var sample = MgtSample.coalesceLastValid(samples: currentSamples)
        guard isServerMode, let activeVin = currentVehicle?.vin else {
            return sample
        }
        let targetNorm = normalizedVinKey(activeVin)
        let ls = serverOverview?.latestSample.flatMap { item -> MgtServerLatestSample? in
            let v = (item.vin ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            return (v.isEmpty || v == targetNorm) ? item : nil
        }
        let hz = serverOverview?.latest1hz.flatMap { item -> MgtServerLatest1Hz? in
            let v = (item.vin ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            return (v.isEmpty || v == targetNorm) ? item : nil
        }
        let lf = liveFrameByVin[targetNorm]

        if sample == nil {
            let lsTs = normalizeEpochMs(ls?.ts)
            let hzTs = normalizeEpochMs(hz?.ts)
            let lfTs = normalizeEpochMs(lf?.ts)
            if ls != nil || hz != nil || lf != nil {
                let newestTs = max(lsTs, max(hzTs, lfTs))
                let src = (lfTs >= lsTs && lfTs >= hzTs && lf != nil)
                    ? "mg4control"
                    : (hzTs >= lsTs && hz != nil ? "mg4control" : (ls?.source ?? "server"))
                sample = MgtSample(vin: activeVin, ts: newestTs, source: src)
            }
        }
        guard var merged = sample else { return nil }

        // Freeze each existing reading before changing the envelope's time and source.
        if merged.statusTs != nil { merged.stamp("statusTs", merged.observedAt("statusTs")) }
        if merged.soc != nil { merged.stamp("soc", merged.observedAt("soc")) }
        if merged.rangeKm != nil { merged.stamp("rangeKm", merged.observedAt("rangeKm")) }
        if merged.auxV != nil { merged.stamp("auxV", merged.observedAt("auxV")) }
        if merged.extTempC != nil { merged.stamp("extTempC", merged.observedAt("extTempC")) }
        if merged.intTempC != nil { merged.stamp("intTempC", merged.observedAt("intTempC")) }
        if merged.tyreFlBar != nil { merged.stamp("tyreFlBar", merged.observedAt("tyreFlBar")) }
        if merged.tyreFrBar != nil { merged.stamp("tyreFrBar", merged.observedAt("tyreFrBar")) }
        if merged.tyreRlBar != nil { merged.stamp("tyreRlBar", merged.observedAt("tyreRlBar")) }
        if merged.tyreRrBar != nil { merged.stamp("tyreRrBar", merged.observedAt("tyreRrBar")) }
        if merged.tyreFlTempC != nil { merged.stamp("tyreFlTempC", merged.observedAt("tyreFlTempC")) }
        if merged.tyreFrTempC != nil { merged.stamp("tyreFrTempC", merged.observedAt("tyreFrTempC")) }
        if merged.tyreRlTempC != nil { merged.stamp("tyreRlTempC", merged.observedAt("tyreRlTempC")) }
        if merged.tyreRrTempC != nil { merged.stamp("tyreRrTempC", merged.observedAt("tyreRrTempC")) }
        if merged.battTempC != nil { merged.stamp("battTempC", merged.observedAt("battTempC")) }
        if merged.sohPct != nil { merged.stamp("sohPct", merged.observedAt("sohPct")) }
        if merged.driveMode != nil { merged.stamp("driveMode", merged.observedAt("driveMode")) }
        if merged.regenLevel != nil { merged.stamp("regenLevel", merged.observedAt("regenLevel")) }
        if merged.hvacSetpointC != nil { merged.stamp("hvacSetpointC", merged.observedAt("hvacSetpointC")) }
        if merged.hvacFanLevel != nil { merged.stamp("hvacFanLevel", merged.observedAt("hvacFanLevel")) }
        if merged.hvacAcOn != nil { merged.stamp("hvacAcOn", merged.observedAt("hvacAcOn")) }
        if merged.hvacAutoOn != nil { merged.stamp("hvacAutoOn", merged.observedAt("hvacAutoOn")) }
        if merged.hvacEcoOn != nil { merged.stamp("hvacEcoOn", merged.observedAt("hvacEcoOn")) }
        if merged.hvacLoopMode != nil { merged.stamp("hvacLoopMode", merged.observedAt("hvacLoopMode")) }
        if merged.hvacDefrostFront != nil { merged.stamp("hvacDefrostFront", merged.observedAt("hvacDefrostFront")) }
        if merged.hvacDefrostRear != nil { merged.stamp("hvacDefrostRear", merged.observedAt("hvacDefrostRear")) }
        if merged.hvacAirFlow != nil { merged.stamp("hvacAirFlow", merged.observedAt("hvacAirFlow")) }
        if merged.chargePortLocked != nil { merged.stamp("chargePortLocked", merged.observedAt("chargePortLocked")) }
        if merged.gear != nil { merged.stamp("gear", merged.observedAt("gear")) }
        if merged.inPark != nil { merged.stamp("inPark", merged.observedAt("inPark")) }
        if merged.onePedal != nil { merged.stamp("onePedal", merged.observedAt("onePedal")) }
        if merged.acCurrentCode != nil { merged.stamp("acCurrentCode", merged.observedAt("acCurrentCode")) }
        if merged.chargeCurrentLimitLabel != nil { merged.stamp("chargeCurrentLimitLabel", merged.observedAt("chargeCurrentLimitLabel")) }
        if merged.locked != nil { merged.stamp("locked", merged.observedAt("locked")) }
        if merged.bonnetOpen != nil { merged.stamp("bonnetOpen", merged.observedAt("bonnetOpen")) }
        if merged.bootOpen != nil { merged.stamp("bootOpen", merged.observedAt("bootOpen")) }
        if merged.sunroofOpen != nil { merged.stamp("sunroofOpen", merged.observedAt("sunroofOpen")) }
        if merged.handbrake != nil { merged.stamp("handbrake", merged.observedAt("handbrake")) }
        if merged.engineOn != nil { merged.stamp("engineOn", merged.observedAt("engineOn")) }
        if merged.powerMode != nil { merged.stamp("powerMode", merged.observedAt("powerMode")) }
        if merged.speedKmh != nil { merged.stamp("speedKmh", merged.observedAt("speedKmh")) }
        if merged.climateOn != nil { merged.stamp("climateOn", merged.observedAt("climateOn")) }
        if merged.seatHeatLeft != nil { merged.stamp("seatHeatLeft", merged.observedAt("seatHeatLeft")) }
        if merged.seatHeatRight != nil { merged.stamp("seatHeatRight", merged.observedAt("seatHeatRight")) }
        if merged.steeringHeat != nil { merged.stamp("steeringHeat", merged.observedAt("steeringHeat")) }
        if merged.batteryHeat != nil { merged.stamp("batteryHeat", merged.observedAt("batteryHeat")) }
        if merged.charging != nil { merged.stamp("charging", merged.observedAt("charging")) }
        if merged.chargeCode != nil { merged.stamp("chargeCode", merged.observedAt("chargeCode")) }
        if merged.gunConnected != nil { merged.stamp("gunConnected", merged.observedAt("gunConnected")) }
        if merged.chargingPowerKw != nil { merged.stamp("chargingPowerKw", merged.observedAt("chargingPowerKw")) }
        if merged.chargingVoltageV != nil { merged.stamp("chargingVoltageV", merged.observedAt("chargingVoltageV")) }
        if merged.chargingCurrentA != nil { merged.stamp("chargingCurrentA", merged.observedAt("chargingCurrentA")) }
        if merged.chargeRemainingMin != nil { merged.stamp("chargeRemainingMin", merged.observedAt("chargeRemainingMin")) }
        if merged.chargeCurrentLimitA != nil { merged.stamp("chargeCurrentLimitA", merged.observedAt("chargeCurrentLimitA")) }
        if merged.targetSoc != nil { merged.stamp("targetSoc", merged.observedAt("targetSoc")) }
        if merged.batteryCapacityKwh != nil { merged.stamp("batteryCapacityKwh", merged.observedAt("batteryCapacityKwh")) }
        if merged.lat != nil { merged.stamp("lat", merged.observedAt("lat")) }
        if merged.lon != nil { merged.stamp("lon", merged.observedAt("lon")) }
        if merged.heading != nil { merged.stamp("heading", merged.observedAt("heading")) }
        if merged.doorsOpen != nil { merged.stamp("doorsOpen", merged.observedAt("doorsOpen")) }
        if merged.windowsOpen != nil { merged.stamp("windowsOpen", merged.observedAt("windowsOpen")) }
        if merged.odometerKm != nil { merged.stamp("odometerKm", merged.observedAt("odometerKm")) }

        // Apply latestSample (older fills nils; newer overrides non-nils)
        if let ls {
            let lsTs = normalizeEpochMs(ls.ts)
            let sourceTime = ls.statusTs.map { normalizeEpochMs($0) } ?? (ls.source == "cached" ? 0 : lsTs)
            let newer = lsTs >= merged.ts
            if newer, lsTs > 0 {
                merged.ts = lsTs
                if let src = ls.source, !src.isEmpty { merged.source = src }
            }
            func lsFieldTs(_ field: String) -> Double {
                if let raw = ls.sensorTs?[field] {
                    let norm = normalizeEpochMs(raw)
                    if norm > 0 { return norm }
                }
                return sourceTime
            }
            func apply<T>(_ field: String, _ key: WritableKeyPath<MgtSample, T?>, _ val: T?, tsKey: String? = nil) {
                guard let val else { return }
                let measurement = lsFieldTs(tsKey ?? field)
                if merged[keyPath: key] == nil || (measurement > 0 && measurement >= (merged.observedAt(field) ?? 0)) {
                    merged[keyPath: key] = val
                    merged.stamp(field, measurement)
                }
            }
            apply("statusTs", \.statusTs, ls.statusTs)
            apply("soc", \.soc, ls.soc)
            apply("rangeKm", \.rangeKm, ls.rangeKm)
            if let odo = ls.odometerKm, odo > 0 {
                let odoTs = lsFieldTs("odometerKm")
                if (merged.odometerKm ?? 0) <= 0 || (odoTs > 0 && odoTs >= (merged.observedAt("odometerKm") ?? 0)) {
                    merged.odometerKm = odo
                    merged.stamp("odometerKm", odoTs)
                }
            }
            apply("auxV", \.auxV, ls.auxV)
            apply("extTempC", \.extTempC, ls.extTempC)
            apply("intTempC", \.intTempC, ls.intTempC)
            apply("tyreFlBar", \.tyreFlBar, ls.tyreFlBar)
            apply("tyreFrBar", \.tyreFrBar, ls.tyreFrBar)
            apply("tyreRlBar", \.tyreRlBar, ls.tyreRlBar)
            apply("tyreRrBar", \.tyreRrBar, ls.tyreRrBar)
            apply("tyreFlTempC", \.tyreFlTempC, ls.tyreFlTempC)
            apply("tyreFrTempC", \.tyreFrTempC, ls.tyreFrTempC)
            apply("tyreRlTempC", \.tyreRlTempC, ls.tyreRlTempC)
            apply("tyreRrTempC", \.tyreRrTempC, ls.tyreRrTempC)
            apply("battTempC", \.battTempC, ls.battTempC)
            apply("sohPct", \.sohPct, ls.sohPct)
            apply("driveMode", \.driveMode, ls.driveMode)
            apply("regenLevel", \.regenLevel, ls.regenLevel)
            apply("gear", \.gear, ls.gear)
            apply("inPark", \.inPark, ls.inPark)
            apply("onePedal", \.onePedal, ls.onePedal)
            apply("hvacSetpointC", \.hvacSetpointC, ls.hvacSetpointC)
            apply("hvacFanLevel", \.hvacFanLevel, ls.hvacFanLevel)
            apply("hvacAcOn", \.hvacAcOn, ls.hvacAcOn)
            apply("hvacAutoOn", \.hvacAutoOn, ls.hvacAutoOn)
            apply("hvacEcoOn", \.hvacEcoOn, ls.hvacEcoOn)
            apply("hvacLoopMode", \.hvacLoopMode, ls.hvacLoopMode)
            apply("hvacDefrostFront", \.hvacDefrostFront, ls.hvacDefrostFront)
            apply("hvacDefrostRear", \.hvacDefrostRear, ls.hvacDefrostRear)
            apply("hvacAirFlow", \.hvacAirFlow, ls.hvacAirFlow)
            apply("locked", \.locked, ls.locked)
            if let d = ls.doorsOpen {
                let dTs = lsFieldTs("doorsOpen")
                if merged.doorsOpen == nil || (dTs > 0 && dTs >= (merged.observedAt("doorsOpen") ?? 0)) {
                    let prevDoors = merged.doorsOpen
                    let prevMask = merged.doorsOpenMask
                    merged.doorsOpen = d
                    merged.stamp("doorsOpen", dTs)
                    if d == 0 {
                        merged.doorsOpenMask = 0
                        merged.stamp("doorsOpenMask", dTs)
                    } else if let m = ls.doorsOpenMask {
                        merged.doorsOpenMask = m
                        merged.stamp("doorsOpenMask", lsFieldTs("doorsOpenMask"))
                    } else if prevMask == 0 || (prevDoors != nil && prevDoors != d) {
                        merged.doorsOpenMask = nil
                        merged.stamp("doorsOpenMask", nil)
                    }
                }
            }
            if let w = ls.windowsOpen {
                let wTs = lsFieldTs("windowsOpen")
                if merged.windowsOpen == nil || (wTs > 0 && wTs >= (merged.observedAt("windowsOpen") ?? 0)) {
                    let prevWindows = merged.windowsOpen
                    let prevMask = merged.windowsOpenMask
                    merged.windowsOpen = w
                    merged.stamp("windowsOpen", wTs)
                    if w == 0 {
                        merged.windowsOpenMask = 0
                        merged.stamp("windowsOpenMask", wTs)
                    } else if let m = ls.windowsOpenMask {
                        merged.windowsOpenMask = m
                        merged.stamp("windowsOpenMask", lsFieldTs("windowsOpenMask"))
                    } else if prevMask == 0 || (prevWindows != nil && prevWindows != w) {
                        merged.windowsOpenMask = nil
                        merged.stamp("windowsOpenMask", nil)
                    }
                }
            }
            apply("bonnetOpen", \.bonnetOpen, ls.bonnetOpen)
            apply("bootOpen", \.bootOpen, ls.bootOpen)
            apply("sunroofOpen", \.sunroofOpen, ls.sunroofOpen)
            apply("handbrake", \.handbrake, ls.handbrake)
            apply("engineOn", \.engineOn, ls.engineOn)
            if ls.engineOn == nil, let r = ls.ready, r == 0 || r == 1 {
                apply("engineOn", \.engineOn, r, tsKey: "ready")
            }
            apply("powerMode", \.powerMode, ls.powerMode)
            apply("speedKmh", \.speedKmh, ls.speedKmh)
            apply("climateOn", \.climateOn, ls.climateOn)
            apply("seatHeatLeft", \.seatHeatLeft, ls.seatHeatLeft)
            apply("seatHeatRight", \.seatHeatRight, ls.seatHeatRight)
            apply("steeringHeat", \.steeringHeat, ls.steeringHeat)
            apply("batteryHeat", \.batteryHeat, ls.batteryHeat)
            apply("chargingPowerKw", \.chargingPowerKw, ls.chargingPowerKw)
            apply("chargingVoltageV", \.chargingVoltageV, ls.chargingVoltageV)
            apply("chargingCurrentA", \.chargingCurrentA, ls.chargingCurrentA)
            apply("chargeRemainingMin", \.chargeRemainingMin, ls.chargeRemainingMin)
            apply("chargeCode", \.chargeCode, ls.chargeCode)
            apply("gunConnected", \.gunConnected, ls.gunConnected)
            apply("chargePortLocked", \.chargePortLocked, ls.chargePortLocked)
            apply("acCurrentCode", \.acCurrentCode, ls.acCurrentCode)
            apply("chargeCurrentLimitLabel", \.chargeCurrentLimitLabel, ls.chargeCurrentLimitLabel)
            let lsAcIsMax = ls.acCurrentCode == 4
            let lsLabelIsMax = ls.chargeCurrentLimitLabel?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "MAX"
            if lsAcIsMax || lsLabelIsMax {
                let maxTsKey = lsAcIsMax ? "acCurrentCode" : "chargeCurrentLimitLabel"
                if ls.chargeCurrentLimitA == nil || ls.chargeCurrentLimitA == 0 || lsFieldTs(maxTsKey) >= lsFieldTs("chargeCurrentLimitA") {
                    apply("chargeCurrentLimitA", \.chargeCurrentLimitA, 0, tsKey: maxTsKey)
                } else if let limit = ls.chargeCurrentLimitA {
                    apply("chargeCurrentLimitA", \.chargeCurrentLimitA, limit)
                }
            } else if let limit = ls.chargeCurrentLimitA {
                apply("chargeCurrentLimitA", \.chargeCurrentLimitA, limit)
            }
            if let chg = ls.charging, chg == 0 || chg == 1 {
                let chgTs = lsFieldTs("charging")
                if merged.charging == nil || (chgTs > 0 && chgTs >= (merged.observedAt("charging") ?? 0)) {
                    merged.charging = chg
                    merged.stamp("charging", chgTs)
                    if chg == 1 {
                        if ls.chargeCode == nil {
                            merged.chargeCode = (ls.isDc == 1) ? 10 : 1
                        }
                    } else if chgTs > 0 {
                        if merged.chargeCode == 1 || merged.chargeCode == 10 {
                            merged.chargeCode = 0
                        }
                        if chgTs >= (merged.observedAt("chargingPowerKw") ?? 0) {
                            merged.chargingPowerKw = nil
                            merged.stamp("chargingPowerKw", chgTs)
                        }
                        if chgTs >= (merged.observedAt("chargingVoltageV") ?? 0) {
                            merged.chargingVoltageV = nil
                            merged.stamp("chargingVoltageV", chgTs)
                        }
                        if chgTs >= (merged.observedAt("chargingCurrentA") ?? 0) {
                            merged.chargingCurrentA = nil
                            merged.stamp("chargingCurrentA", chgTs)
                        }
                    }
                }
            }
            apply("targetSoc", \.targetSoc, ls.targetSoc)
            apply("batteryCapacityKwh", \.batteryCapacityKwh, ls.batteryCapacityKwh)
            apply("lat", \.lat, ls.lat)
            apply("lon", \.lon, ls.lon)
            apply("heading", \.heading, ls.heading)
        }

        // Apply latest1hz (MG4Control live feed; newer overrides, older backfills MG4Control fields)
        if let hz {
            let hzTs = normalizeEpochMs(hz.ts)
            let newer = hzTs >= merged.ts
            if newer, hzTs > 0 {
                merged.ts = hzTs
                merged.source = "mg4control"
            }
            func hzFieldTs(_ field: String) -> Double {
                if let raw = hz.sensorTs?[field] {
                    let norm = normalizeEpochMs(raw)
                    if norm > 0 { return norm }
                }
                return hzTs
            }
            func apply<T>(_ field: String, _ key: WritableKeyPath<MgtSample, T?>, _ val: T?, tsKey: String? = nil) {
                guard let val else { return }
                let measurement = hzFieldTs(tsKey ?? field)
                if merged[keyPath: key] == nil || (measurement > 0 && measurement >= (merged.observedAt(field) ?? 0)) {
                    merged[keyPath: key] = val
                    merged.stamp(field, measurement)
                }
            }
            apply("soc", \.soc, hz.soc)
            apply("rangeKm", \.rangeKm, hz.rangeKm)
            if let odo = hz.odometerKm, odo > 0 {
                let odoTs = hzFieldTs("odometerKm")
                if (merged.odometerKm ?? 0) <= 0 || (odoTs > 0 && odoTs >= (merged.observedAt("odometerKm") ?? 0)) {
                    merged.odometerKm = odo
                    merged.stamp("odometerKm", odoTs)
                }
            }
            apply("speedKmh", \.speedKmh, hz.speedKmh)
            if MgtSaicClient.isValidCoordinate(lat: hz.lat, lon: hz.lon) {
                apply("lat", \.lat, hz.lat)
                apply("lon", \.lon, hz.lon)
            }
            apply("heading", \.heading, hz.heading)
            apply("extTempC", \.extTempC, hz.outsideTempC)
            apply("intTempC", \.intTempC, hz.insideTempC)
            apply("auxV", \.auxV, hz.auxV)
            apply("tyreFlBar", \.tyreFlBar, hz.tyreFlBar)
            apply("tyreFrBar", \.tyreFrBar, hz.tyreFrBar)
            apply("tyreRlBar", \.tyreRlBar, hz.tyreRlBar)
            apply("tyreRrBar", \.tyreRrBar, hz.tyreRrBar)
            apply("tyreFlTempC", \.tyreFlTempC, hz.tyreFlTempC)
            apply("tyreFrTempC", \.tyreFrTempC, hz.tyreFrTempC)
            apply("tyreRlTempC", \.tyreRlTempC, hz.tyreRlTempC)
            apply("tyreRrTempC", \.tyreRrTempC, hz.tyreRrTempC)
            apply("battTempC", \.battTempC, hz.battTempC)
            apply("sohPct", \.sohPct, hz.sohPct)
            apply("driveMode", \.driveMode, hz.driveMode)
            apply("regenLevel", \.regenLevel, hz.regenLevel)
            apply("gear", \.gear, hz.gear)
            apply("inPark", \.inPark, hz.inPark)
            apply("onePedal", \.onePedal, hz.onePedal)
            if let r = hz.ready, r == 0 || r == 1 {
                apply("engineOn", \.engineOn, r, tsKey: "ready")
            }
            apply("climateOn", \.climateOn, hz.climateOn)
            apply("hvacSetpointC", \.hvacSetpointC, hz.hvacSetpointC)
            apply("hvacFanLevel", \.hvacFanLevel, hz.hvacFanLevel)
            apply("hvacAcOn", \.hvacAcOn, hz.hvacAcOn)
            apply("hvacAutoOn", \.hvacAutoOn, hz.hvacAutoOn)
            apply("hvacEcoOn", \.hvacEcoOn, hz.hvacEcoOn)
            apply("hvacLoopMode", \.hvacLoopMode, hz.hvacLoopMode)
            apply("hvacDefrostFront", \.hvacDefrostFront, hz.hvacDefrostFront)
            apply("hvacDefrostRear", \.hvacDefrostRear, hz.hvacDefrostRear)
            apply("hvacAirFlow", \.hvacAirFlow, hz.hvacAirFlow)
            apply("seatHeatLeft", \.seatHeatLeft, hz.seatHeatLeft)
            apply("seatHeatRight", \.seatHeatRight, hz.seatHeatRight)
            apply("steeringHeat", \.steeringHeat, hz.steeringHeat)
            apply("batteryHeat", \.batteryHeat, hz.batteryHeat)
            apply("gunConnected", \.gunConnected, hz.gunConnected)
            apply("targetSoc", \.targetSoc, hz.targetSoc)
            apply("acCurrentCode", \.acCurrentCode, hz.acCurrentCode)
            apply("chargeCurrentLimitLabel", \.chargeCurrentLimitLabel, hz.chargeCurrentLimitLabel)
            let hzAcIsMax = hz.acCurrentCode == 4
            let hzLabelIsMax = hz.chargeCurrentLimitLabel?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "MAX"
            if hzAcIsMax || hzLabelIsMax {
                let maxTsKey = hzAcIsMax ? "acCurrentCode" : "chargeCurrentLimitLabel"
                if hz.chargeCurrentLimitA == nil || hz.chargeCurrentLimitA == 0 || hzFieldTs(maxTsKey) >= hzFieldTs("chargeCurrentLimitA") {
                    apply("chargeCurrentLimitA", \.chargeCurrentLimitA, 0, tsKey: maxTsKey)
                } else if let limit = hz.chargeCurrentLimitA {
                    apply("chargeCurrentLimitA", \.chargeCurrentLimitA, limit)
                }
            } else if let limit = hz.chargeCurrentLimitA {
                apply("chargeCurrentLimitA", \.chargeCurrentLimitA, limit)
            }
            apply("chargePortLocked", \.chargePortLocked, hz.chargePortLocked)
            apply("locked", \.locked, hz.locked)
            if let d = hz.doorsOpen {
                let dTs = hzFieldTs("doorsOpen")
                if merged.doorsOpen == nil || (dTs > 0 && dTs >= (merged.observedAt("doorsOpen") ?? 0)) {
                    let prevDoors = merged.doorsOpen
                    let prevMask = merged.doorsOpenMask
                    merged.doorsOpen = d
                    merged.stamp("doorsOpen", dTs)
                    if d == 0 {
                        merged.doorsOpenMask = 0
                        merged.stamp("doorsOpenMask", dTs)
                    } else if let m = hz.doorsOpenMask {
                        merged.doorsOpenMask = m
                        merged.stamp("doorsOpenMask", hzFieldTs("doorsOpenMask"))
                    } else if prevMask == 0 || (prevDoors != nil && prevDoors != d) {
                        merged.doorsOpenMask = nil
                        merged.stamp("doorsOpenMask", nil)
                    }
                }
            }
            if let w = hz.windowsOpen {
                let wTs = hzFieldTs("windowsOpen")
                if merged.windowsOpen == nil || (wTs > 0 && wTs >= (merged.observedAt("windowsOpen") ?? 0)) {
                    let prevWindows = merged.windowsOpen
                    let prevMask = merged.windowsOpenMask
                    merged.windowsOpen = w
                    merged.stamp("windowsOpen", wTs)
                    if w == 0 {
                        merged.windowsOpenMask = 0
                        merged.stamp("windowsOpenMask", wTs)
                    } else if let m = hz.windowsOpenMask {
                        merged.windowsOpenMask = m
                        merged.stamp("windowsOpenMask", hzFieldTs("windowsOpenMask"))
                    } else if prevMask == 0 || (prevWindows != nil && prevWindows != w) {
                        merged.windowsOpenMask = nil
                        merged.stamp("windowsOpenMask", nil)
                    }
                }
            }
            apply("bonnetOpen", \.bonnetOpen, hz.bonnetOpen)
            apply("bootOpen", \.bootOpen, hz.bootOpen)
            apply("sunroofOpen", \.sunroofOpen, hz.sunroofOpen)
            apply("handbrake", \.handbrake, hz.handbrake)
            if let chg = hz.charging, chg == 0 || chg == 1 {
                let chgTs = hzFieldTs("charging")
                if merged.charging == nil || (chgTs > 0 && chgTs >= (merged.observedAt("charging") ?? 0)) {
                    merged.charging = chg
                    merged.stamp("charging", chgTs)
                    if chg == 1 {
                        merged.chargeCode = hz.chargeCode ?? ((hz.isDc == 1) ? 10 : 1)
                        if let p = hz.chargingPowerKw ?? hz.powerKw.map({ abs($0) }) {
                            merged.chargingPowerKw = p
                            merged.stamp("chargingPowerKw", hzFieldTs("chargingPowerKw"))
                        }
                        if let v = hz.chargingVoltageV ?? hz.voltageV { merged.chargingVoltageV = v; merged.stamp("chargingVoltageV", hzFieldTs("chargingVoltageV")) }
                        if let a = hz.chargingCurrentA ?? hz.currentA { merged.chargingCurrentA = a; merged.stamp("chargingCurrentA", hzFieldTs("chargingCurrentA")) }
                    } else {
                        if merged.chargeCode == 1 || merged.chargeCode == 10 {
                            merged.chargeCode = 0
                        }
                        if chgTs > 0 {
                            if chgTs >= (merged.observedAt("chargingPowerKw") ?? 0) {
                                merged.chargingPowerKw = nil
                                merged.stamp("chargingPowerKw", chgTs)
                            }
                            if chgTs >= (merged.observedAt("chargingVoltageV") ?? 0) {
                                merged.chargingVoltageV = nil
                                merged.stamp("chargingVoltageV", chgTs)
                            }
                            if chgTs >= (merged.observedAt("chargingCurrentA") ?? 0) {
                                merged.chargingCurrentA = nil
                                merged.stamp("chargingCurrentA", chgTs)
                            }
                        }
                    }
                }
            }
        }

        // Layer 5: Apply in-memory 1 Hz WebSocket liveFrame (per-field sensorTs guarded)
        if let lf {
            let lfTs = normalizeEpochMs(lf.ts)
            if lfTs >= merged.ts && lfTs > 0 {
                merged.ts = lfTs
                merged.source = "mg4control"
            }
            func applyLf<T>(_ field: String, _ key: WritableKeyPath<MgtSample, T?>, _ val: T?, tsKey: String? = nil) {
                guard let val else { return }
                let measurement = lf.fieldTimestamp(tsKey ?? field)
                if merged[keyPath: key] == nil || (measurement > 0 && measurement >= (merged.observedAt(field) ?? 0)) {
                    merged[keyPath: key] = val
                    merged.stamp(field, measurement)
                }
            }
            applyLf("soc", \.soc, lf.soc)
            applyLf("rangeKm", \.rangeKm, lf.rangeKm)
            if let odo = lf.odometerKm, odo > 0 {
                let odoTs = lf.fieldTimestamp("odometerKm")
                if (merged.odometerKm ?? 0) <= 0 || (odoTs > 0 && odoTs >= (merged.observedAt("odometerKm") ?? 0)) {
                    merged.odometerKm = odo
                    merged.stamp("odometerKm", odoTs)
                }
            }
            applyLf("speedKmh", \.speedKmh, lf.speedKmh)
            if MgtSaicClient.isValidCoordinate(lat: lf.lat, lon: lf.lon) {
                applyLf("lat", \.lat, lf.lat)
                applyLf("lon", \.lon, lf.lon)
            }
            applyLf("heading", \.heading, lf.heading)
            applyLf("extTempC", \.extTempC, lf.extTempC)
            applyLf("intTempC", \.intTempC, lf.intTempC)
            applyLf("auxV", \.auxV, lf.auxV)
            applyLf("tyreFlBar", \.tyreFlBar, lf.tyreFlBar)
            applyLf("tyreFrBar", \.tyreFrBar, lf.tyreFrBar)
            applyLf("tyreRlBar", \.tyreRlBar, lf.tyreRlBar)
            applyLf("tyreRrBar", \.tyreRrBar, lf.tyreRrBar)
            applyLf("tyreFlTempC", \.tyreFlTempC, lf.tyreFlTempC)
            applyLf("tyreFrTempC", \.tyreFrTempC, lf.tyreFrTempC)
            applyLf("tyreRlTempC", \.tyreRlTempC, lf.tyreRlTempC)
            applyLf("tyreRrTempC", \.tyreRrTempC, lf.tyreRrTempC)
            applyLf("battTempC", \.battTempC, lf.battTempC)
            applyLf("sohPct", \.sohPct, lf.sohPct)
            applyLf("driveMode", \.driveMode, lf.driveMode)
            applyLf("regenLevel", \.regenLevel, lf.regenLevel)
            applyLf("gear", \.gear, lf.gear)
            applyLf("inPark", \.inPark, lf.inPark)
            applyLf("onePedal", \.onePedal, lf.onePedal)
            if let r = lf.ready, r == 0 || r == 1 {
                applyLf("engineOn", \.engineOn, r, tsKey: "ready")
            }
            applyLf("climateOn", \.climateOn, lf.climateOn)
            applyLf("hvacSetpointC", \.hvacSetpointC, lf.hvacSetpointC)
            applyLf("hvacFanLevel", \.hvacFanLevel, lf.hvacFanLevel)
            applyLf("hvacAcOn", \.hvacAcOn, lf.hvacAcOn)
            applyLf("hvacAutoOn", \.hvacAutoOn, lf.hvacAutoOn)
            applyLf("hvacEcoOn", \.hvacEcoOn, lf.hvacEcoOn)
            applyLf("hvacLoopMode", \.hvacLoopMode, lf.hvacLoopMode)
            applyLf("hvacDefrostFront", \.hvacDefrostFront, lf.hvacDefrostFront)
            applyLf("hvacDefrostRear", \.hvacDefrostRear, lf.hvacDefrostRear)
            applyLf("hvacAirFlow", \.hvacAirFlow, lf.hvacAirFlow)
            applyLf("seatHeatLeft", \.seatHeatLeft, lf.seatHeatLeft)
            applyLf("seatHeatRight", \.seatHeatRight, lf.seatHeatRight)
            applyLf("steeringHeat", \.steeringHeat, lf.steeringHeat)
            applyLf("batteryHeat", \.batteryHeat, lf.batteryHeat)
            applyLf("gunConnected", \.gunConnected, lf.gunConnected)
            applyLf("targetSoc", \.targetSoc, lf.targetSoc)
            applyLf("acCurrentCode", \.acCurrentCode, lf.acCurrentCode)
            applyLf("chargeCurrentLimitLabel", \.chargeCurrentLimitLabel, lf.chargeCurrentLimitLabel)
            let lfAcIsMax = lf.acCurrentCode == 4
            let lfLabelIsMax = lf.chargeCurrentLimitLabel?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "MAX"
            if lfAcIsMax || lfLabelIsMax {
                let maxTsKey = lfAcIsMax ? "acCurrentCode" : "chargeCurrentLimitLabel"
                if lf.chargeCurrentLimitA == nil || lf.chargeCurrentLimitA == 0 || lf.fieldTimestamp(maxTsKey) >= lf.fieldTimestamp("chargeCurrentLimitA") {
                    applyLf("chargeCurrentLimitA", \.chargeCurrentLimitA, 0, tsKey: maxTsKey)
                } else if let limit = lf.chargeCurrentLimitA {
                    applyLf("chargeCurrentLimitA", \.chargeCurrentLimitA, limit)
                }
            } else if let limit = lf.chargeCurrentLimitA {
                applyLf("chargeCurrentLimitA", \.chargeCurrentLimitA, limit)
            }
            applyLf("chargePortLocked", \.chargePortLocked, lf.chargePortLocked)
            applyLf("locked", \.locked, lf.locked)
            if let d = lf.doorsOpen {
                let dTs = lf.fieldTimestamp("doorsOpen")
                if merged.doorsOpen == nil || (dTs > 0 && dTs >= (merged.observedAt("doorsOpen") ?? 0)) {
                    let prevDoors = merged.doorsOpen
                    let prevMask = merged.doorsOpenMask
                    merged.doorsOpen = d
                    merged.stamp("doorsOpen", dTs)
                    if d == 0 {
                        merged.doorsOpenMask = 0
                        merged.stamp("doorsOpenMask", dTs)
                    } else if let m = lf.doorsOpenMask {
                        merged.doorsOpenMask = m
                        merged.stamp("doorsOpenMask", lf.fieldTimestamp("doorsOpenMask"))
                    } else if prevMask == 0 || (prevDoors != nil && prevDoors != d) {
                        merged.doorsOpenMask = nil
                        merged.stamp("doorsOpenMask", nil)
                    }
                }
            }
            if let w = lf.windowsOpen {
                let wTs = lf.fieldTimestamp("windowsOpen")
                if merged.windowsOpen == nil || (wTs > 0 && wTs >= (merged.observedAt("windowsOpen") ?? 0)) {
                    let prevWindows = merged.windowsOpen
                    let prevMask = merged.windowsOpenMask
                    merged.windowsOpen = w
                    merged.stamp("windowsOpen", wTs)
                    if w == 0 {
                        merged.windowsOpenMask = 0
                        merged.stamp("windowsOpenMask", wTs)
                    } else if let m = lf.windowsOpenMask {
                        merged.windowsOpenMask = m
                        merged.stamp("windowsOpenMask", lf.fieldTimestamp("windowsOpenMask"))
                    } else if prevMask == 0 || (prevWindows != nil && prevWindows != w) {
                        merged.windowsOpenMask = nil
                        merged.stamp("windowsOpenMask", nil)
                    }
                }
            }
            applyLf("bonnetOpen", \.bonnetOpen, lf.bonnetOpen)
            applyLf("bootOpen", \.bootOpen, lf.bootOpen)
            applyLf("sunroofOpen", \.sunroofOpen, lf.sunroofOpen)
            applyLf("handbrake", \.handbrake, lf.handbrake)
            if let chg = lf.charging, chg == 0 || chg == 1 {
                let chgTs = lf.fieldTimestamp("charging")
                if merged.charging == nil || (chgTs > 0 && chgTs >= (merged.observedAt("charging") ?? 0)) {
                    merged.charging = chg
                    merged.stamp("charging", chgTs)
                    if chg == 1 {
                        merged.chargeCode = lf.chargeCode ?? ((lf.isDc == 1) ? 10 : 1)
                        if let p = lf.chargingPowerKw ?? lf.powerKw.map({ abs($0) }) {
                            merged.chargingPowerKw = p
                            merged.stamp("chargingPowerKw", lf.fieldTimestamp(lf.chargingPowerKw != nil ? "chargingPowerKw" : "powerKw"))
                        }
                        if let v = lf.chargingVoltageV ?? lf.voltageV {
                            merged.chargingVoltageV = v
                            merged.stamp("chargingVoltageV", lf.fieldTimestamp(lf.chargingVoltageV != nil ? "chargingVoltageV" : "voltageV"))
                        }
                        if let a = lf.chargingCurrentA ?? lf.currentA {
                            merged.chargingCurrentA = a
                            merged.stamp("chargingCurrentA", lf.fieldTimestamp(lf.chargingCurrentA != nil ? "chargingCurrentA" : "currentA"))
                        }
                    } else {
                        if merged.chargeCode == 1 || merged.chargeCode == 10 {
                            merged.chargeCode = 0
                        }
                        if chgTs > 0 {
                            if chgTs >= (merged.observedAt("chargingPowerKw") ?? 0) {
                                merged.chargingPowerKw = nil
                                merged.stamp("chargingPowerKw", chgTs)
                            }
                            if chgTs >= (merged.observedAt("chargingVoltageV") ?? 0) {
                                merged.chargingVoltageV = nil
                                merged.stamp("chargingVoltageV", chgTs)
                            }
                            if chgTs >= (merged.observedAt("chargingCurrentA") ?? 0) {
                                merged.chargingCurrentA = nil
                                merged.stamp("chargingCurrentA", chgTs)
                            }
                        }
                    }
                }
            }
        }

        // Backfill tyre pressures/temps and SoH from health report
        if let tyres = serverHealth?.tyres {
            if merged.tyreFlBar == nil { merged.tyreFlBar = tyres.fl.bar; merged.stamp("tyreFlBar", nil) }
            if merged.tyreFrBar == nil { merged.tyreFrBar = tyres.fr.bar; merged.stamp("tyreFrBar", nil) }
            if merged.tyreRlBar == nil { merged.tyreRlBar = tyres.rl.bar; merged.stamp("tyreRlBar", nil) }
            if merged.tyreRrBar == nil { merged.tyreRrBar = tyres.rr.bar; merged.stamp("tyreRrBar", nil) }
            if merged.tyreFlTempC == nil { merged.tyreFlTempC = tyres.fl.tempC; merged.stamp("tyreFlTempC", nil) }
            if merged.tyreFrTempC == nil { merged.tyreFrTempC = tyres.fr.tempC; merged.stamp("tyreFrTempC", nil) }
            if merged.tyreRlTempC == nil { merged.tyreRlTempC = tyres.rl.tempC; merged.stamp("tyreRlTempC", nil) }
            if merged.tyreRrTempC == nil { merged.tyreRrTempC = tyres.rr.tempC; merged.stamp("tyreRrTempC", nil) }
        }
        if merged.sohPct == nil { merged.sohPct = serverHealth?.latestSohPct; merged.stamp("sohPct", nil) }

        if merged.charging == 0 {
            merged.chargingPowerKw = 0
            merged.chargingVoltageV = nil
            merged.chargingCurrentA = nil
            merged.chargeRemainingMin = nil
        }
        return merged
    }

    var effectiveSample: MgtSample? {
        currentSample
    }

    // A later envelope (e.g. odometer only) must not rejuvenate GPS.
    private func gpsTime(_ stamps: [String: Double]?, _ envelope: Double?,
                         _ status: Double? = nil, _ source: String? = nil) -> Double {
        let fields = ["lat", "lon"].compactMap { stamps?[$0] }.map { normalizeEpochMs($0) }
        if let oldest = fields.min() { return oldest }
        if source == "cached" || source == "live" {
            if normalizeEpochMs(status) > 0 || source == "cached" { return normalizeEpochMs(status) }
        }
        return normalizeEpochMs(envelope)
    }

    var currentLocation: MgtVehicleLocation? {
        guard let vin = currentVehicle?.vin else { return nil }
        let targetNorm = normalizedVinKey(vin)
        var candidates: [(prio: Int, loc: MgtVehicleLocation)] = []

        if isServerMode {
            if let lf = liveFrameByVin[targetNorm],
               let lat = lf.lat, let lon = lf.lon,
               MgtSaicClient.isValidCoordinate(lat: lat, lon: lon) {
                let locTs = gpsTime(lf.sensorTs, lf.ts)
                candidates.append((
                    prio: 4,
                    loc: MgtVehicleLocation(
                        lat: lat,
                        lon: lon,
                        ts: locTs,
                        heading: lf.heading,
                        speedKmh: lf.speedKmh,
                        source: "mg4control"
                    )
                ))
            }
            if let l1 = serverOverview?.latest1hz,
               let lat = l1.lat, let lon = l1.lon,
               MgtSaicClient.isValidCoordinate(lat: lat, lon: lon) {
                let v1 = normalizedVinKey(l1.vin ?? "")
                if v1.isEmpty || v1 == targetNorm {
                    candidates.append((
                        prio: 3,
                        loc: MgtVehicleLocation(
                            lat: lat,
                            lon: lon,
                            ts: gpsTime(l1.sensorTs, l1.ts),
                            heading: l1.heading,
                            speedKmh: l1.speedKmh,
                            source: "mg4control"
                        )
                    ))
                }
            }
            if let ls = serverOverview?.latestSample,
               let lat = ls.lat, let lon = ls.lon,
               MgtSaicClient.isValidCoordinate(lat: lat, lon: lon) {
                let vs = normalizedVinKey(ls.vin ?? "")
                if vs.isEmpty || vs == targetNorm {
                    candidates.append((
                        prio: 2,
                        loc: MgtVehicleLocation(
                            lat: lat,
                            lon: lon,
                            ts: gpsTime(ls.sensorTs, ls.ts, ls.statusTs, ls.source),
                            heading: ls.heading,
                            speedKmh: ls.speedKmh,
                            source: ls.source ?? "server"
                        )
                    ))
                }
            }
        }
        if let stored = locationsByVin[vin], MgtSaicClient.isValidCoordinate(lat: stored.lat, lon: stored.lon) {
            candidates.append((prio: 1, loc: stored))
        }
        if let sample = currentSamples.reversed().first(where: { MgtSaicClient.isValidCoordinate(lat: $0.lat, lon: $0.lon) }),
           let lat = sample.lat, let lon = sample.lon {
            candidates.append((
                prio: 0,
                loc: MgtVehicleLocation(
                    lat: lat,
                    lon: lon,
                    ts: gpsTime(sample.sensorTs, sample.ts, sample.statusTs, sample.source),
                    heading: sample.heading,
                    speedKmh: sample.speedKmh,
                    source: sample.source
                )
            ))
        }
        return candidates.filter { $0.loc.ts > 0 }.max { a, b in
            if a.loc.ts == b.loc.ts { return a.prio < b.prio }
            return a.loc.ts < b.loc.ts
        }?.loc
    }

    var currentHeading: Double? {
        func normalize(_ raw: Double?) -> Double? {
            guard let raw, raw.isFinite, raw >= 0, raw <= 360 else { return nil }
            return ((raw.truncatingRemainder(dividingBy: 360.0)) + 360.0).truncatingRemainder(dividingBy: 360.0)
        }

        let targetVin = normalizedVinKey(currentVehicle?.vin ?? "")
        var candidates: [(ts: Double, heading: Double)] = []

        if isServerMode, !targetVin.isEmpty, let lf = liveFrameByVin[targetVin], let h = normalize(lf.heading) {
            candidates.append((lf.fieldTimestamp("heading"), h))
        }
        if let loc = currentLocation, let h = normalize(loc.heading) {
            candidates.append((normalizeEpochMs(loc.ts), h))
        }
        if isServerMode, let latest1 = serverOverview?.latest1hz {
            let v1 = normalizedVinKey(latest1.vin ?? "")
            if (targetVin.isEmpty || v1.isEmpty || v1 == targetVin), let h = normalize(latest1.heading) {
                candidates.append((normalizeEpochMs(latest1.ts), h))
            }
        }
        if isServerMode, let latestS = serverOverview?.latestSample {
            let vs = normalizedVinKey(latestS.vin ?? "")
            if (targetVin.isEmpty || vs.isEmpty || vs == targetVin), let h = normalize(latestS.heading) {
                candidates.append((normalizeEpochMs(latestS.ts), h))
            }
        }
        if let sample = currentSample, let h = normalize(sample.heading) {
            candidates.append((normalizeEpochMs(sample.ts), h))
        }

        if let newest = candidates.max(by: { $0.ts < $1.ts }) {
            return newest.heading
        }
        return MgtAnalytics.fallbackBearing(from: currentSamples)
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
        if quickActionObserver == nil {
            quickActionObserver = NotificationCenter.default.addObserver(
                forName: Notification.Name("mgt.runQuickAction"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    await self?.runQuickAction()
                }
            }
        }
        pruneOldSamples(silent: true)
        drainNativeUpdates()
        await refreshSystemStatus()
        syncSharedBridgeAndWidget()
        startForegroundLoop()
        startLiveStreamIfEligible()
        isBooting = false
        if isSignedIn {
            await refreshNow(force: false)
        }
    }

    private func loadFromDatabase() {
        if let raw = db.getKv("local.usage"), let data = raw.data(using: .utf8),
           let decoded = try? decoder.decode(MgtApiUsageStats.self, from: data) {
            let nowMs = Date().timeIntervalSince1970 * 1000.0
            if (nowMs - decoded.windowStartMs) <= 30.0 * 86_400_000.0 {
                apiUsage = decoded
            } else {
                apiUsage = MgtApiUsageStats(requests: 0, bytes: 0, errors: 0, windowStartMs: nowMs)
            }
        }
        if let raw = db.getKv("local.profile"), let data = raw.data(using: .utf8),
           let decoded = try? decoder.decode(MgtProfile.self, from: data) {
            profile = decoded
        }
        if let raw = db.getKv("local.vehicles"), let data = raw.data(using: .utf8),
           let decoded = try? decoder.decode([MgtVehicle].self, from: data) {
            vehicles = decoded.filter { !$0.isDemo }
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
        let needsBattTempSanitize = db.getKv("migration.sanitize_mislabelled_batt_temp_v1") != "1"
        var sanitizedRows: [(vin: String, ts: Int64, json: String)] = []
        var grouped: [String: [MgtSample]] = [:]
        for json in db.loadSamplesJson() {
            if let data = json.data(using: .utf8),
               var sample = try? decoder.decode(MgtSample.self, from: data) {
                if sample.source == "demo" || sample.vin.uppercased().hasPrefix("DEMO") { continue }
                if needsBattTempSanitize && sample.source == "mg4control" {
                    let hadTs = sample.sensorTs?["battTempC"] != nil
                    if sample.battTempC != nil || hadTs {
                        sample.battTempC = nil
                        sample.sensorTs?.removeValue(forKey: "battTempC")
                        if let encoded = try? encoder.encode(sample),
                           let str = String(data: encoded, encoding: .utf8) {
                            sanitizedRows.append((vin: sample.vin, ts: Int64(sample.ts), json: str))
                        }
                    }
                }
                grouped[sample.vin, default: []].append(sample)
            }
        }
        if needsBattTempSanitize {
            if !sanitizedRows.isEmpty {
                db.upsertSamples(sanitizedRows)
            }
            db.setKv("migration.sanitize_mislabelled_batt_temp_v1", value: "1")
        }
        for key in grouped.keys {
            grouped[key]?.sort { $0.ts < $1.ts }
        }
        samplesByVin = grouped

        // Require sign-in instead of silently switching from a demo to a real car.
        if settings.demo || profile.userId == "local-demo" {
            settings.demo = false
            profile = MgtProfile()
            selectedVin = ""
            vehicles = []
            persistSettings()
            persistProfile()
            shared.clearSession()
            _ = shared.drainUpdates()
        }
        if !visibleVehicles.contains(where: { $0.vin == selectedVin }), let first = visibleVehicles.first {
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
            let loc = MgtVehicleLocation(
                lat: lat,
                lon: lon,
                ts: gpsTime(sample.sensorTs, sample.ts, sample.statusTs, sample.source),
                heading: sample.heading ?? locationsByVin[sample.vin]?.heading,
                speedKmh: sample.speedKmh,
                source: sample.source
            )
            saveLocation(vin: sample.vin, loc: loc)
        }

        var stored = sample
        if !settings.saveLocations {
            stored.lat = nil
            stored.lon = nil
        }

        var list = samplesByVin[sample.vin] ?? []
        var superseded: [Int64] = []
        if stored.source == "mg4control" {
            let minute = Int64(stored.ts) / 60_000
            list.removeAll { old in
                guard old.source == "mg4control", Int64(old.ts) / 60_000 == minute, old.ts < stored.ts else { return false }
                superseded.append(Int64(old.ts))
                return true
            }
        }
        if let idx = list.firstIndex(where: { Int64($0.ts) == Int64(stored.ts) }) {
            list[idx] = stored
        } else {
            list.append(stored)
            list.sort { $0.ts < $1.ts }
        }
        samplesByVin[sample.vin] = list

        if let data = try? encoder.encode(stored), let s = String(data: data, encoding: .utf8) {
            db.upsertSamples([(vin: stored.vin, ts: Int64(stored.ts), json: s)], replacing: superseded)
        }
    }

    private func saveLocation(vin: String, loc: MgtVehicleLocation) {
        guard loc.ts > 0, loc.ts >= (locationsByVin[vin]?.ts ?? 0) else { return }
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
        mg4controlConnected = nil
        meta["selectedVin"] = vin
        persistMeta()
        if let savedTemp = meta["climateTemp.local.\(vin)"] as? NSNumber {
            targetClimateTemp = min(33, max(17, savedTemp.intValue))
        }
        syncSharedBridgeAndWidget()
        if isServerMode {
            startLiveStreamIfEligible()
            Task { await refreshServerData() }
        }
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

        stopLiveStream()
        clearServerState()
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

        var mapped: [MgtVehicle] = []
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
                    active: 1,
                    capabilities: info.capabilities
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
        let previousUrl = serverUrl
        serverUrl = normalized
        meta["serverUrl"] = normalized
        persistMeta()
        syncSharedBridgeAndWidget()
        if isServerMode && previousUrl != normalized {
            stopLiveStream()
            startLiveStreamIfEligible()
        }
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
        let switchingFromLocal = profile.mode != "server"
        stopLiveStream()
        MgtKeychain.set("account_token", value: token)
        self.serverUrl = resolvedUrl
        meta["serverUrl"] = resolvedUrl
        if previousUrl != resolvedUrl || switchingFromLocal {
            clearServerState()
            db.clearSamples()
            samplesByVin = [:]
            locationsByVin = [:]
            hasSyncedPlacesFromServer = false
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
        startLiveStreamIfEligible()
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
        stopLiveStream()
        MgtKeychain.set("account_token", value: token)
        self.serverUrl = resolvedUrl
        meta["serverUrl"] = resolvedUrl
        clearServerState()
        db.clearSamples()
        samplesByVin = [:]
        locationsByVin = [:]
        hasSyncedPlacesFromServer = false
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
        startLiveStreamIfEligible()
        await refreshNow(force: true)
        await refreshServerData()
        return false
    }

    func logout() {
        CarHaptics.warning()
        verifyTasksByFamily.values.forEach { $0.cancel() }
        verifyTasksByFamily.removeAll()
        pollTask?.cancel()
        pollTask = nil
        stopLiveStream()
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
        liveFrameByVin = [:]
        liveFrameReceivedAtMsByVin = [:]
        pendingLivePersistLocationByVin = [:]
        mg4controlConnected = nil
        liveWsConnected = false
        lastWidgetLiveSyncAt = 0
        lastPersistedLiveLocationAt = 0
    }

    // MARK: - Live WebSocket Telemetry Stream

    private func normalizeEpochMs(_ raw: Double?) -> Double {
        guard let raw, raw.isFinite, raw > 0 else { return 0 }
        return raw < 1e12 ? raw * 1000.0 : raw
    }

    private func configureLiveStreamIfNeeded() {
        guard !isLiveStreamConfigured else { return }
        isLiveStreamConfigured = true
        liveStream.onLiveFrame = { [weak self] vin, ts, frame, connected in
            self?.handleLiveFrame(vin: vin, ts: ts, frame: frame, mg4controlConnected: connected)
        }
        liveStream.onStatus = { [weak self] event in
            self?.handleLiveStatus(event)
        }
        liveStream.onConnectionChange = { [weak self] connected in
            self?.handleLiveConnectionChange(connected)
        }
        liveStream.onAuthFailure = { [weak self] in
            self?.handleLiveAuthFailure()
        }
        liveStream.onPricingUpdated = { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                await self.refreshServerData(notifyOnError: false)
            }
        }
    }

    func startLiveStreamIfEligible() {
        configureLiveStreamIfNeeded()
        guard isForeground,
              UIApplication.shared.applicationState != .background,
              isServerMode,
              isSignedIn else {
            stopLiveStream()
            return
        }
        let token = MgtKeychain.get("account_token")
        guard !token.isEmpty else {
            stopLiveStream()
            return
        }
        liveStream.connect(serverUrl: currentServerUrl, token: token, vin: currentVehicle?.vin)
    }

    func stopLiveStream() {
        flushPendingLiveLocation()
        liveStream.disconnect()
        liveWsConnected = false
    }

    private func handleLiveConnectionChange(_ connected: Bool) {
        liveWsConnected = connected
        if !connected {
            flushPendingLiveLocation()
        }
    }

    private func handleLiveAuthFailure() {
        liveWsConnected = false
        let msg = "Sunucu oturumu geçersiz. Yeniden giriş yapın."
        lastError = msg
        showToast(msg, isError: true)
    }

    private func handleLiveStatus(_ event: MgtLiveStatusEvent) {
        guard isServerMode else { return }
        mg4controlConnected = event.mg4controlConnected
        if let frame = event.data {
            let vin = event.vin ?? currentVehicle?.vin ?? ""
            if !vin.isEmpty {
                let ts = normalizeEpochMs(frame.ts ?? event.lastSeenAt)
                handleLiveFrame(vin: vin, ts: ts, frame: frame, mg4controlConnected: event.mg4controlConnected)
            }
        }
    }

    private func handleLiveFrame(
        vin: String,
        ts: Double,
        frame: MgtServerLiveFrame,
        mg4controlConnected: Bool?
    ) {
        guard isServerMode else { return }
        let normVin = normalizedVinKey(vin.isEmpty ? (currentVehicle?.vin ?? "") : vin)
        guard !normVin.isEmpty else { return }
        if let mg4controlConnected {
            self.mg4controlConnected = mg4controlConnected
        }

        var incoming = frame
        let incomingTs = normalizeEpochMs(ts > 0 ? ts : incoming.ts)
        if incomingTs > 0 {
            incoming.ts = incomingTs
        }

        let previous = liveFrameByVin[normVin]
        if let previous {
            let prevTs = normalizeEpochMs(previous.ts)
            if incomingTs > 0 && prevTs > 0 && incomingTs < prevTs {
                return
            }
        }

        let mergedFrame = previous.map { $0.merging(incoming: incoming) } ?? incoming
        liveFrameByVin[normVin] = mergedFrame
        let nowMs = Date().timeIntervalSince1970 * 1000.0
        liveFrameReceivedAtMsByVin[normVin] = nowMs

        let isActiveVin = currentVehicle.map { normalizedVinKey($0.vin) == normVin } ?? false
        if isActiveVin && incomingTs > (lastPollAt ?? 0) {
            lastPollAt = incomingTs
        }

        let discreteChanged: Bool = {
            guard isActiveVin, let prev = previous else { return false }
            let chgChanged = prev.charging != nil && mergedFrame.charging != nil && prev.charging != mergedFrame.charging
            let lockChanged = prev.locked != nil && mergedFrame.locked != nil && prev.locked != mergedFrame.locked
            let climChanged = prev.climateOn != nil && mergedFrame.climateOn != nil && prev.climateOn != mergedFrame.climateOn
            let gunChanged = prev.gunConnected != nil && mergedFrame.gunConnected != nil && prev.gunConnected != mergedFrame.gunConnected
            return chgChanged || lockChanged || climChanged || gunChanged
        }()

        // Never write samples at 1 Hz; throttle persisted lastLocation to >= 20s (flushed on background/disconnect).
        if let lat = mergedFrame.lat, let lon = mergedFrame.lon,
           MgtSaicClient.isValidCoordinate(lat: lat, lon: lon) {
            let storeVin = vehicles.first(where: { normalizedVinKey($0.vin) == normVin })?.vin ?? normVin
            let locTs = gpsTime(mergedFrame.sensorTs, mergedFrame.ts)
            let loc = MgtVehicleLocation(
                lat: lat,
                lon: lon,
                ts: locTs,
                heading: mergedFrame.heading,
                speedKmh: mergedFrame.speedKmh,
                source: "mg4control"
            )
            if loc.ts >= (pendingLivePersistLocationByVin[storeVin]?.ts ?? 0) {
                pendingLivePersistLocationByVin[storeVin] = loc
            }
            if (nowMs - lastPersistedLiveLocationAt) >= 20_000.0 {
                flushPendingLiveLocation(nowMs: nowMs)
            }
        }

        // Throttle WidgetKit / Live Activity syncs to >= 20s or discrete state transitions.
        if isActiveVin && (discreteChanged || (nowMs - lastWidgetLiveSyncAt) >= 20_000.0) {
            lastWidgetLiveSyncAt = nowMs
            syncSharedBridgeAndWidget()
        }
    }

    private func flushPendingLiveLocation(nowMs: Double = Date().timeIntervalSince1970 * 1000.0) {
        guard !pendingLivePersistLocationByVin.isEmpty else { return }
        for (vin, loc) in pendingLivePersistLocationByVin {
            saveLocation(vin: vin, loc: loc)
        }
        pendingLivePersistLocationByVin.removeAll()
        lastPersistedLiveLocationAt = nowMs
    }

    // MARK: - Telemetry & Location Refresh

    func refreshNow(force: Bool = true) async {
        if isRefreshing || vehicleRefreshPending { return }
        isRefreshing = true
        defer { isRefreshing = false }


        if profile.mode == "server" {
            await syncServer()
            if force || serverOverview == nil || Date().timeIntervalSince(lastHistoryFetch) > 300 {
                await refreshServerData()
            }
            return
        }

        await pollLocalIsmart(force: force)
    }

    private func pollLocalIsmart(force: Bool, onlyVin: String? = nil) async {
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
        for vehicle in visibleVehicles where onlyVin == nil || vehicle.vin == onlyVin {
            let previous = samplesByVin[vehicle.vin]?.last
            do {
                let t = try await client.fetchStatusAndCharging(vin: vehicle.vin)
                let nowMs = Date().timeIntervalSince1970 * 1000.0
                let sample = sampleFromTelemetry(vin: vehicle.vin, ts: nowMs, t: t)
                saveSample(sample, persistLocation: true)
                consecutivePollFailures = 0
                lastPollAt = nowMs
                nextPollAt = MgtPollPlanner.nextPollTimestamp(
                    nowMs: nowMs,
                    settings: settings,
                    sample: sample,
                    failures: 0
                )
                recordApiUsage(bytes: 1024, isError: false)
                notifyTransitionIfNeeded(vehicle: vehicle, prev: previous, next: sample)
            } catch MgtSaicError.authFailed(let msg) {
                profile.ismart?.status = "auth_failed"
                profile.ismart?.lastError = msg
                persistProfile()
                consecutivePollFailures += 1
                recordApiUsage(bytes: msg.utf8.count, isError: true)
                hadError = msg
                break
            } catch {
                consecutivePollFailures += 1
                let friendly = MgtSaicClient.friendlyErrorMessage(error.localizedDescription)
                recordApiUsage(bytes: friendly.utf8.count, isError: true)
                hadError = friendly
            }
        }
        lastError = hadError
        if hadError == nil {
            profile.ismart?.status = "ok"
            profile.ismart?.lastError = nil
            persistProfile()
        } else {
            nextPollAt = MgtPollPlanner.nextPollTimestamp(
                nowMs: Date().timeIntervalSince1970 * 1000.0,
                settings: settings,
                sample: currentSample,
                failures: consecutivePollFailures
            )
            if force {
                showToast(hadError!, isError: true)
            }
        }
        refreshStorageMetrics()
        syncSharedBridgeAndWidget()
    }

    private func applyServerSettings(_ s: MgtServerSettings) {
        serverSettings = s
        let syncedMin = MgtPollSettings.clampMinTripDistance(s.minTripDistanceKm)
        var changedSettings = false
        if settings.minTripDistanceKm != syncedMin {
            settings.minTripDistanceKm = syncedMin
            changedSettings = true
        }
        if settings.dataPaused != s.dataPaused {
            settings.dataPaused = s.dataPaused
            changedSettings = true
        }
        if changedSettings {
            persistSettings()
        }

        let mappedPlaces = s.savedPlaces.map { p in
            MgtSavedPlace(
                id: p.id,
                name: p.name,
                lat: p.lat,
                lon: p.lon,
                radiusM: p.radiusM,
                icon: p.icon
            )
        }
        if mappedPlaces.isEmpty && !savedPlaces.isEmpty && !hasSyncedPlacesFromServer {
            hasSyncedPlacesFromServer = true
            let upload = savedPlaces.map {
                MgtServerSavedPlace(id: $0.id, name: $0.name, lat: $0.lat, lon: $0.lon, radiusM: $0.radiusM, icon: $0.icon)
            }
            Task { [weak self] in
                guard let self, self.isServerMode else { return }
                _ = try? await self.makeServerClient().patchSettings(MgtServerSettingsPatch(savedPlaces: upload))
            }
        } else {
            hasSyncedPlacesFromServer = true
            if savedPlaces != mappedPlaces {
                savedPlaces = mappedPlaces
                persistSavedPlaces()
            }
        }
    }

    private func pushSavedPlacesToServerIfNeeded() {
        guard isServerMode else { return }
        let payload = savedPlaces.map {
            MgtServerSavedPlace(id: $0.id, name: $0.name, lat: $0.lat, lon: $0.lon, radiusM: $0.radiusM, icon: $0.icon)
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                let res = try await self.makeServerClient().patchSettings(MgtServerSettingsPatch(savedPlaces: payload))
                self.serverSettings = res.settings
            } catch {
                self.showToast(MgtSaicClient.friendlyErrorMessage(error.localizedDescription), isError: true)
            }
        }
    }

    private func syncServer() async {
        let token = MgtKeychain.get("account_token")
        guard !token.isEmpty else { return }
        lastServerSyncAttemptMs = Date().timeIntervalSince1970 * 1000.0
        let client = makeServerClient(token: token)
        let prevSample = currentSample
        do {
            var cursor = profile.serverCursor
            var totalBytes = 0
            for page in 0..<4 {
                let json = try await client.syncRaw(since: cursor)
                totalBytes += (try? JSONSerialization.data(withJSONObject: json).count) ?? 512
                if page == 0 {
                    if let email = json["email"] as? String { profile.email = email }
                    if let uid = json["userId"] as? String { profile.userId = uid }
                    if let admin = json["isAdmin"] as? Bool { profile.isAdmin = admin }
                    if let frozen = json["frozen"] as? Bool { profile.frozen = frozen }

                    if let vArr = json["vehicles"],
                       let vData = try? JSONSerialization.data(withJSONObject: vArr),
                       let decoded = try? decoder.decode([MgtVehicle].self, from: vData) {
                        vehicles = decoded
                        // Server vehicle name is source of truth in server mode
                        for v in decoded {
                            let key = normalizedVinKey(v.vin)
                            if let serverName = v.name?.trimmingCharacters(in: .whitespacesAndNewlines), !serverName.isEmpty {
                                customVehicleNames[key] = serverName
                            } else {
                                customVehicleNames.removeValue(forKey: key)
                            }
                        }
                        if customVehicleNames.isEmpty {
                            meta.removeValue(forKey: "customVehicleNames")
                        } else {
                            meta["customVehicleNames"] = customVehicleNames
                        }
                        persistMeta()
                        persistVehicles()
                        if selectedVin.isEmpty || !visibleVehicles.contains(where: { $0.vin == selectedVin }) {
                            selectedVin = visibleVehicles.first?.vin ?? ""
                        }
                    }
                    if let sObj = json["settings"],
                       let sData = try? JSONSerialization.data(withJSONObject: sObj),
                       let decoded = try? decoder.decode(MgtServerSettings.self, from: sData) {
                        applyServerSettings(decoded)
                    }
                    if let pObj = json["poller"],
                       let pData = try? JSONSerialization.data(withJSONObject: pObj),
                       let decoded = try? decoder.decode(MgtServerPollerStatus.self, from: pData) {
                        nextPollAt = decoded.paused ? nil : decoded.nextPollAt
                    }
                }
                guard let samplesArr = json["samples"] as? [Any] else {
                    throw URLError(.cannotParseResponse)
                }
                let sData = try JSONSerialization.data(withJSONObject: samplesArr)
                let decoded = try decoder.decode([MgtSample].self, from: sData)
                for s in decoded {
                    saveSample(s, persistLocation: true)
                }
                let nextCursor = (json["cursor"] as? String) ?? ""
                let hasMore = (json["hasMore"] as? Bool) ?? false
                if !nextCursor.isEmpty {
                    profile.serverCursor = nextCursor
                }
                if !hasMore || nextCursor.isEmpty || nextCursor == cursor {
                    break
                }
                cursor = nextCursor
            }
            recordApiUsage(bytes: totalBytes, isError: false)
            profile.serverSyncedAt = Date().timeIntervalSince1970 * 1000.0
            persistProfile()
            lastPollAt = currentSample?.ts ?? Date().timeIntervalSince1970 * 1000.0
            lastError = nil
            if let vehicle = currentVehicle, let next = currentSample, prevSample?.ts != next.ts {
                notifyTransitionIfNeeded(vehicle: vehicle, prev: prevSample, next: next)
            }
            refreshStorageMetrics()
            syncSharedBridgeAndWidget()
        } catch {
            let friendly = MgtSaicClient.friendlyErrorMessage(error.localizedDescription)
            recordApiUsage(bytes: friendly.utf8.count, isError: true)
            lastError = friendly
            showToast(friendly, isError: true)
        }
    }

    func refreshLocation() async {
        await refreshVehicle(locationFeedback: true)
    }

    // A manual refresh explicitly polls the selected car. Periodic sync stays passive.
    func refreshVehicle(locationFeedback: Bool = false) async {
        guard let vin = currentVehicle?.vin, !settings.demo, !vehicleRefreshPending else { return }
        vehicleRefreshPending = true
        isLocationRefreshing = locationFeedback
        defer {
            vehicleRefreshPending = false
            isLocationRefreshing = false
        }
        // An ongoing passive sync must not swallow a user's explicit pull.
        while isRefreshing {
            do { try await Task.sleep(nanoseconds: 150_000_000) } catch { return }
        }
        guard currentVehicle?.vin == vin, !Task.isCancelled else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let previousGPS = currentLocation?.ts ?? 0
        var pollFailed = false
        if isServerMode {
            let client = makeServerClient()
            do {
                _ = try await client.requestServerPoll(vin: vin)
            } catch {
                pollFailed = true
            }
            guard currentVehicle?.vin == vin, !Task.isCancelled else { return }
            await syncServer()
            if locationFeedback {
                if let ov = try? await client.fetchOverviewQuick(vin: vin, timeoutSeconds: 8),
                   currentVehicle?.vin == vin {
                    serverOverview = ov
                    if let connected = ov.mg4controlConnected { mg4controlConnected = connected }
                    applyOverviewLocation(from: ov)
                }
            } else {
                await refreshServerData()
            }
        } else {
            await pollLocalIsmart(force: true, onlyVin: vin)
        }
        guard currentVehicle?.vin == vin, !Task.isCancelled else { return }
        if pollFailed || lastError != nil {
            showToast("Araç verileri tam olarak yenilenemedi.", isError: true)
        } else if locationFeedback {
            if let loc = currentLocation, loc.ts > previousGPS, loc.source != "cached",
               abs(Date().timeIntervalSince1970 * 1000 - loc.ts) < 120_000 {
                CarHaptics.success()
                showToast("Araç konumu güncellendi.")
            } else {
                showToast(currentLocation == nil ? "GPS konumu alınamadı." :
                    "Yeni GPS ölçümü gelmedi. Son bilinen konum gösteriliyor.")
            }
        }
    }

    // MARK: - Commands

    func sendCommand(
        _ command: String,
        temperatureC: Int? = nil,
        seatLeft: Int? = nil,
        seatRight: Int? = nil,
        seatRearLeft: Int? = nil,
        seatRearRight: Int? = nil,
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
        let sensitive: Set<String> = ["unlock", "tailgate", "find_car", "windows_open", "windows_ventilate"]
        if sensitive.contains(command) && !settings.allowSensitive {
            showToast("Hassas komut izni kapalı. Ayarlar'dan açın.", isError: true)
            return
        }

        let nowMs = Date().timeIntervalSince1970 * 1000.0
        if rateLimitUntilMs > nowMs {
            let mins = max(1, Int(((rateLimitUntilMs - nowMs) / 60_000.0).rounded(.up)))
            let msg = "iSmart hız sınırı nedeniyle \(mins) dk beklemelisiniz."
            commandStatus = MgtCommandStatus(command: command, label: commandLabel(command), state: .failed, message: msg)
            scheduleCommandDismiss(afterSeconds: 4.0)
            showToast(msg, isError: true)
            return
        }

        let family = commandFamily(for: command)
        verifyTasksByFamily[family]?.cancel()
        verifyTasksByFamily.removeValue(forKey: family)

        let sentAtMs = nowMs
        let baselineRealTs = max(nowMs, samplesByVin[vehicle.vin]?.last?.ts ?? 0)
        let baselineLiveFrame = liveFrameByVin[normalizedVinKey(vehicle.vin)]
        let changingSetpoint = command == "climate_on" && currentSample?.climateOn == 1

        let effectiveSlot = slot ?? command
        let label = commandLabel(command)
        sendingSlots.insert(effectiveSlot)
        commandDismissTask?.cancel()
        withAnimation(CarTheme.spring) {
            commandStatus = MgtCommandStatus(command: command, label: label, state: .sending, message: "\(label) gönderiliyor…")
        }
        CarHaptics.medium()
        defer { sendingSlots.remove(effectiveSlot) }

        if let temp = temperatureC {
            targetClimateTemp = min(33, max(17, temp))
            meta["climateTemp.local.\(vehicle.vin)"] = targetClimateTemp
            persistMeta()
        }

        let resolvedSeatLeft = seatRearLeft ?? seatLeft
        let resolvedSeatRight = seatRearRight ?? seatRight
        let knownTargetSoc = currentSample?.targetSoc.map { Int($0.rounded()) }
        let knownCurrentLimitA = currentSample?.chargeCurrentLimitA

        do {
            let msg: String
            var commandVia: String? = nil
            var serverVerifyDelaysSec: [Double]? = nil
            if profile.mode == "server" {
                let server = makeServerClient()
                var extra: [String: String] = [:]
                if let temperatureC { extra["temperature"] = String(temperatureC) }
                if let resolvedSeatLeft { extra["seatLeft"] = String(resolvedSeatLeft) }
                if let resolvedSeatRight { extra["seatRight"] = String(resolvedSeatRight) }
                if let seatRearLeft { extra["seatRearLeft"] = seatRearLeft > 0 ? "1" : "0" }
                if let seatRearRight { extra["seatRearRight"] = seatRearRight > 0 ? "1" : "0" }
                if let steeringHeat {
                    let normalized = steeringHeat > 0 ? "1" : "0"
                    extra["steeringHeat"] = normalized
                    if command == "steering_wheel_heat", extra["seatLeft"] == nil {
                        extra["seatLeft"] = normalized
                    }
                } else if command == "steering_wheel_heat", let seatLeft {
                    extra["steeringHeat"] = seatLeft > 0 ? "1" : "0"
                }
                if let targetSoc {
                    extra["targetSoc"] = String(targetSoc)
                } else if command == "charge_current", let knownTargetSoc {
                    extra["targetSoc"] = String(knownTargetSoc)
                }
                if let currentLimitA {
                    extra["currentLimitA"] = String(currentLimitA)
                } else if command == "target_soc", let knownCurrentLimitA {
                    extra["currentLimitA"] = String(knownCurrentLimitA)
                }
                let res = try await server.sendCommandDetailed(vin: vehicle.vin, command: command, extra: extra)

                // Explicit MG4Control / policy rejection: never trigger rate-limit lockout or fallback.
                if res.rejected == true || res.error == "rejected_by_vehicle" {
                    let rawReject = [res.message, res.reason]
                        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .first { !$0.isEmpty }
                    let rejectMsg = rawReject ?? "Komut araç tarafından reddedildi."
                    recordApiUsage(bytes: rejectMsg.utf8.count + 128, isError: true)
                    CarHaptics.error()
                    withAnimation(CarTheme.spring) {
                        commandStatus = MgtCommandStatus(
                            command: command,
                            label: label,
                            state: .failed,
                            message: rejectMsg,
                            via: res.via
                        )
                    }
                    scheduleCommandDismiss(afterSeconds: 5.0)
                    showToast(rejectMsg, isError: true)
                    postCommandFailureNotification(command: command, detail: rejectMsg)
                    return
                }

                if res.via == "mg4control", res.ok, res.verified == true {
                    if let liveState = res.liveState {
                        let frameTs = normalizeEpochMs(liveState.ts ?? (Date().timeIntervalSince1970 * 1000.0))
                        handleLiveFrame(vin: vehicle.vin, ts: frameTs, frame: liveState, mg4controlConnected: true)
                        if let lat = liveState.lat, let lon = liveState.lon,
                           MgtSaicClient.isValidCoordinate(lat: lat, lon: lon) {
                            flushPendingLiveLocation()
                        }
                    }
                    let doneMsg = "\(label) doğrulandı (MG4Control)."
                    recordApiUsage(bytes: doneMsg.utf8.count + 256, isError: false)
                    CarHaptics.success()
                    withAnimation(CarTheme.spring) {
                        commandStatus = MgtCommandStatus(
                            command: command,
                            label: label,
                            state: .done,
                            message: doneMsg,
                            via: "mg4control"
                        )
                    }
                    syncSharedBridgeAndWidget()
                    scheduleCommandDismiss(afterSeconds: 3.5)
                    return
                }

                if let liveState = res.liveState {
                    let frameTs = normalizeEpochMs(liveState.ts ?? (Date().timeIntervalSince1970 * 1000.0))
                    handleLiveFrame(
                        vin: vehicle.vin,
                        ts: frameTs,
                        frame: liveState,
                        mg4controlConnected: res.via == "mg4control" ? true : nil
                    )
                }
                commandVia = res.via
                serverVerifyDelaysSec = res.verifyDelaysSec
                msg = res.message ?? "Komut gönderildi."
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
                    seatLeft: resolvedSeatLeft ?? (command == "heated_seats_rear" ? 0 : (currentSample?.seatHeatLeft ?? 0)),
                    seatRight: resolvedSeatRight ?? (command == "heated_seats_rear" ? 0 : (currentSample?.seatHeatRight ?? 0)),
                    steeringHeat: steeringHeat,
                    targetSoc: targetSoc ?? 80,
                    currentLimitA: currentLimitA ?? 0,
                    knownTargetSoc: knownTargetSoc,
                    knownCurrentLimitA: knownCurrentLimitA
                )
            }

            recordApiUsage(bytes: msg.utf8.count + 256, isError: false)
            if !shouldVerifyCommand(command) { showToast(msg) }

            if shouldVerifyCommand(command) {
                withAnimation(CarTheme.spring) {
                    commandStatus = MgtCommandStatus(
                        command: command,
                        label: label,
                        state: .verifying,
                        message: "\(label) araçtan doğrulanıyor…",
                        via: commandVia
                    )
                }
                let vinCopy = vehicle.vin
                let commandViaCopy = commandVia
                let delaysCopy = serverVerifyDelaysSec
                let task = Task { @MainActor [weak self] in
                    let isServer = self?.profile.mode == "server"
                    let schedule: [(delay: Double, triggerPoll: Bool)]
                    if isServer {
                        if let rawDelays = delaysCopy, !rawDelays.isEmpty {
                            var prev = 0.0
                            var built: [(delay: Double, triggerPoll: Bool)] = []
                            for (idx, cumulative) in rawDelays.sorted().enumerated() {
                                let delta = max(1.0, min(30.0, cumulative - prev))
                                prev = max(prev, cumulative)
                                built.append((delta, idx >= 2))
                            }
                            schedule = built
                        } else {
                            schedule = [(7.0, false), (9.0, false), (12.0, true), (17.0, true)]
                        }
                    } else {
                        schedule = [(8.0, false), (14.0, false), (22.0, false)]
                    }

                    for step in schedule {
                        if isServer {
                            let ticks = max(1, Int((step.delay / 0.5).rounded(.up)))
                            for _ in 0..<ticks {
                                try? await Task.sleep(nanoseconds: 500_000_000)
                                guard let self, !Task.isCancelled, self.currentVehicle?.vin == vinCopy else { return }
                                if self.verifyCommandFromLiveFrame(
                                    command,
                                    vin: vinCopy,
                                    sentAtMs: sentAtMs,
                                    baselineFrame: baselineLiveFrame,
                                    changingSetpoint: changingSetpoint,
                                    temperatureC: temperatureC,
                                    targetSoc: targetSoc,
                                    currentLimitA: currentLimitA,
                                    seatLeft: resolvedSeatLeft,
                                    seatRight: resolvedSeatRight,
                                    steeringHeat: steeringHeat
                                ) {
                                    withAnimation(CarTheme.spring) {
                                        self.commandStatus = MgtCommandStatus(
                                            command: command,
                                            label: label,
                                            state: .done,
                                            message: "\(label) doğrulandı (MG4Control).",
                                            via: "mg4control"
                                        )
                                    }
                                    CarHaptics.success()
                                    self.syncSharedBridgeAndWidget()
                                    self.verifyTasksByFamily.removeValue(forKey: family)
                                    self.scheduleCommandDismiss(afterSeconds: 3.5)
                                    return
                                }
                            }
                        } else {
                            try? await Task.sleep(nanoseconds: UInt64(step.delay * 1_000_000_000.0))
                        }

                        guard let self, !Task.isCancelled else { return }
                        if self.profile.mode == "server" {
                            if step.triggerPoll {
                                _ = try? await self.makeServerClient().requestServerPoll(vin: vinCopy)
                            }
                            await self.syncServer()
                        } else {
                            await self.pollLocalIsmart(force: false)
                        }
                        guard !Task.isCancelled, self.currentVehicle?.vin == vinCopy else { return }

                        if self.profile.mode == "server",
                           self.verifyCommandFromLiveFrame(
                               command,
                               vin: vinCopy,
                               sentAtMs: sentAtMs,
                               baselineFrame: baselineLiveFrame,
                               changingSetpoint: changingSetpoint,
                               temperatureC: temperatureC,
                               targetSoc: targetSoc,
                               currentLimitA: currentLimitA,
                               seatLeft: resolvedSeatLeft,
                               seatRight: resolvedSeatRight,
                               steeringHeat: steeringHeat
                           ) {
                            withAnimation(CarTheme.spring) {
                                self.commandStatus = MgtCommandStatus(
                                    command: command,
                                    label: label,
                                    state: .done,
                                    message: "\(label) doğrulandı (MG4Control).",
                                    via: "mg4control"
                                )
                            }
                            CarHaptics.success()
                            self.syncSharedBridgeAndWidget()
                            self.verifyTasksByFamily.removeValue(forKey: family)
                            self.scheduleCommandDismiss(afterSeconds: 3.5)
                            return
                        }

                        // Never verify from a coalesced snapshot. A new GPS point can carry an old lock.
                        if let latest = self.samplesByVin[vinCopy]?.last(where: {
                            $0.ts > baselineRealTs && ($0.source == "live" || $0.source == "mg4control")
                        }),
                           (latest.source == "mg4control"
                            ? self.mg4SampleObservedAfter(
                                command,
                                sample: latest,
                                baselineTs: baselineRealTs,
                                seatLeft: resolvedSeatLeft,
                                seatRight: resolvedSeatRight
                            )
                            : (latest.statusTs.map { ($0 < 1e12 ? $0 * 1000 : $0) >= nowMs - 1000 } ?? true)),
                           (!changingSetpoint || temperatureC == nil ||
                            self.samplesByVin[vinCopy]?.last(where: {
                                ($0.observedAt("hvacSetpointC") ?? 0) > baselineRealTs && $0.source == "mg4control" && $0.hvacSetpointC != nil
                            })?.hvacSetpointC == temperatureC.map({ Double($0) }) ||
                            self.liveFrameHasMatchingSetpoint(
                                vin: vinCopy,
                                sentAtMs: sentAtMs,
                                baselineFrame: baselineLiveFrame,
                                temperatureC: temperatureC
                            )),
                           self.commandMatchesSample(
                               command,
                               sample: latest,
                               targetSoc: targetSoc,
                               currentLimitA: currentLimitA,
                               seatLeft: resolvedSeatLeft,
                               seatRight: resolvedSeatRight,
                               steeringHeat: steeringHeat
                           ) {
                            let isMg4 = latest.source == "mg4control"
                            let via = isMg4 ? "mg4control" : commandViaCopy
                            let doneMessage = isMg4 ? "\(label) doğrulandı (MG4Control)." : "\(label) doğrulandı."
                            withAnimation(CarTheme.spring) {
                                self.commandStatus = MgtCommandStatus(command: command, label: label, state: .done, message: doneMessage, via: via)
                            }
                            CarHaptics.success()
                            self.syncSharedBridgeAndWidget()
                            self.verifyTasksByFamily.removeValue(forKey: family)
                            self.scheduleCommandDismiss(afterSeconds: 3.5)
                            return
                        }
                    }
                    guard let self, !Task.isCancelled else { return }
                    let unconfirmedMsg = "\(label) gönderildi ancak araçtan doğrulanamadı."
                    withAnimation(CarTheme.spring) {
                        self.commandStatus = MgtCommandStatus(command: command, label: label, state: .unconfirmed, message: unconfirmedMsg, via: commandViaCopy)
                    }
                    CarHaptics.warning()
                    self.postCommandFailureNotification(command: command, detail: unconfirmedMsg)
                    self.verifyTasksByFamily.removeValue(forKey: family)
                    self.scheduleCommandDismiss(afterSeconds: 5.0)
                }
                verifyTasksByFamily[family] = task
            } else {
                withAnimation(CarTheme.spring) {
                    commandStatus = MgtCommandStatus(command: command, label: label, state: .done, message: msg, via: commandVia)
                }
                scheduleCommandDismiss(afterSeconds: 3.5)
            }
        } catch {
            if MgtSaicClient.isRateLimitError(error) {
                rateLimitUntilMs = Date().timeIntervalSince1970 * 1000.0 + 600_000.0
            }
            let friendly = MgtSaicClient.friendlyErrorMessage(error.localizedDescription)
            recordApiUsage(bytes: friendly.utf8.count, isError: true)
            CarHaptics.error()
            withAnimation(CarTheme.spring) {
                commandStatus = MgtCommandStatus(command: command, label: label, state: .failed, message: friendly)
            }
            scheduleCommandDismiss(afterSeconds: 5.0)
            showToast(friendly, isError: true)
            postCommandFailureNotification(command: command, detail: friendly)
        }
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
        if profile.mode == "local" {
            nextPollAt = MgtPollPlanner.nextPollTimestamp(
                nowMs: Date().timeIntervalSince1970 * 1000.0,
                settings: settings,
                sample: currentSample,
                failures: consecutivePollFailures
            )
        }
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

    func pruneOldSamples(silent: Bool = false) {
        guard settings.retentionDays >= 30 else { return }
        let cutoff = Int64(Date().timeIntervalSince1970 * 1000.0) - Int64(settings.retentionDays) * 86_400_000
        db.pruneSamples(olderThanTs: cutoff)
        for key in samplesByVin.keys {
            samplesByVin[key]?.removeAll { Int64($0.ts) < cutoff }
        }
        refreshStorageMetrics()
        if !silent {
            showToast("Eski ölçümler temizlendi.")
        }
    }

    func clearLocalCache() {
        db.clearSamples()
        profile.serverCursor = nil
        persistProfile()
        samplesByVin = [:]
        serverOverview = nil
        serverHealth = nil
        serverTrips = []
        serverCharges = []
        lastServerSyncAttemptMs = 0
        refreshStorageMetrics()
        if isServerMode && isSignedIn {
            Task { await refreshNow(force: true) }
        }
        showToast("Yerel önbellek temizlendi.")
    }

    func requestNotificationsPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])
        await refreshSystemStatus()
    }

    func onAppBecameActive() async {
        isForeground = true
        drainNativeUpdates()
        await refreshSystemStatus()
        startLiveStreamIfEligible()
        if isSignedIn {
            let nowMs = Date().timeIntervalSince1970 * 1000.0
            if isServerMode {
                if (nowMs - lastServerSyncAttemptMs) > 10_000.0 {
                    await refreshNow(force: false)
                }
            } else if !settings.dataPaused {
                if nextPollAt == nil || nowMs >= (nextPollAt ?? 0) {
                    await refreshNow(force: false)
                }
            }
        }
        syncSharedBridgeAndWidget()
    }

    func onAppEnteredBackground() {
        isForeground = false
        stopLiveStream()
    }

    func setServerDataPaused(_ paused: Bool) async {
        if isServerMode {
            let previous = settings.dataPaused
            settings.dataPaused = paused
            persistSettings()
            do {
                _ = try await updateServerSettings(MgtServerSettingsPatch(dataPaused: paused))
            } catch {
                settings.dataPaused = previous
                persistSettings()
                showToast(MgtSaicClient.friendlyErrorMessage(error.localizedDescription), isError: true)
            }
        } else {
            updateSettings { $0.dataPaused = paused }
        }
    }

    func refreshSystemStatus() async {
        let settingsObj = await UNUserNotificationCenter.current().notificationSettings()
        notificationsGranted = settingsObj.authorizationStatus == .authorized || settingsObj.authorizationStatus == .provisional
        liveActivitiesEnabled = ActivityAuthorizationInfo().areActivitiesEnabled
        switch UIApplication.shared.backgroundRefreshStatus {
        case .available:
            backgroundRefreshStatusLabel = "ETKİN"
        case .restricted:
            backgroundRefreshStatusLabel = "KISITLI"
        case .denied:
            backgroundRefreshStatusLabel = "KAPALI"
        @unknown default:
            backgroundRefreshStatusLabel = "BİLİNMİYOR"
        }
        lastBackgroundRefreshAt = shared.lastBackgroundRefreshAt()
        refreshStorageMetrics()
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
        let key = normalizedVinKey(vin)
        return customVehicleNames[key] ?? vehicles.first(where: { normalizedVinKey($0.vin) == key })?.name ?? ""
    }

    func setVehicleDisplayName(_ name: String, for vin: String) {
        let key = normalizedVinKey(vin)
        guard !key.isEmpty else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName: String? = trimmed.isEmpty ? nil : String(trimmed.prefix(40))
        if let finalName {
            customVehicleNames[key] = finalName
            showToast("Araç adı güncellendi.")
        } else {
            customVehicleNames.removeValue(forKey: key)
            showToast("Araç adı varsayılana döndürüldü.")
        }
        if let idx = vehicles.firstIndex(where: { normalizedVinKey($0.vin) == key }) {
            vehicles[idx].name = finalName
            persistVehicles()
        }
        if customVehicleNames.isEmpty {
            meta.removeValue(forKey: "customVehicleNames")
        } else {
            meta["customVehicleNames"] = customVehicleNames
        }
        persistMeta()
        CarHaptics.success()
        syncSharedBridgeAndWidget()

        if isServerMode {
            Task { [weak self] in
                guard let self else { return }
                do {
                    let updated = try await self.makeServerClient().updateVehicleName(vin: key, name: finalName)
                    if let idx = self.vehicles.firstIndex(where: { self.normalizedVinKey($0.vin) == key }) {
                        self.vehicles[idx].name = updated.name
                        self.persistVehicles()
                    }
                    self.syncSharedBridgeAndWidget()
                } catch {
                    self.showToast(MgtSaicClient.friendlyErrorMessage(error.localizedDescription), isError: true)
                }
            }
        }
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
        pushSavedPlacesToServerIfNeeded()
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
        pushSavedPlacesToServerIfNeeded()
        CarHaptics.success()
        showToast("Kayıtlı yer güncellendi.")
    }

    func deleteSavedPlace(id: String) {
        let before = savedPlaces.count
        savedPlaces.removeAll { $0.id == id }
        guard savedPlaces.count != before else { return }
        persistSavedPlaces()
        pushSavedPlacesToServerIfNeeded()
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

    func refreshServerData(months: Int = 12, notifyOnError: Bool = false) async {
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
        guard isServerMode, vin == currentVehicle?.vin else { return }
        if case .success = tr, case .success = ch { lastHistoryFetch = Date() }
        var firstError: String?

        switch ov {
        case .success(let val):
            serverOverview = val
            if let connected = val.mg4controlConnected {
                mg4controlConnected = connected
            }
            serverWeightedEnergyPriceTry = val.totals.weightedEnergyPriceTry
            nextPollAt = (val.poller?.paused == true) ? nil : val.poller?.nextPollAt
            if !val.vehicles.isEmpty {
                let mappedVehicles = val.vehicles.map { sv in
                    MgtVehicle(
                        vin: sv.vin,
                        accountId: profile.email,
                        name: sv.name,
                        brand: sv.brand,
                        model: sv.model,
                        modelYear: sv.modelYear,
                        colour: sv.colour,
                        series: sv.series,
                        active: sv.active,
                        capabilities: sv.capabilities
                    )
                }
                vehicles = mappedVehicles
                for v in mappedVehicles {
                    let key = normalizedVinKey(v.vin)
                    if let serverName = v.name?.trimmingCharacters(in: .whitespacesAndNewlines), !serverName.isEmpty {
                        customVehicleNames[key] = serverName
                    } else {
                        customVehicleNames.removeValue(forKey: key)
                    }
                }
                if customVehicleNames.isEmpty {
                    meta.removeValue(forKey: "customVehicleNames")
                } else {
                    meta["customVehicleNames"] = customVehicleNames
                }
                persistMeta()
                persistVehicles()
            }
            applyOverviewLocation(from: val)
            lastPollAt = currentSample?.ts ?? val.serverTime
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
            serverWeightedEnergyPriceTry = val.weightedEnergyPriceTry
            applyServerSettings(val.settings)
        case .failure(let err):
            if firstError == nil { firstError = err.localizedDescription }
        }

        serverError = firstError
        if case .success = ov {
            syncSharedBridgeAndWidget()
        }
        if notifyOnError, let firstError {
            showToast(firstError, isError: true)
        }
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
        serverWeightedEnergyPriceTry = res.weightedEnergyPriceTry
        applyServerSettings(res.settings)
        serverError = nil
        if patch.minTripDistanceKm != nil || patch.acPriceTry != nil || patch.dcPriceTry != nil || patch.dataPaused != nil {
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
                var s = MgtSample(vin: vin, ts: u.ts, source: "background")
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
            if lastWidgetReloadKey != "placeholder" {
                lastWidgetReloadKey = "placeholder"
                WidgetCenter.shared.reloadTimelines(ofKind: "MgtVehicleWidget")
            }
            return
        }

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
                demo: false,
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
                notificationPrefs: notificationPrefs,
                targetClimateTemp: targetClimateTemp
            )
            try? shared.saveSession(cfg)
        }

        let etaLabel: String? = {
            guard sample.isCharging, let min = sample.chargeRemainingMin, min > 0 else { return nil }
            guard let measured = sample.observedAt("chargeRemainingMin") else { return nil }
            let target = Date(timeIntervalSince1970: measured / 1000 + min * 60.0)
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
            demo: false,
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

        let reloadKey = [
            vehicle.vin,
            vehicle.displayTitle,
            String(Int((sample.soc ?? -1).rounded())),
            String(Int((sample.rangeKm ?? -1).rounded())),
            String(sample.locked ?? -1),
            String(sample.climateOn ?? -1),
            sample.isCharging ? "1" : "0",
            String(sample.gunConnected ?? -1),
            sample.isMoving ? "1" : "0",
            String(Int(((sample.chargingPowerKw ?? 0) * 10).rounded())),
            etaLabel ?? "",
            String(customImages[vehicle.vin] != nil)
        ].joined(separator: "|")

        if reloadKey != lastWidgetReloadKey {
            lastWidgetReloadKey = reloadKey
            WidgetCenter.shared.reloadTimelines(ofKind: "MgtVehicleWidget")
        }

        if isSignedIn && !settings.dataPaused {
            let chargingNow = sample.isCharging
            if lastObservedChargingForBg != chargingNow {
                lastObservedChargingForBg = chargingNow
                AppDelegate.scheduleNextRefresh(isCharging: chargingNow)
            }
        }
    }

    // MARK: - Helpers

    private func startForegroundLoop() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard let self, !Task.isCancelled, self.isSignedIn else { continue }
                let nowMs = Date().timeIntervalSince1970 * 1000.0
                if self.profile.mode == "server" {
                    if (nowMs - self.lastServerSyncAttemptMs) < 30_000.0 {
                        continue
                    }
                    await self.refreshNow(force: false)
                } else {
                    if self.settings.dataPaused { continue }
                    if let next = self.nextPollAt, nowMs < next {
                        continue
                    }
                    await self.refreshNow(force: false)
                }
            }
        }
    }

    private func recordApiUsage(bytes: Int, isError: Bool) {
        let nowMs = Date().timeIntervalSince1970 * 1000.0
        let thirtyDaysMs = 30.0 * 86_400_000.0
        if (nowMs - apiUsage.windowStartMs) > thirtyDaysMs {
            apiUsage = MgtApiUsageStats(requests: 0, bytes: 0, errors: 0, windowStartMs: nowMs)
        }
        apiUsage.requests += 1
        apiUsage.bytes += max(0, bytes)
        if isError { apiUsage.errors += 1 }
        if let data = try? encoder.encode(apiUsage),
           let raw = String(data: data, encoding: .utf8) {
            db.setKv("local.usage", value: raw)
        }
    }

    private func refreshStorageMetrics() {
        dbSizeBytes = db.databaseFileSizeBytes()
        oldestSampleTs = samplesByVin.values.flatMap { $0 }.map(\.ts).min()
    }

    private func commandFamily(for command: String) -> String {
        switch command {
        case "lock", "unlock": return "lock"
        case "climate_on", "climate_off", "defrost": return "climate"
        case "charge_start", "charge_stop": return "charge"
        case "heated_seats": return "heated_seats"
        case "heated_seats_rear": return "heated_seats_rear"
        case "steering_wheel_heat": return "steering_wheel_heat"
        case "windows_close", "windows_ventilate", "windows_open": return "windows"
        case "battery_heat_on", "battery_heat_off": return "battery_heat"
        default: return command
        }
    }

    private func applyOverviewLocation(from val: MgtServerOverview) {
        guard let activeVin = currentVehicle?.vin else { return }
        let targetNorm = normalizedVinKey(activeVin)
        var candidates: [MgtVehicleLocation] = []
        if let l1 = val.latest1hz,
           let lat = l1.lat, let lon = l1.lon,
           MgtSaicClient.isValidCoordinate(lat: lat, lon: lon) {
            let v1 = normalizedVinKey(l1.vin ?? "")
            if v1.isEmpty || v1 == targetNorm {
                candidates.append(
                    MgtVehicleLocation(
                        lat: lat,
                        lon: lon,
                        ts: gpsTime(l1.sensorTs, l1.ts),
                        heading: l1.heading,
                        speedKmh: l1.speedKmh,
                        source: "mg4control"
                    )
                )
            }
        }
        if let ls = val.latestSample,
           let lat = ls.lat, let lon = ls.lon,
           MgtSaicClient.isValidCoordinate(lat: lat, lon: lon) {
            let vs = normalizedVinKey(ls.vin ?? "")
            if vs.isEmpty || vs == targetNorm {
                candidates.append(
                    MgtVehicleLocation(
                        lat: lat,
                        lon: lon,
                        ts: gpsTime(ls.sensorTs, ls.ts, ls.statusTs, ls.source),
                        heading: ls.heading,
                        speedKmh: ls.speedKmh,
                        source: ls.source ?? "server"
                    )
                )
            }
        }
        if let best = candidates.max(by: { $0.ts < $1.ts }) {
            let existing = locationsByVin[activeVin]
            let fillsMissingHeading = existing?.heading == nil && best.heading != nil
            if existing == nil || best.ts > (existing?.ts ?? 0) || fillsMissingHeading {
                let mergedHeading = best.heading ?? existing?.heading
                let chosen = (existing != nil && best.ts <= existing!.ts && fillsMissingHeading)
                    ? MgtVehicleLocation(
                        lat: existing!.lat,
                        lon: existing!.lon,
                        ts: existing!.ts,
                        heading: mergedHeading,
                        speedKmh: existing!.speedKmh,
                        source: existing!.source
                    )
                    : MgtVehicleLocation(
                        lat: best.lat,
                        lon: best.lon,
                        ts: best.ts,
                        heading: mergedHeading,
                        speedKmh: best.speedKmh,
                        source: best.source
                    )
                saveLocation(vin: activeVin, loc: chosen)
            }
        }
    }

    private func liveFrameHasMatchingSetpoint(
        vin: String,
        sentAtMs: Double,
        baselineFrame: MgtServerLiveFrame?,
        temperatureC: Int?
    ) -> Bool {
        guard let temperatureC else { return true }
        let normVin = normalizedVinKey(vin)
        guard let receivedAt = liveFrameReceivedAtMsByVin[normVin], receivedAt > sentAtMs,
              let frame = liveFrameByVin[normVin],
              let setpoint = frame.hvacSetpointC,
              setpoint.isFinite else {
            return false
        }
        let curTs = frame.fieldTimestamp("hvacSetpointC")
        let baseTs = baselineFrame?.fieldTimestamp("hvacSetpointC") ?? 0
        guard curTs > 0 && curTs > baseTs else { return false }
        return abs(setpoint - Double(temperatureC)) <= 0.5
    }

    private func verifyCommandFromLiveFrame(
        _ command: String,
        vin: String,
        sentAtMs: Double,
        baselineFrame: MgtServerLiveFrame?,
        changingSetpoint: Bool,
        temperatureC: Int?,
        targetSoc: Int?,
        currentLimitA: Int?,
        seatLeft: Int?,
        seatRight: Int?,
        steeringHeat: Int?
    ) -> Bool {
        let normVin = normalizedVinKey(vin)
        guard let receivedAt = liveFrameReceivedAtMsByVin[normVin], receivedAt > sentAtMs,
              let frame = liveFrameByVin[normVin] else {
            return false
        }
        func isFresh(_ field: String) -> Bool {
            let curTs = frame.fieldTimestamp(field)
            guard curTs > 0 else { return false }
            if let base = baselineFrame {
                return curTs > base.fieldTimestamp(field)
            }
            return true
        }
        switch command {
        case "lock":
            return isFresh("locked") && frame.locked == 1
        case "unlock":
            return isFresh("locked") && frame.locked == 0
        case "climate_on", "defrost":
            guard frame.climateOn == 1 else { return false }
            if changingSetpoint, let temp = temperatureC {
                guard isFresh("hvacSetpointC"), let sp = frame.hvacSetpointC, abs(sp - Double(temp)) <= 0.5 else {
                    return false
                }
                return true
            }
            return isFresh("climateOn")
        case "climate_off":
            return isFresh("climateOn") && frame.climateOn == 0
        case "charge_start":
            return isFresh("charging") && frame.charging == 1
        case "charge_stop":
            return isFresh("charging") && frame.charging == 0
        case "battery_heat_on":
            return isFresh("batteryHeat") && frame.batteryHeat == 1
        case "battery_heat_off":
            return isFresh("batteryHeat") && frame.batteryHeat == 0
        case "target_soc":
            guard let targetSoc, let actual = frame.targetSoc, isFresh("targetSoc") else { return false }
            return abs(actual - Double(targetSoc)) <= 2.0
        case "charge_current":
            guard let currentLimitA else { return false }
            let fresh = isFresh("chargeCurrentLimitA") || isFresh("acCurrentCode") || isFresh("chargeCurrentLimitLabel")
            guard fresh else { return false }
            if currentLimitA == 0 {
                return frame.chargeCurrentLimitA == 0
                    || frame.acCurrentCode == 4
                    || frame.chargeCurrentLimitLabel?.uppercased() == "MAX"
            }
            return frame.chargeCurrentLimitA == currentLimitA
        case "heated_seats":
            var checked = false
            if let l = seatLeft {
                guard isFresh("seatHeatLeft"), frame.seatHeatLeft == l else { return false }
                checked = true
            }
            if let r = seatRight {
                guard isFresh("seatHeatRight"), frame.seatHeatRight == r else { return false }
                checked = true
            }
            return checked
        case "steering_wheel_heat":
            let want = (steeringHeat ?? seatLeft ?? 0) > 0 ? 1 : 0
            return isFresh("steeringHeat") && frame.steeringHeat == want
        default:
            return false
        }
    }

    private func mg4SampleObservedAfter(
        _ command: String,
        sample: MgtSample,
        baselineTs: Double,
        seatLeft: Int?,
        seatRight: Int?
    ) -> Bool {
        func fresh(_ field: String) -> Bool {
            (sample.observedAt(field) ?? 0) > baselineTs
        }
        switch command {
        case "lock", "unlock": return fresh("locked")
        case "climate_on", "climate_off", "defrost": return fresh("climateOn")
        case "charge_start", "charge_stop": return fresh("charging")
        case "battery_heat_on", "battery_heat_off": return fresh("batteryHeat")
        case "target_soc": return fresh("targetSoc")
        case "charge_current": return fresh("chargeCurrentLimitA") || fresh("acCurrentCode")
        case "heated_seats":
            if seatLeft != nil && !fresh("seatHeatLeft") { return false }
            if seatRight != nil && !fresh("seatHeatRight") { return false }
            return seatLeft != nil || seatRight != nil
        case "steering_wheel_heat": return fresh("steeringHeat")
        default: return true
        }
    }

    private func commandMatchesSample(
        _ command: String,
        sample: MgtSample,
        targetSoc: Int?,
        currentLimitA: Int?,
        seatLeft: Int?,
        seatRight: Int?,
        steeringHeat: Int?
    ) -> Bool {
        switch command {
        case "lock": return sample.locked == 1
        case "unlock": return sample.locked == 0
        case "climate_on", "defrost": return sample.climateOn == 1
        case "climate_off": return sample.climateOn == 0
        case "charge_start": return sample.charging == 1
        case "charge_stop": return sample.charging == 0
        case "battery_heat_on": return sample.batteryHeat == 1
        case "battery_heat_off": return sample.batteryHeat == 0
        case "target_soc":
            guard let targetSoc, let actual = sample.targetSoc else { return false }
            return abs(actual - Double(targetSoc)) <= 2.0
        case "charge_current":
            guard let currentLimitA else { return false }
            if currentLimitA == 0 {
                return sample.chargeCurrentLimitA == 0
                    || sample.acCurrentCode == 4
                    || sample.chargeCurrentLimitLabel?.uppercased() == "MAX"
            }
            guard let actual = sample.chargeCurrentLimitA else { return false }
            return actual == currentLimitA
        case "heated_seats":
            if let l = seatLeft, sample.seatHeatLeft != l { return false }
            if let r = seatRight, sample.seatHeatRight != r { return false }
            return seatLeft != nil || seatRight != nil
        case "steering_wheel_heat":
            let want = (steeringHeat ?? seatLeft ?? 0) > 0 ? 1 : 0
            return sample.steeringHeat == want
        default:
            return true
        }
    }

    private func shouldVerifyCommand(_ command: String) -> Bool {
        switch command {
        case "lock", "unlock", "climate_on", "climate_off", "defrost",
             "charge_start", "charge_stop", "target_soc", "charge_current",
             "battery_heat_on", "battery_heat_off", "heated_seats", "steering_wheel_heat":
            return true
        default:
            return false
        }
    }

    private func scheduleCommandDismiss(afterSeconds seconds: Double = 3.5) {
        commandDismissTask?.cancel()
        commandDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000.0))
            guard !Task.isCancelled else { return }
            withAnimation(CarTheme.spring) {
                if self?.commandStatus?.state != .sending && self?.commandStatus?.state != .verifying {
                    self?.commandStatus = nil
                }
            }
        }
    }

    func dismissCommandStatus() {
        commandDismissTask?.cancel()
        withAnimation(CarTheme.spring) {
            commandStatus = nil
        }
    }

    private func postCommandFailureNotification(command: String, detail: String) {
        guard notificationPrefs.commandFailed else { return }
        postLocalNotification(
            id: "mgt.cmd.fail.\(Int(Date().timeIntervalSince1970))",
            title: "Komut başarısız: \(commandLabel(command))",
            body: detail
        )
    }

    func sendTestNotification() async -> (ok: Bool, message: String) {
        let center = UNUserNotificationCenter.current()
        let current = await center.notificationSettings()
        if current.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .badge, .sound])
        }
        await refreshSystemStatus()
        guard notificationsGranted else {
            return (false, "Bildirim izni verilmedi. iOS Ayarlar'dan etkinleştirin.")
        }
        postLocalNotification(
            id: "mgt.test.\(Int(Date().timeIntervalSince1970))",
            title: "MG Takip",
            body: "Bildirimler çalışıyor. Şarj, düşük batarya ve komut uyarıları buradan gelecek."
        )
        return (true, "Test bildirimi gönderildi.")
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
            lon: t.lon,
            heading: t.heading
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
        case "windows_close": return "Camları kapatma"
        case "windows_ventilate": return "Camları havalandırma"
        case "windows_open": return "Camları açma"
        case "charge_start": return "Şarj başlatma"
        case "charge_stop": return "Şarj durdurma"
        case "target_soc": return "Hedef şarj"
        case "charge_current": return "Şarj akımı"
        case "find_car": return "Korna + far"
        case "battery_heat_on": return "Pil ısıtma açma"
        case "battery_heat_off": return "Pil ısıtma kapatma"
        default: return "Komut"
        }
    }
}
