import Foundation

public struct MgtSaicVehicleInfo: Codable, Sendable {
    public var vin: String
    public var brandName: String?
    public var modelName: String?
    public var modelYear: String?
    public var colorName: String?
    public var series: String?
    public var name: String?
    public var capabilities: MgtVehicleCapabilities?

    public init(
        vin: String,
        brandName: String? = nil,
        modelName: String? = nil,
        modelYear: String? = nil,
        colorName: String? = nil,
        series: String? = nil,
        name: String? = nil,
        capabilities: MgtVehicleCapabilities? = nil
    ) {
        self.vin = vin
        self.brandName = brandName
        self.modelName = modelName
        self.modelYear = modelYear
        self.colorName = colorName
        self.series = series
        self.name = name
        self.capabilities = capabilities
    }
}

public struct MgtSaicTelemetry: Sendable {
    public var soc: Double?
    public var rangeKm: Double?
    public var locked: Int?
    public var climateOn: Int?
    public var charging: Bool?
    public var gunConnected: Bool?
    public var chargingPowerKw: Double?
    public var chargeRemainingMin: Double?
    public var targetSoc: Double?
    public var isDc: Bool

    // Extended telemetry for full native SwiftUI UI
    public var source: String = "live"
    public var statusTs: Double? = nil
    public var odometerKm: Double? = nil
    public var auxV: Double? = nil
    public var extTempC: Double? = nil
    public var intTempC: Double? = nil
    public var tyreFlBar: Double? = nil
    public var tyreFrBar: Double? = nil
    public var tyreRlBar: Double? = nil
    public var tyreRrBar: Double? = nil
    public var doorsOpen: Int? = nil
    public var windowsOpen: Int? = nil
    public var doorsOpenMask: Int? = nil
    public var windowsOpenMask: Int? = nil
    public var bonnetOpen: Int? = nil
    public var bootOpen: Int? = nil
    public var sunroofOpen: Int? = nil
    public var handbrake: Int? = nil
    public var engineOn: Int? = nil
    public var powerMode: Int? = nil
    public var speedKmh: Double? = nil
    public var journeyId: Int? = nil
    public var journeyDistanceKm: Double? = nil
    public var seatHeatLeft: Int? = nil
    public var seatHeatRight: Int? = nil
    public var steeringHeat: Int? = nil
    public var chargeCode: Int? = nil
    public var chargingVoltageV: Double? = nil
    public var chargingCurrentA: Double? = nil
    public var chargeAcVoltageV: Double? = nil
    public var chargeAcCurrentA: Double? = nil
    public var chargeRequestedCurrentA: Double? = nil
    public var chargeCurrentLimitA: Int? = nil
    public var batteryHeat: Int? = nil
    public var chargingDurationMin: Double? = nil
    public var mileageSinceChargeKm: Double? = nil
    public var energySinceChargeKwh: Double? = nil
    public var batteryCapacityKwh: Double? = nil
    public var fuelPct: Double? = nil
    public var fuelRangeKm: Double? = nil
    public var lat: Double? = nil
    public var lon: Double? = nil
    public var heading: Double? = nil

    public init(
        soc: Double? = nil,
        rangeKm: Double? = nil,
        locked: Int? = nil,
        climateOn: Int? = nil,
        charging: Bool? = nil,
        gunConnected: Bool? = nil,
        chargingPowerKw: Double? = nil,
        chargeRemainingMin: Double? = nil,
        targetSoc: Double? = nil,
        isDc: Bool = false
    ) {
        self.soc = soc
        self.rangeKm = rangeKm
        self.locked = locked
        self.climateOn = climateOn
        self.charging = charging
        self.gunConnected = gunConnected
        self.chargingPowerKw = chargingPowerKw
        self.chargeRemainingMin = chargeRemainingMin
        self.targetSoc = targetSoc
        self.isDc = isDc
    }
}

public enum MgtSaicError: LocalizedError {
    case authFailed(String)
    case rejected(String)
    case unconfirmed(String)
    case network(String)

    public var errorDescription: String? {
        switch self {
        case .authFailed(let msg),
             .rejected(let msg),
             .unconfirmed(let msg),
             .network(let msg):
            return msg
        }
    }
}

public final class MgtSaicClient: @unchecked Sendable {
    private let baseUri: String
    private let regionCode: String
    private let tenantId: String
    private let username: String
    private let password: String
    private let usernameIsEmail: Bool
    private let phoneCountryCode: String?
    public private(set) var token: String
    private let session: URLSession
    public var onTokenUpdated: ((String, Double) -> Void)?

    public init(config: BackgroundSessionConfig) {
        self.baseUri = config.baseUri.hasSuffix("/") ? config.baseUri : "\(config.baseUri)/"
        self.regionCode = config.regionCode
        self.tenantId = config.tenantId
        self.username = config.username
        self.password = config.ismartPassword
        self.usernameIsEmail = config.usernameIsEmail
        self.phoneCountryCode = config.phoneCountryCode
        self.token = config.ismartToken
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 18
        cfg.timeoutIntervalForResource = 22
        self.session = URLSession(configuration: cfg)
    }

    public init(
        baseUri: String,
        regionCode: String,
        tenantId: String,
        username: String,
        password: String,
        usernameIsEmail: Bool,
        phoneCountryCode: String? = nil,
        token: String = ""
    ) {
        self.baseUri = baseUri.hasSuffix("/") ? baseUri : "\(baseUri)/"
        self.regionCode = regionCode
        self.tenantId = tenantId
        self.username = username
        self.password = password
        self.usernameIsEmail = usernameIsEmail
        self.phoneCountryCode = phoneCountryCode
        self.token = token
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 18
        cfg.timeoutIntervalForResource = 22
        self.session = URLSession(configuration: cfg)
    }

