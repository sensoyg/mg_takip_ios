import Foundation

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
    private var token: String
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

    public func fetchStatusAndCharging(vin: String) async throws -> MgtSaicTelemetry {
        try await withAuthRetry {
            let vinHash = MgtSaicCrypto.sha256Hex(vin)
            let statusData: [String: Any]
            do {
                statusData = try await self.getWithEventId(
                    path: "/vehicle/status?vin=\(vinHash)&vehStatusReqType=2",
                    maxAttempts: 2
                )
            } catch MgtSaicError.authFailed(let msg) {
                throw MgtSaicError.authFailed(msg)
            } catch {
                statusData = try await self.getCached(
                    path: "/vehicle/status/cache?vin=\(vinHash)&vehStatusReqType=2"
                )
            }
            let chargingData = (try? await self.getWithEventId(
                path: "/vehicle/charging/mgmtData?vin=\(vinHash)",
                maxAttempts: 2
            )) ?? [:]
            return Self.decodeTelemetry(status: statusData, charging: chargingData)
        }
    }

    public func executeCommand(vin: String, command: String, temperatureC: Int = 22) async throws -> String {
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
                _ = try await self.sendControl(vinHash: vinHash, rvcReqType: "5", params: [
                    (17, [3]), (18, [3]), (0xff, [0, 0, 0, 0]),
                ])
                return "Koltuk ısıtma açma komutu gönderildi."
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
            default:
                throw MgtSaicError.rejected("Desteklenmeyen komut: \(command)")
            }
        }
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

    private static func decodeTelemetry(status: [String: Any], charging: [String: Any]) -> MgtSaicTelemetry {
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

        var locked: Int?
        if let raw = num(basic?["lockStatus"]), raw != -128 {
            locked = raw > 0 ? 1 : 0
        }
        var climateOn: Int?
        if let raw = num(basic?["remoteClimateStatus"]), raw != -128 {
            climateOn = raw > 0 ? 1 : 0
        }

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

        var gunConnected: Bool?
        if let gun = num(rvs?["chargingGunState"]) {
            gunConnected = gun > 0
        }

        var powerKw: Double?
        if let rawV = num(chrg?["bmsPackVol"]), rawV > 0, rawV < 4000,
           let rawI = num(chrg?["bmsPackCrnt"]), rawI > 0, rawI < 65000 {
            let v = (rawV * 0.25 * 10).rounded() / 10
            let amps = ((1000.0 - rawI * 0.05) * 10).rounded() / 10
            if abs(amps) <= 700 {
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

        return MgtSaicTelemetry(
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
    }
}
