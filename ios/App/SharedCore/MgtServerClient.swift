import Foundation

public struct MgtServerAuthResponse: Sendable {
    public var pending: Bool
    public var token: String?
    public var email: String
    public var userId: String?
    public var isAdmin: Bool
    public var frozen: Bool
}

public final class MgtServerClient: @unchecked Sendable {
    public static let defaultServerUrl = "https://mgtakip.online"

    private let serverUrl: String
    private let token: String
    private let session: URLSession

    public init(serverUrl: String = MgtServerClient.defaultServerUrl, token: String = "") {
        let trimmed = serverUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        self.serverUrl = trimmed.isEmpty ? Self.defaultServerUrl : trimmed
        self.token = token
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 18
        cfg.timeoutIntervalForResource = 25
        self.session = URLSession(configuration: cfg)
    }

    public func login(email: String, password: String) async throws -> MgtServerAuthResponse {
        guard let url = URL(string: "\(serverUrl)/api/mobile/login") else {
            throw MgtSaicError.network("Geçersiz sunucu adresi.")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "email": email,
            "password": password,
            "name": "MG Takip iOS",
        ])

        let (data, response) = try await session.data(for: req)
        let http = response as? HTTPURLResponse
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if let status = http?.statusCode, status >= 200 && status < 300, (json["ok"] as? Bool) == true,
           let tok = json["token"] as? String, !tok.isEmpty {
            return MgtServerAuthResponse(
                pending: false,
                token: tok,
                email: (json["email"] as? String) ?? email,
                userId: json["userId"] as? String,
                isAdmin: (json["isAdmin"] as? Bool) ?? false,
                frozen: (json["frozen"] as? Bool) ?? false
            )
        }
        let code = (json["error"] as? String) ?? ""
        switch code {
        case "invalid_credentials": throw MgtSaicError.authFailed("E-posta veya şifre hatalı.")
        case "pending_approval": throw MgtSaicError.authFailed("Hesabınız yönetici onayı bekliyor.")
        case "too_many_attempts": throw MgtSaicError.rejected("Çok fazla deneme yapıldı. Biraz bekleyin.")
        default: throw MgtSaicError.authFailed((json["message"] as? String) ?? "Giriş yapılamadı.")
        }
    }

    public func register(email: String, password: String, confirm: String) async throws -> MgtServerAuthResponse {
        guard let url = URL(string: "\(serverUrl)/api/mobile/register") else {
            throw MgtSaicError.network("Geçersiz sunucu adresi.")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "email": email,
            "password": password,
            "confirm": confirm,
            "name": "MG Takip iOS",
        ])

        let (data, response) = try await session.data(for: req)
        let http = response as? HTTPURLResponse
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if let status = http?.statusCode, status >= 200 && status < 300, (json["ok"] as? Bool) == true {
            return MgtServerAuthResponse(
                pending: (json["pending"] as? Bool) ?? false,
                token: json["token"] as? String,
                email: (json["email"] as? String) ?? email,
                userId: json["userId"] as? String,
                isAdmin: (json["isAdmin"] as? Bool) ?? false,
                frozen: (json["frozen"] as? Bool) ?? false
            )
        }
        let code = (json["error"] as? String) ?? ""
        switch code {
        case "registration_closed": throw MgtSaicError.rejected("Yeni kayıtlar şu an kapalı.")
        case "password_mismatch": throw MgtSaicError.rejected("Şifreler eşleşmiyor.")
        default: throw MgtSaicError.rejected((json["message"] as? String) ?? "Kayıt yapılamadı.")
        }
    }

    public func syncRaw(since cursor: String? = nil) async throws -> [String: Any] {
        guard !serverUrl.isEmpty, !token.isEmpty else {
            throw MgtSaicError.authFailed("Sunucu oturumu yok.")
        }
        var comps = URLComponents(string: "\(serverUrl)/api/mobile/sync")
        if let cursor, !cursor.isEmpty {
            comps?.queryItems = [URLQueryItem(name: "since", value: cursor)]
        }
        guard let url = comps?.url else {
            throw MgtSaicError.network("Geçersiz senkron adresi.")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw MgtSaicError.network("Sunucuya ulaşılamadı.")
        }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if http.statusCode == 401 {
            throw MgtSaicError.authFailed("Sunucu oturumu geçersiz.")
        }
        if http.statusCode == 403, (json["frozen"] as? Bool) == true {
            throw MgtSaicError.rejected("Abonelik süresi doldu.")
        }
        guard http.statusCode >= 200 && http.statusCode < 300, (json["ok"] as? Bool) == true else {
            throw MgtSaicError.network((json["message"] as? String) ?? "Sunucu senkronizasyonu başarısız.")
        }
        return json
    }

    public func callAction(action: String, payload: [String: String]) async throws -> String {
        guard !serverUrl.isEmpty, !token.isEmpty,
              let url = URL(string: "\(serverUrl)/api/mobile/action") else {
            throw MgtSaicError.authFailed("Sunucu oturumu bulunamadı.")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "action": action,
            "payload": payload,
        ])

        let (data, response) = try await session.data(for: req)
        let http = response as? HTTPURLResponse
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if let status = http?.statusCode, status >= 200 && status < 300, (json["ok"] as? Bool) == true {
            return (json["message"] as? String) ?? "İşlem tamamlandı."
        }
        throw MgtSaicError.rejected((json["message"] as? String) ?? (json["error"] as? String) ?? "İşlem yapılamadı.")
    }

    public func sendCommand(vin: String, command: String, extra: [String: String] = [:]) async throws -> String {
        var payload = extra
        payload["vin"] = vin
        payload["command"] = command
        payload["inline"] = "1"
        payload["back"] = "/"
        return try await callAction(action: "command", payload: payload)
    }

    public func syncLatestSnapshot() async throws -> MgtSaicTelemetry? {
        guard !serverUrl.isEmpty, !token.isEmpty,
              let url = URL(string: "\(serverUrl)/api/mobile/sync") else {
            return nil
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, http.statusCode >= 200 && http.statusCode < 300,
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              (json["ok"] as? Bool) == true,
              let samples = json["samples"] as? [[String: Any]],
              let latest = samples.max(by: { (($0["ts"] as? NSNumber)?.doubleValue ?? 0) < (($1["ts"] as? NSNumber)?.doubleValue ?? 0) }) else {
            return nil
        }

        let chargeCode = (latest["chargeCode"] as? NSNumber)?.intValue ?? 0
        var telemetry = MgtSaicTelemetry(
            soc: (latest["soc"] as? NSNumber)?.doubleValue,
            rangeKm: (latest["rangeKm"] as? NSNumber)?.doubleValue,
            locked: (latest["locked"] as? NSNumber)?.intValue,
            climateOn: (latest["climateOn"] as? NSNumber)?.intValue,
            charging: ((latest["charging"] as? NSNumber)?.intValue ?? 0) == 1,
            gunConnected: ((latest["gunConnected"] as? NSNumber)?.intValue ?? 0) == 1,
            chargingPowerKw: (latest["chargingPowerKw"] as? NSNumber)?.doubleValue,
            chargeRemainingMin: (latest["chargeRemainingMin"] as? NSNumber)?.doubleValue,
            targetSoc: (latest["targetSoc"] as? NSNumber)?.doubleValue,
            isDc: chargeCode == 10 || chargeCode == 11 || chargeCode == 12
        )
        telemetry.lat = (latest["lat"] as? NSNumber)?.doubleValue
        telemetry.lon = (latest["lon"] as? NSNumber)?.doubleValue
        return telemetry
    }
}