    public func login() async throws {
        guard !username.isEmpty, !password.isEmpty else {
            throw MgtSaicError.authFailed("iSmart kimlik bilgileri eksik.")
        }
        let nowSec = Int(Date().timeIntervalSince1970)
        let deviceId = "simulator" + String(repeating: "*", count: 45) + "\(nowSec)###com.saicmotor.europecar"
        var form: [String: String] = [
            "grant_type": "password",
            "password": MgtSaicCrypto.sha1Hex(password),
            "scope": "all",
            "deviceId": deviceId,
            "deviceType": "0",
            "language": "EN",
        ]
        if usernameIsEmail {
            form["loginType"] = "2"
            form["username"] = username.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            let digits = username.filter(\.isNumber).drop(while: { $0 == "0" })
            guard digits.count >= 7, let rawCode = phoneCountryCode, !rawCode.isEmpty else {
                throw MgtSaicError.authFailed("Telefon numarası veya ülke kodu eksik.")
            }
            let codeDigits = rawCode.filter { $0.isNumber || $0 == "+" }
            form["loginType"] = "1"
            form["username"] = String(digits)
            form["countryCode"] = codeDigits.hasPrefix("+") ? codeDigits : "+\(codeDigits)"
        }

        let body = formEncode(form)
        let res = try await request(
            method: "POST",
            path: "/oauth/token",
            body: body,
            contentType: "application/x-www-form-urlencoded",
            useAuth: false,
            extraHeaders: ["Authorization": "Basic c3dvcmQ6c3dvcmRfc2VjcmV0"]
        )
        guard let data = res.json["data"] as? [String: Any],
              let accessToken = data["access_token"] as? String,
              !accessToken.isEmpty else {
            let msg = (res.json["message"] as? String) ?? "iSmart girişi reddedildi."
            throw MgtSaicError.authFailed(msg)
        }
        let expiresIn = (data["expires_in"] as? NSNumber)?.doubleValue ?? 86_400
        self.token = accessToken
        onTokenUpdated?(accessToken, Date().timeIntervalSince1970 * 1000.0 + max(60, expiresIn) * 1000.0)
    }

    public static func parseVehicleCapabilities(from item: [String: Any]) -> MgtVehicleCapabilities {
        func normalizeKey(_ raw: Any?) -> String {
            String(describing: raw ?? "").uppercased().filter { $0.isLetter || $0.isNumber }
        }
        var props: [String: String] = [:]
        if let list = item["vehicleModelConfiguration"] as? [[String: Any]] {
            for entry in list {
                let code = normalizeKey(entry["itemCode"] ?? entry["code"])
                let name = normalizeKey(entry["itemName"] ?? entry["name"])
                let valRaw = entry["itemValue"] ?? entry["value"]
                let valStr = valRaw.map { String(describing: $0).trimmingCharacters(in: .whitespacesAndNewlines).uppercased() } ?? ""
                if !code.isEmpty { props[code] = valStr }
                if !name.isEmpty && props[name] == nil { props[name] = valStr }
            }
        }
        if let rawJsonStr = item["modelConfigurationJsonStr"] as? String, !rawJsonStr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            for part in rawJsonStr.split(separator: ";") {
                var fields: [String: String] = [:]
                for pair in part.split(separator: ",") {
                    guard let colon = pair.firstIndex(of: ":") else { continue }
                    let k = pair[..<colon].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    let v = pair[pair.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
                    fields[k] = v
                }
                let valStr = (fields["value"] ?? "").uppercased()
                let code = normalizeKey(fields["code"])
                let name = normalizeKey(fields["name"])
                if !code.isEmpty && props[code] == nil { props[code] = valStr }
                if !name.isEmpty && props[name] == nil { props[name] = valStr }
            }
        }
        let series = (item["series"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let model = (item["modelName"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let isMg4 = series.hasPrefix("EH32") || model.contains("MG4")
        let s35 = props["S35"] ?? props["SUNROOF"]
        let window = props["WINDOW"]
        let heatedSeat = props["HEATEDSEAT"]
        let btype = props["BTYPE"]

        let sunroof: Bool?
        if s35 == "0" || (isMg4 && s35 != "1") { sunroof = false }
        else if s35 == "1" { sunroof = true }
        else { sunroof = nil }

        let remoteWindows: Bool?
        if isMg4 || window == "0000" { remoteWindows = false }
        else if let window, !window.isEmpty { remoteWindows = true }
        else { remoteWindows = nil }

        let frontHeatedSeats: Bool?
        if heatedSeat == "1" || heatedSeat == "2" { frontHeatedSeats = true }
        else if heatedSeat == "0" { frontHeatedSeats = false }
        else { frontHeatedSeats = nil }

        let targetSoc: Bool?
        if btype == "1" { targetSoc = true }
        else if btype == "0" { targetSoc = false }
        else { targetSoc = nil }

        let epbPrefixes = ["AH4EM", "MZS3E", "EC32", "EP2", "ZS EV"]
        let epb: Bool? = (isMg4 || epbPrefixes.contains(where: { series.hasPrefix($0) })) ? true : nil

        let keep = ["S35", "HEATEDSEAT", "BTYPE", "WINDOW", "S61", "T11", "BATTERY"]
        var rawConfig: [String: String] = [:]
        for k in keep {
            if let v = props[k] { rawConfig[k] = v }
        }
        return MgtVehicleCapabilities(
            sunroof: sunroof,
            remoteWindows: remoteWindows,
            frontHeatedSeats: frontHeatedSeats,
            rearHeatedSeats: isMg4 ? false : nil,
            targetSoc: targetSoc,
            epb: epb,
            rawConfig: rawConfig.isEmpty ? nil : rawConfig
        )
    }

    public func listVehicles() async throws -> [MgtSaicVehicleInfo] {
        try await withAuthRetry {
            let res = try await self.request(method: "GET", path: "/vehicle/list")
            let code = (res.json["code"] as? NSNumber)?.intValue ?? -1
            if code == 401 || code == 403 {
                throw MgtSaicError.authFailed("Oturum sona erdi.")
            }
            guard code == 0, let data = res.json["data"] as? [String: Any] else {
                throw MgtSaicError.network((res.json["message"] as? String) ?? "Araç listesi alınamadı.")
            }
            let list = data["vinList"] as? [[String: Any]] ?? []
            return list.compactMap { item in
                guard let vin = item["vin"] as? String, !vin.isEmpty else { return nil }
                return MgtSaicVehicleInfo(
                    vin: vin,
                    brandName: item["brandName"] as? String,
                    modelName: item["modelName"] as? String,
                    modelYear: item["modelYear"] as? String,
                    colorName: item["colorName"] as? String,
                    series: item["series"] as? String,
                    name: item["name"] as? String,
                    capabilities: Self.parseVehicleCapabilities(from: item)
                )
            }
        }
    }

    public func getChargingSettings(vin: String) async throws -> [String: Any] {
        try await withAuthRetry {
            let vinHash = MgtSaicCrypto.sha256Hex(vin)
            let payload: [String: Any] = [
                "onBdChrgTrgtSOCReq": 0,
                "altngChrgCrntReq": 0,
                "tboxV2XSpSOCReq": 0,
                "vin": vinHash,
            ]
            return try await self.postJsonWithEventId(path: "/vehicle/charging/setting", payload: payload)
        }
    }

    public func fetchStatusRaw(vin: String) async throws -> (status: [String: Any], source: String) {
        try await withAuthRetry {
            let vinHash = MgtSaicCrypto.sha256Hex(vin)
            do {
                let data = try await self.getWithEventId(
                    path: "/vehicle/status?vin=\(vinHash)&vehStatusReqType=2",
                    maxAttempts: 2
                )
                return (data, "live")
            } catch MgtSaicError.authFailed(let msg) {
                throw MgtSaicError.authFailed(msg)
            } catch {
                let data = try await self.getCached(
                    path: "/vehicle/status/cache?vin=\(vinHash)&vehStatusReqType=2"
                )
                return (data, "cached")
            }
        }
    }

    public func fetchStatusAndCharging(vin: String) async throws -> MgtSaicTelemetry {
        try await withAuthRetry {
            let vinHash = MgtSaicCrypto.sha256Hex(vin)
            let statusData: [String: Any]
            let source: String
            do {
                statusData = try await self.getWithEventId(
                    path: "/vehicle/status?vin=\(vinHash)&vehStatusReqType=2",
                    maxAttempts: 2
                )
                source = "live"
            } catch MgtSaicError.authFailed(let msg) {
                throw MgtSaicError.authFailed(msg)
            } catch {
                statusData = try await self.getCached(
                    path: "/vehicle/status/cache?vin=\(vinHash)&vehStatusReqType=2"
                )
                source = "cached"
            }
            let chargingData = (try? await self.getWithEventId(
                path: "/vehicle/charging/mgmtData?vin=\(vinHash)",
                maxAttempts: 2
            )) ?? [:]
            let decoded = Self.decodeTelemetry(status: statusData, charging: chargingData, source: source)
            return decoded
        }
    }

    public func executeCommand(
        vin: String,
        command: String,
        temperatureC: Int = 22,
        seatLeft: Int = 0,
        seatRight: Int = 0,
        steeringHeat: Int? = nil,
        targetSoc: Int = 80,
        currentLimitA: Int = 0,
        knownTargetSoc: Int? = nil,
        knownCurrentLimitA: Int? = nil
    ) async throws -> String {
        try await withAuthRetry {
            let vinHash = MgtSaicCrypto.sha256Hex(vin)
            switch command {
            case "lock":
                _ = try await self.sendControl(vinHash: vinHash, rvcReqType: "1", params: nil)
                return "Kilitleme komutu gönderildi."
            case "unlock":
                _ = try await self.sendControl(vinHash: vinHash, rvcReqType: "2", params: [
                    (4, [0]), (5, [0]), (6, [0]), (7, [3]), (0xff, [0, 0, 0, 0]),
                ])
                return "Kilit açma komutu gönderildi."
            case "tailgate":
                _ = try await self.sendControl(vinHash: vinHash, rvcReqType: "2", params: [
                    (4, [0]), (5, [0]), (6, [0]), (7, [2]), (0xff, [0, 0, 0, 0]),
                ])
                return "Bagaj kilidi açma komutu gönderildi."
            case "climate_on":
                let clamped = min(33, max(17, temperatureC))
                let tempIdx = UInt8(clamped - 14)
                _ = try await self.sendControl(vinHash: vinHash, rvcReqType: "6", params: [
                    (19, [2]), (20, [tempIdx]), (22, [1]), (0xff, [0, 0, 0, 0]),
                ])
                return "Klima açma komutu gönderildi (\(clamped) °C)."
            case "climate_off":
                _ = try await self.sendControl(vinHash: vinHash, rvcReqType: "6", params: [
                    (19, [0]), (20, [0]), (22, [0]), (0xff, [0, 0, 0, 0]),
                ])
                return "Klima kapatma komutu gönderildi."
            case "defrost":
                _ = try await self.sendControl(vinHash: vinHash, rvcReqType: "6", params: [
                    (19, [5]), (20, [8]), (22, [1]), (0xff, [0, 0, 0, 0]),
                ])
                return "Ön cam çözme komutu gönderildi."
            case "heated_seats":
                let l = UInt8(min(3, max(0, seatLeft)))
                let r = UInt8(min(3, max(0, seatRight)))
                _ = try await self.sendControl(vinHash: vinHash, rvcReqType: "5", params: [
                    (17, [l]), (18, [r]), (0xff, [0, 0, 0, 0]),
                ])
                return "Koltuk ısıtma gönderildi (sol \(l), sağ \(r))."
            case "heated_seats_rear":
                let l: UInt8 = seatLeft > 0 ? 3 : 0
                let r: UInt8 = seatRight > 0 ? 3 : 0
                _ = try await self.sendControl(vinHash: vinHash, rvcReqType: "5", params: [(25, [l])])
                _ = try await self.sendControl(vinHash: vinHash, rvcReqType: "5", params: [(26, [r])])
                return "Arka koltuk ısıtma komutu gönderildi."
            case "steering_wheel_heat":
                let on: UInt8 = (steeringHeat ?? seatLeft) > 0 ? 1 : 0
                _ = try await self.sendControl(vinHash: vinHash, rvcReqType: "8", params: [(24, [on])])
                return on == 1 ? "Direksiyon ısıtma açma komutu gönderildi." : "Direksiyon ısıtma kapatma komutu gönderildi."
            case "windows_close", "windows_ventilate", "windows_open":
                let action: UInt8 = command == "windows_close" ? 0 : (command == "windows_ventilate" ? 1 : 2)
                _ = try await self.sendControl(vinHash: vinHash, rvcReqType: "3", params: [
                    (8, [0]), (9, [1]), (10, [1]), (11, [1]), (12, [1]), (13, [action]),
                ])
                return command == "windows_close" ? "Camları kapatma komutu gönderildi." :
                    (command == "windows_ventilate" ? "Camları havalandırma komutu gönderildi." : "Camları açma komutu gönderildi.")
            case "find_car":
                _ = try await self.sendControl(vinHash: vinHash, rvcReqType: "0", params: [
                    (1, [1]), (2, [1]), (3, [1]), (0xff, [0, 0, 0, 0]),
                ])
                return "Korna ve far komutu gönderildi."
            case "charge_start", "charge_stop":
                let payload: [String: Any] = [
                    "chrgCtrlReq": command == "charge_stop" ? 2 : 1,
                    "tboxV2XReq": 0,
                    "tboxEleccLckCtrlReq": 0,
                    "vin": vinHash,
                ]
                _ = try await self.postJsonWithEventId(path: "/vehicle/charging/control", payload: payload)
                return command == "charge_start" ? "Şarj başlatma komutu gönderildi." : "Şarj durdurma komutu gönderildi."
            case "target_soc":
                let map: [Int: Int] = [40: 1, 50: 2, 60: 3, 70: 4, 80: 5, 90: 6, 100: 7]
                guard let code = map[targetSoc] else {
                    throw MgtSaicError.rejected("Hedef SOC 40–100 arasında 10'un katı olmalı.")
                }
                let ampMap: [Int: Int] = [6: 1, 8: 2, 16: 3, 0: 4]
                let currentCode = knownCurrentLimitA.flatMap { ampMap[$0] } ?? 0
                let payload: [String: Any] = [
                    "onBdChrgTrgtSOCReq": code,
                    "altngChrgCrntReq": currentCode,
                    "tboxV2XSpSOCReq": 0,
                    "vin": vinHash,
                ]
                _ = try await self.postJsonWithEventId(path: "/vehicle/charging/setting", payload: payload)
                return "Hedef şarj sınırı %\(targetSoc) olarak gönderildi."
            case "charge_current":
                let code: Int
                switch currentLimitA {
                case 6: code = 1
                case 8: code = 2
                case 16: code = 3
                case 0: code = 4
                default: throw MgtSaicError.rejected("Şarj akımı 6, 8, 16 A veya maksimum olmalı.")
                }
                let socMap: [Int: Int] = [40: 1, 50: 2, 60: 3, 70: 4, 80: 5, 90: 6, 100: 7]
                var targetCode = 0
                if let knownTargetSoc {
                    let rounded = Int((Double(knownTargetSoc) / 10.0).rounded()) * 10
                    targetCode = socMap[rounded] ?? 0
                }
                if targetCode == 0 {
                    if let cur = try? await self.getChargingSettings(vin: vin) {
                        let chrg = cur["chrgMgmtData"] as? [String: Any]
                        let rawCmd = Self.num(cur["bmsOnBdChrgTrgtSOCDspCmd"]) ?? Self.num(chrg?["bmsOnBdChrgTrgtSOCDspCmd"])
                        if let rawCmd {
                            let parsed = Int(rawCmd.rounded())
                            if parsed >= 1 && parsed <= 7 {
                                targetCode = parsed
                            }
                        }
                    }
                }
                let payload: [String: Any] = [
                    "onBdChrgTrgtSOCReq": targetCode,
                    "altngChrgCrntReq": code,
                    "tboxV2XSpSOCReq": 0,
                    "vin": vinHash,
                ]
                _ = try await self.postJsonWithEventId(path: "/vehicle/charging/setting", payload: payload)
                return "Şarj akımı \(currentLimitA == 0 ? "Maksimum" : "\(currentLimitA) A") olarak gönderildi."
            case "battery_heat_on", "battery_heat_off":
                let enable = command == "battery_heat_on"
                let payload: [String: Any] = [
                    "ptcHeatReq": enable ? 1 : 2,
                    "vin": vinHash,
                ]
                _ = try await self.postJsonWithEventId(path: "/vehicle/charging/ptcHeat", payload: payload)
                return enable ? "Pil ısıtma açma komutu gönderildi." : "Pil ısıtma kapatma komutu gönderildi."
            default:
                throw MgtSaicError.rejected("Desteklenmeyen komut: \(command)")
            }
        }
    }

    public static func isRateLimitError(_ error: Error) -> Bool {
        let lower = error.localizedDescription.lowercased()
        let requiresPhysicalReset = lower.contains("physical") || lower.contains("key reset") || lower.contains("fiziksel anahtar")
        if requiresPhysicalReset { return false }
        return lower.contains("429")
            || lower.contains("too frequent")
            || lower.contains("rate limit")
            || lower.contains("çok sık")
            || lower.contains("cok sik")
            || lower.contains("hız sınırı")
    }

    public static func friendlyErrorMessage(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Araç komutu gönderilemedi." }
        let lower = trimmed.lowercased()
        if lower.contains("physical") || lower.contains("key reset") {
            return "Güvenlik kilidi aktif: aracı fiziksel anahtarla kilitleyip açmanız gerekiyor."
        }
        if lower.contains("hazard") || lower.contains("dörtlü") {
            return "Dörtlü flaşörler açıkken uzaktan komut gönderilemez."
        }
        if lower.contains("powered on") || lower.contains("ignition") || lower.contains("driving") || lower.contains("araç açık") {
            return "Araç çalışır durumdayken bu komut gönderilemez."
        }
        if lower.contains("revoked") || lower.contains("unauthorized") || lower.contains("401") || lower.contains("403") {
            return "iSmart oturum yetkisi geçersiz. Ayarlar'dan yeniden giriş yapın."
        }
        if lower.contains("429") || lower.contains("too frequent") || lower.contains("rate limit") {
            return "iSmart istek sınırı aşıldı. 10 dakika sonra tekrar deneyin."
        }
        if lower.contains("not locked") || lower.contains("already locked") {
            return "Araç zaten istenen kilit durumunda."
        }
        if lower.contains("timeout") || lower.contains("timed out") || lower.contains("zaman aşımı") {
            return "Araç zamanında yanıt vermedi (uyku modunda veya kapsama dışında olabilir)."
        }
        if lower.contains("code 6") || lower.contains("maintenance") || lower.contains("bakım") {
            return "SAIC iSmart servisi şu an bakımda. Lütfen biraz sonra deneyin."
        }
        return trimmed
    }

    // MARK: - Internal helpers

    private func withAuthRetry<T>(_ block: () async throws -> T) async throws -> T {
        if token.isEmpty {
            try await login()
        }
        do {
            return try await block()
        } catch MgtSaicError.authFailed {
            try await login()
            return try await block()
        }
    }

    private func sendControl(
        vinHash: String,
        rvcReqType: String,
        params: [(Int, [UInt8])]?
    ) async throws -> [String: Any] {
        var payload: [String: Any] = [
            "rvcReqType": rvcReqType,
            "vin": vinHash,
        ]
        if let params {
            payload["rvcParams"] = params.map { pair -> [String: Any] in
                ["paramId": pair.0, "paramValue": Data(pair.1).base64EncodedString()]
            }
        } else {
            payload["rvcParams"] = NSNull()
        }
        return try await postJsonWithEventId(path: "/vehicle/control", payload: payload)
    }

    private func getCached(path: String) async throws -> [String: Any] {
        let res = try await request(method: "GET", path: path)
        let code = (res.json["code"] as? NSNumber)?.intValue ?? -1
        if code == 401 || code == 403 {
            throw MgtSaicError.authFailed("Oturum sona erdi.")
        }
        guard code == 0, let data = res.json["data"] as? [String: Any] else {
            throw MgtSaicError.network((res.json["message"] as? String) ?? "Önbellek okunamadı.")
        }
        return data
    }

    private func getWithEventId(path: String, maxAttempts: Int) async throws -> [String: Any] {
        var eventId: String? = nil
        for attempt in 0..<max(1, maxAttempts) {
            let res = try await request(method: "GET", path: path, eventId: eventId)
            let code = (res.json["code"] as? NSNumber)?.intValue ?? -1
            if code == 401 || code == 403 {
                throw MgtSaicError.authFailed("Oturum sona erdi.")
            }
            if code == 0, let data = res.json["data"] as? [String: Any] {
                return data
            }
            if let nextId = res.headers["event-id"], !nextId.isEmpty {
                eventId = nextId
                if attempt + 1 < maxAttempts {
                    try? await Task.sleep(nanoseconds: 2_200_000_000)
                }
                continue
            }
            throw MgtSaicError.network((res.json["message"] as? String) ?? "SAIC yanıt vermedi.")
        }
        throw MgtSaicError.network("Araç durumu zaman aşımına uğradı.")
    }

    private func postJsonWithEventId(path: String, payload: [String: Any]) async throws -> [String: Any] {
        let bodyData = try JSONSerialization.data(withJSONObject: payload, options: [])
        let bodyStr = String(data: bodyData, encoding: .utf8) ?? "{}"
        let first = try await request(method: "POST", path: path, body: bodyStr, eventId: "0")
        let firstCode = (first.json["code"] as? NSNumber)?.intValue ?? -1
        if firstCode == 401 || firstCode == 403 {
            throw MgtSaicError.authFailed("Oturum sona erdi.")
        }
        if firstCode == 0, let data = first.json["data"] as? [String: Any] {
            try assertAccepted(data)
            return data
        }
        guard let initialEventId = first.headers["event-id"], !initialEventId.isEmpty else {
            if firstCode == 0 { return [:] }
            throw MgtSaicError.rejected((first.json["message"] as? String) ?? "Komut reddedildi.")
        }

        var eventId = initialEventId
        let deadline = Date().timeIntervalSince1970 + 18.0
        while Date().timeIntervalSince1970 < deadline {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            let polled = try await request(method: "POST", path: path, body: bodyStr, eventId: eventId)
            let code = (polled.json["code"] as? NSNumber)?.intValue ?? -1
            let msg = (polled.json["message"] as? String) ?? ""
            if code == 401 || code == 403 {
                throw MgtSaicError.authFailed(msg.isEmpty ? "Oturum sona erdi." : msg)
            }
            if code == 2 || code == 3 || code == 7 || code == 429 {
                throw MgtSaicError.rejected(msg.isEmpty ? "Komut reddedildi (kod \(code))." : msg)
            }
            if code == 0, let data = polled.json["data"] as? [String: Any] {
                try assertAccepted(data)
                return data
            }
            if let nextId = polled.headers["event-id"], !nextId.isEmpty {
                eventId = nextId
            }
        }
        throw MgtSaicError.unconfirmed("Komut SAIC tarafından alındı; araç yanıtı bekleniyor.")
    }

    private func assertAccepted(_ data: [String: Any]) throws {
        if let failure = (data["failureType"] as? NSNumber)?.intValue, failure != 0 {
            throw MgtSaicError.rejected(
                "Araç komutu reddetti (failureType \(failure)). Araç yine de uygulamış olabilir; durumu birkaç dakika sonra kontrol et."
            )
        }
    }

    private func request(
        method: String,
        path: String,
        body: String? = nil,
        contentType: String? = nil,
        useAuth: Bool = true,
        eventId: String? = nil,
        extraHeaders: [String: String] = [:]
    ) async throws -> (json: [String: Any], headers: [String: String]) {
        let fullUrl = baseUri + (path.hasPrefix("/") ? String(path.dropFirst()) : path)
        guard let url = URL(string: fullUrl) else {
            throw MgtSaicError.network("Geçersiz SAIC adresi.")
        }
        let signed = MgtSaicCrypto.signRequest(
            url: fullUrl,
            baseUri: baseUri,
            region: regionCode,
            tenantId: tenantId,
            token: useAuth ? token : "",
            contentType: contentType,
            body: body
        )
        var req = URLRequest(url: url)
        req.httpMethod = method
        for (k, v) in signed.headers { req.setValue(v, forHTTPHeaderField: k) }
        for (k, v) in extraHeaders { req.setValue(v, forHTTPHeaderField: k) }
        if let eventId { req.setValue(eventId, forHTTPHeaderField: "event-id") }
        if method != "GET" {
            req.httpBody = signed.body.data(using: .utf8)
        }

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw MgtSaicError.network("SAIC sunucusuna ulaşılamadı.")
        }
        guard let http = response as? HTTPURLResponse else {
            throw MgtSaicError.network("Geçersiz sunucu yanıtı.")
        }
        var lowerHeaders: [String: String] = [:]
        for (k, v) in http.allHeaderFields {
            lowerHeaders[String(describing: k).lowercased()] = String(describing: v)
        }
        let rawBody = String(data: data, encoding: .utf8) ?? ""
        let plain = MgtSaicCrypto.decryptResponseBody(rawBody: rawBody, headers: lowerHeaders)
        if http.statusCode == 401 || http.statusCode == 403 {
            throw MgtSaicError.authFailed("Oturum sona erdi.")
        }
        let jsonData = plain.data(using: .utf8) ?? Data()
        let json = (try? JSONSerialization.jsonObject(with: jsonData)) as? [String: Any] ?? [:]
        return (json, lowerHeaders)
    }

    private func formEncode(_ params: [String: String]) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return params.map { key, value in
            let ek = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let ev = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(ek)=\(ev)"
        }.joined(separator: "&")
    }

    private static func num(_ value: Any?) -> Double? {
        if let n = value as? NSNumber {
            let d = n.doubleValue
            return d.isFinite ? d : nil
        }
        if let s = value as? String, let d = Double(s), d.isFinite {
            return d
        }
        return nil
    }

    private static func isNoValue(_ d: Double?) -> Bool {
        guard let d else { return true }
        return d == -128 || d == -1 || d == 255
    }

    /// Strict binary flag: returns `1` only for `1`, `0` only for `0`, and `nil`
    /// for sleeping/unknown sentinel codes (e.g. `2`, `3`, `15`, `255`, `-128`, `-1`).
    private static func strictFlag(_ d: Double?) -> Int? {
        guard let d, d.isFinite else { return nil }
        if d == 1 { return 1 }
        if d == 0 { return 0 }
        return nil
    }

    /// `remoteClimateStatus` uses `0` = off and `1...5` = active modes (`2` = AC, `5` = defrost).
    /// Rejects sleeping/invalid sentinels (`-128`, `-1`, `15`, `255`, etc.).
    private static func climateFlag(_ d: Double?) -> Int? {
        guard let d, d.isFinite, !isNoValue(d), d != 15 else { return nil }
        if d == 0 { return 0 }
        if d >= 1 && d <= 5 && d.rounded() == d { return 1 }
        return nil
    }

    private static func tempVal(_ d: Double?) -> Double? {
        guard let d, !isNoValue(d), d >= -60, d <= 100 else { return nil }
        return (d * 10.0).rounded() / 10.0
    }

    private static func tyreBar(_ d: Double?) -> Double? {
        guard let d, !isNoValue(d), d > 0 else { return nil }
        let bar = ((d * 0.04) * 100.0).rounded() / 100.0
        return bar <= 6.0 ? bar : nil
    }

    public static func isValidCoordinate(lat: Double?, lon: Double?) -> Bool {
        guard let lat, let lon, lat.isFinite, lon.isFinite else { return false }
        guard abs(lat) <= 90.0, abs(lon) <= 180.0 else { return false }
        if abs(lat) < 0.0001 && abs(lon) < 0.0001 { return false }
        return true
    }

    public static func decodeGps(from status: [String: Any]) -> (lat: Double?, lon: Double?, speedKmh: Double?, heading: Double?) {
        let gps = status["gpsPosition"] as? [String: Any]
        let way = gps?["wayPoint"] as? [String: Any]
        let pos = way?["position"] as? [String: Any]
        let rawLat = num(pos?["latitude"]).map { $0 / 1_000_000.0 }
        let rawLon = num(pos?["longitude"]).map { $0 / 1_000_000.0 }
        let valid = isValidCoordinate(lat: rawLat, lon: rawLon)
        let speed: Double? = {
            guard let raw = num(way?["speed"]), raw >= 0, raw <= 3000 else { return nil }
            return raw.rounded() / 10.0
        }()
        let heading: Double? = {
            guard let raw = num(way?["heading"]), raw >= 0, raw <= 360 else { return nil }
            return raw
        }()
        return (valid ? rawLat : nil, valid ? rawLon : nil, speed, heading)
    }

    private static func decodeTelemetry(status: [String: Any], charging: [String: Any], source: String = "live") -> MgtSaicTelemetry {
        let basic = status["basicVehicleStatus"] as? [String: Any]
        let chrg = charging["chrgMgmtData"] as? [String: Any]
        let rvs = charging["rvsChargeStatus"] as? [String: Any]

        var soc: Double?
        if let raw = num(chrg?["bmsPackSOCDsp"]), raw >= 0, raw < 1010 {
            soc = min(100.0, (raw * 0.1 * 10).rounded() / 10)
        } else if let raw = num(basic?["extendedData1"]), raw != -128, raw != -1, raw >= 0, raw <= 100 {
            soc = raw
        }

        let socCap = soc.map { $0 * 8.0 + 100.0 }
        func isPlausibleRange(_ km: Double) -> Bool {
            km > 0 && km <= 1000 && (socCap == nil || km <= socCap!)
        }
        var rangeKm: Double?
        let scaledRangeCandidates: [Double?] = [
            num(rvs?["fuelRangeElec"]),
            num(basic?["fuelRangeElec"]),
        ]
        for raw in scaledRangeCandidates {
            if let raw, raw > 0, raw != 65535 {
                let km = (raw * 0.1 * 10).rounded() / 10
                if isPlausibleRange(km) { rangeKm = km; break }
            }
        }
        if rangeKm == nil, let imcu = num(chrg?["imcuVehElecRng"]), imcu > 0, imcu != 65535, isPlausibleRange(imcu) {
            rangeKm = imcu
        }
        if rangeKm == nil, let decoded = num(basic?["vehElecRngDsp"]), decoded > 0, decoded != 65535 {
            let km = (decoded * 0.1 * 10).rounded() / 10
            if isPlausibleRange(km) { rangeKm = km }
        }
        if rangeKm == nil {
            for raw in scaledRangeCandidates {
                if let raw, raw > 0, raw != 65535 {
                    rangeKm = (raw * 0.1 * 10).rounded() / 10
                    break
                }
            }
        }

        let locked = strictFlag(num(basic?["lockStatus"]))
        let climateOn = climateFlag(num(basic?["remoteClimateStatus"]))

        let rawChargeState = num(chrg?["bmsChrgSts"])
        let effectiveChargeState: Double? = (rawChargeState == nil || rawChargeState == -128)
            ? num(basic?["extendedData2"])
            : rawChargeState
        let chargeCodeInt = effectiveChargeState.map { Int($0.rounded()) }
        let isCharging: Bool?
        let isDc = chargeCodeInt == 10 || chargeCodeInt == 11 || chargeCodeInt == 12
        if let code = chargeCodeInt, code != -128 {
            isCharging = code == 1 || code == 3 || code == 10 || code == 12
        } else {
            isCharging = nil
        }

        let gunConnected: Bool? = strictFlag(num(rvs?["chargingGunState"])).map { $0 == 1 }

        var voltageV: Double?
        var currentA: Double?
        var powerKw: Double?
        if let rawV = num(chrg?["bmsPackVol"]), rawV > 0, rawV < 4000,
           let rawI = num(chrg?["bmsPackCrnt"]), rawI > 0, rawI < 65000 {
            let v = (rawV * 0.25 * 10).rounded() / 10
            let amps = ((1000.0 - rawI * 0.05) * 10).rounded() / 10
            if abs(amps) <= 700 {
                voltageV = v
                currentA = amps
                powerKw = ((v * amps / 1000.0) * 1000).rounded() / 1000
            }
        }

        var remainingMin: Double?
        if let raw = num(chrg?["chrgngRmnngTime"]), raw > 0, raw < 1023 {
            remainingMin = raw
        }

        var targetSoc: Double?
        if let raw = num(chrg?["bmsOnBdChrgTrgtSOCDspCmd"]) {
            let code = Int(raw.rounded())
            if code >= 1 && code <= 7 {
                targetSoc = Double(30 + code * 10)
            }
        }

        var out = MgtSaicTelemetry(
            soc: soc,
            rangeKm: rangeKm,
            locked: locked,
            climateOn: climateOn,
            charging: isCharging,
            gunConnected: gunConnected,
            chargingPowerKw: powerKw,
            chargeRemainingMin: remainingMin,
            targetSoc: targetSoc,
            isDc: isDc
        )

        out.source = source
        out.statusTs = num(status["statusTime"])
        out.chargeCode = (chargeCodeInt == -128) ? nil : chargeCodeInt
        out.chargingVoltageV = voltageV
        out.chargingCurrentA = currentA

        if let rawMileage = num(basic?["mileage"]), rawMileage > 0, rawMileage != 65535 {
            out.odometerKm = (rawMileage * 0.1 * 10).rounded() / 10
        } else if let rawRvs = num(rvs?["mileage"]), rawRvs > 0 {
            out.odometerKm = (rawRvs * 0.1 * 10).rounded() / 10
        }
        if let rawV = num(basic?["batteryVoltage"]), rawV > 0, !isNoValue(rawV) {
            let v = (rawV * 0.1 * 10).rounded() / 10
            if v >= 5 && v <= 20 { out.auxV = v }
        }
        out.extTempC = tempVal(num(basic?["exteriorTemperature"]))
        out.intTempC = tempVal(num(basic?["interiorTemperature"]))
        out.tyreFlBar = tyreBar(num(basic?["frontLeftTyrePressure"]))
        out.tyreFrBar = tyreBar(num(basic?["frontRightTyrePressure"]))
        out.tyreRlBar = tyreBar(num(basic?["rearLeftTyrePressure"]))
        out.tyreRrBar = tyreBar(num(basic?["rearRightTyrePressure"]))

        let doors: [(Int, Int?)] = [
            (1, strictFlag(num(basic?["driverDoor"]))),
            (2, strictFlag(num(basic?["passengerDoor"]))),
            (4, strictFlag(num(basic?["rearLeftDoor"]))),
            (8, strictFlag(num(basic?["rearRightDoor"]))),
        ]
        let knownDoors = doors.compactMap { bit, val in val.map { (bit, $0) } }
        if !knownDoors.isEmpty {
            out.doorsOpen = knownDoors.filter { $0.1 == 1 }.count
            out.doorsOpenMask = knownDoors.reduce(0) { $0 | ($1.1 == 1 ? $1.0 : 0) }
        }
        let windows: [(Int, Int?)] = [
            (1, strictFlag(num(basic?["driverWindow"]))),
            (2, strictFlag(num(basic?["passengerWindow"]))),
            (4, strictFlag(num(basic?["rearLeftWindow"]))),
            (8, strictFlag(num(basic?["rearRightWindow"]))),
        ]
        let knownWins = windows.compactMap { bit, val in val.map { (bit, $0) } }
        if !knownWins.isEmpty {
            out.windowsOpen = knownWins.filter { $0.1 == 1 }.count
            out.windowsOpenMask = knownWins.reduce(0) { $0 | ($1.1 == 1 ? $1.0 : 0) }
        }
        out.bonnetOpen = strictFlag(num(basic?["bonnetStatus"]))
        out.bootOpen = strictFlag(num(basic?["bootStatus"]))
        out.sunroofOpen = strictFlag(num(basic?["sunroofStatus"]))
        out.handbrake = strictFlag(num(basic?["handBrake"]))
        out.engineOn = strictFlag(num(basic?["engineStatus"]))
        out.powerMode = num(basic?["powerMode"]).flatMap { isNoValue($0) ? nil : Int($0.rounded()) }

        let seatL = num(basic?["frontLeftSeatHeatLevel"]).flatMap { (!isNoValue($0) && $0 >= 0 && $0 <= 3) ? Int($0.rounded()) : nil }
        let seatR = num(basic?["frontRightSeatHeatLevel"]).flatMap { (!isNoValue($0) && $0 >= 0 && $0 <= 3) ? Int($0.rounded()) : nil }
        out.seatHeatLeft = seatL
        out.seatHeatRight = seatR
        out.steeringHeat = strictFlag(num(basic?["steeringHeatLevel"]))

        if source == "cached" {
            if out.doorsOpen != 0 {
                out.doorsOpen = nil
                out.doorsOpenMask = nil
            }
            if out.windowsOpen != 0 {
                out.windowsOpen = nil
                out.windowsOpenMask = nil
            }
            if out.bonnetOpen != 0 { out.bonnetOpen = nil }
            if out.bootOpen != 0 { out.bootOpen = nil }
            if out.sunroofOpen != 0 { out.sunroofOpen = nil }
            out.handbrake = nil
        }

        if let rawAcV = num(chrg?["onBdChrgrAltrCrntInptVol"]), rawAcV > 0 {
            let v = (rawAcV * 2.0 * 10).rounded() / 10
            if v > 0 && v < 400 { out.chargeAcVoltageV = v }
        }
        if let rawAcI = num(chrg?["onBdChrgrAltrCrntInptCrnt"]), rawAcI > 0 {
            let a = (rawAcI * 0.2 * 10).rounded() / 10
            if a > 0 && a < 200 { out.chargeAcCurrentA = a }
        }
        if let reqI = num(chrg?["bmsChrgOtptCrntReq"]), reqI > 0, reqI < 1023 {
            out.chargeRequestedCurrentA = (reqI * (isDc ? 0.5 : 0.1) * 10).rounded() / 10
        }
        if let lim = num(chrg?["bmsAltngChrgCrntDspCmd"]), !isNoValue(lim) {
            switch Int(lim.rounded()) {
            case 1: out.chargeCurrentLimitA = 6
            case 2: out.chargeCurrentLimitA = 8
            case 3: out.chargeCurrentLimitA = 16
            case 4: out.chargeCurrentLimitA = 0
            default: break
            }
        }
        if let heat = num(chrg?["bmsPTCHeatReqDspCmd"]) {
            if heat == 1 { out.batteryHeat = 1 }
            else if heat == 2 { out.batteryHeat = 0 }
        }
        if let dur = num(rvs?["chargingDuration"]), dur >= 0 {
            let m = (dur / 60.0).rounded()
            if m <= 10_080 { out.chargingDurationMin = m }
        }
        if let ms = num(rvs?["mileageSinceLastCharge"]), ms >= 0 {
            let km = (ms * 0.1 * 10).rounded() / 10
            if km <= 5000 { out.mileageSinceChargeKm = km }
        }
        if let pw = num(rvs?["powerUsageSinceLastCharge"]), pw >= 0 {
            out.energySinceChargeKwh = (pw * 0.1 * 100).rounded() / 100
        }
        if let cap = num(rvs?["totalBatteryCapacity"]), cap >= 100, cap <= 1500 {
            out.batteryCapacityKwh = cap.rounded() / 10.0
        }
        if let jid = num(basic?["currentJourneyId"]), jid > 0 {
            out.journeyId = Int(jid.rounded())
        }
        if let jdist = num(basic?["currentJourneyDistance"]), jdist >= 0, jdist < 100_000 {
            out.journeyDistanceKm = jdist.rounded() / 10.0
        }

        let gps = decodeGps(from: status)
        out.lat = gps.lat
        out.lon = gps.lon
        out.speedKmh = gps.speedKmh
        out.heading = gps.heading
        return out
    }
}
