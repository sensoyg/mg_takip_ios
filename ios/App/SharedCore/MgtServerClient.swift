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

    public var baseUrl: String { serverUrl }

    /// Normalizes user-supplied server URLs: trims whitespace, prepends `https://` when omitted,
    /// rejects non-http/https schemes or missing hosts, and strips trailing slashes/query/fragment.
    public static func normalizeServerUrl(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace) else { return nil }
        let candidate = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard var comps = URLComponents(string: candidate),
              let scheme = comps.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = comps.host,
              !host.isEmpty else {
            return nil
        }
        comps.scheme = scheme
        comps.query = nil
        comps.fragment = nil
        var path = comps.path
        while path.hasSuffix("/") {
            path.removeLast()
        }
        comps.path = path
        guard let url = comps.url else { return nil }
        var normalized = url.absoluteString
        while normalized.hasSuffix("/") {
            normalized.removeLast()
        }
        return normalized
    }

    public static func isValidServerUrl(_ raw: String) -> Bool {
        normalizeServerUrl(raw) != nil
    }

    public init(serverUrl: String = MgtServerClient.defaultServerUrl, token: String = "") {
        let trimmed = serverUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            self.serverUrl = Self.defaultServerUrl
        } else {
            self.serverUrl = Self.normalizeServerUrl(trimmed) ?? ""
        }
        self.token = token
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 18
        cfg.timeoutIntervalForResource = 25
        self.session = URLSession(configuration: cfg)
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    public func login(email: String, password: String) async throws -> MgtServerAuthResponse {
        guard !serverUrl.isEmpty, let url = URL(string: "\(serverUrl)/api/mobile/login") else {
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
        guard !serverUrl.isEmpty, let url = URL(string: "\(serverUrl)/api/mobile/register") else {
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
        var items = [URLQueryItem(name: "order", value: "revision")]
        if let cursor, !cursor.isEmpty {
            items.append(URLQueryItem(name: "since", value: cursor))
        }
        comps?.queryItems = items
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

    public func callActionDetailed(action: String, payload: [String: String]) async throws -> MgtServerActionResponse {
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

        let transport: URLSession
        if action == "refresh" {
            let config = session.configuration
            config.timeoutIntervalForRequest = 50
            config.timeoutIntervalForResource = 60
            transport = URLSession(configuration: config)
        } else {
            transport = session
        }
        defer { if transport !== session { transport.finishTasksAndInvalidate() } }
        let (data, response) = try await transport.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw MgtSaicError.network("Geçersiz sunucu yanıtı.")
        }
        let fallbackError = extractServerError(from: data)
        if http.statusCode == 401 {
            throw MgtSaicError.authFailed(fallbackError ?? "Sunucu oturumu geçersiz.")
        }

        let decoded = try? JSONDecoder().decode(MgtServerActionResponse.self, from: data)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let isExplicitReject = http.statusCode == 409
            || decoded?.rejected == true
            || (json["rejected"] as? Bool) == true
            || decoded?.error == "rejected_by_vehicle"
            || (json["error"] as? String) == "rejected_by_vehicle"

        if isExplicitReject {
            let rejectMsg = decoded?.message
                ?? (json["message"] as? String)
                ?? fallbackError
                ?? decoded?.reason
                ?? (json["reason"] as? String)
                ?? "Komut araç tarafından reddedildi."
            return MgtServerActionResponse(
                ok: false,
                via: decoded?.via ?? (json["via"] as? String),
                verified: decoded?.verified ?? (json["verified"] as? Bool),
                rejected: true,
                reason: decoded?.reason ?? (json["reason"] as? String),
                error: decoded?.error ?? (json["error"] as? String) ?? "rejected_by_vehicle",
                message: rejectMsg,
                fallbackReason: decoded?.fallbackReason ?? (json["fallbackReason"] as? String),
                verifyDelaysSec: decoded?.verifyDelaysSec,
                requestId: decoded?.requestId ?? (json["requestId"] as? String),
                liveState: decoded?.liveState
            )
        }

        if (200..<300).contains(http.statusCode),
           (decoded?.ok == true || (json["ok"] as? Bool) == true) {
            if let decoded {
                return decoded
            }
            return MgtServerActionResponse(
                ok: true,
                via: json["via"] as? String,
                verified: json["verified"] as? Bool,
                rejected: false,
                reason: json["reason"] as? String,
                error: json["error"] as? String,
                message: (json["message"] as? String) ?? "İşlem tamamlandı.",
                fallbackReason: json["fallbackReason"] as? String,
                verifyDelaysSec: (json["verifyDelaysSec"] as? [NSNumber])?.map(\.doubleValue),
                requestId: json["requestId"] as? String,
                liveState: nil
            )
        }

        throw MgtSaicError.rejected(
            decoded?.message
                ?? fallbackError
                ?? (json["error"] as? String)
                ?? "İşlem yapılamadı."
        )
    }

    public func callAction(action: String, payload: [String: String]) async throws -> String {
        let res = try await callActionDetailed(action: action, payload: payload)
        guard res.ok else {
            throw MgtSaicError.rejected(res.message ?? res.reason ?? res.error ?? "İşlem yapılamadı.")
        }
        return res.message ?? "İşlem tamamlandı."
    }

    public func sendCommandDetailed(vin: String, command: String, extra: [String: String] = [:]) async throws -> MgtServerActionResponse {
        var payload = extra
        payload["vin"] = vin
        payload["command"] = command
        payload["inline"] = "1"
        payload["back"] = "/"
        return try await callActionDetailed(action: "command", payload: payload)
    }

    public func sendCommand(vin: String, command: String, extra: [String: String] = [:]) async throws -> String {
        let res = try await sendCommandDetailed(vin: vin, command: command, extra: extra)
        guard res.ok else {
            throw MgtSaicError.rejected(res.message ?? res.reason ?? res.error ?? "İşlem yapılamadı.")
        }
        return res.message ?? "İşlem tamamlandı."
    }

    /// Builds `/api/v1/live/ws` URL using `ws`/`wss` scheme without putting tokens in the query string.
    public func makeLiveWebSocketURL(vin: String? = nil) -> URL? {
        guard !serverUrl.isEmpty,
              var comps = URLComponents(string: "\(serverUrl)/api/v1/live/ws"),
              let scheme = comps.scheme?.lowercased() else {
            return nil
        }
        switch scheme {
        case "https": comps.scheme = "wss"
        case "http": comps.scheme = "ws"
        default: return nil
        }
        if let vin = vin?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(), !vin.isEmpty {
            comps.queryItems = [URLQueryItem(name: "vin", value: vin)]
        }
        return comps.url
    }

    public func syncLatestSnapshot(vin: String? = nil) async throws -> MgtSaicTelemetry? {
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
              let samples = json["samples"] as? [[String: Any]] else {
            return nil
        }
        let targetVin = vin?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
        let scoped: [[String: Any]]
        if !targetVin.isEmpty {
            let matching = samples.filter { (($0["vin"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? "") == targetVin }
            scoped = matching
        } else {
            scoped = samples
        }
        guard let latest = scoped.max(by: { (($0["ts"] as? NSNumber)?.doubleValue ?? 0) < (($1["ts"] as? NSNumber)?.doubleValue ?? 0) }) else {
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
        telemetry.statusTs = (latest["ts"] as? NSNumber)?.doubleValue
        telemetry.lat = (latest["lat"] as? NSNumber)?.doubleValue
        telemetry.lon = (latest["lon"] as? NSNumber)?.doubleValue
        return telemetry
    }

    // MARK: - Self-Hosted Dashboard & Telemetry API (/api/v1/*)

    public func fetchOverview(vin: String? = nil) async throws -> MgtServerOverview {
        var items: [URLQueryItem] = []
        if let vin, !vin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(URLQueryItem(name: "vin", value: vin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()))
        }
        return try await sendAuthorizedJSON(
            method: "GET",
            path: "/api/v1/overview",
            queryItems: items,
            as: MgtServerOverview.self
        )
    }

    public func fetchOverviewQuick(vin: String? = nil, timeoutSeconds: TimeInterval = 8) async throws -> MgtServerOverview {
        guard !serverUrl.isEmpty else {
            throw MgtSaicError.network("Geçersiz sunucu adresi.")
        }
        guard !token.isEmpty else {
            throw MgtSaicError.authFailed("Sunucu oturumu yok.")
        }
        var items: [URLQueryItem] = []
        if let vin, !vin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(URLQueryItem(name: "vin", value: vin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()))
        }
        let url = try makeURL(path: "/api/v1/overview", queryItems: items)
        var req = URLRequest(url: url, timeoutInterval: timeoutSeconds)
        req.httpMethod = "GET"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeoutSeconds
        cfg.timeoutIntervalForResource = max(timeoutSeconds + 2, 10)
        let quickSession = URLSession(configuration: cfg)
        defer { quickSession.finishTasksAndInvalidate() }

        let (data, response) = try await quickSession.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw MgtSaicError.network("Geçersiz sunucu yanıtı.")
        }
        if http.statusCode == 401 {
            throw MgtSaicError.authFailed("Sunucu oturumu geçersiz.")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw MgtSaicError.network(extractServerError(from: data) ?? "Sunucu hatası (\(http.statusCode)).")
        }
        return try JSONDecoder().decode(MgtServerOverview.self, from: data)
    }

    public func fetchWidgetSummary(vin: String? = nil, timeoutSeconds: TimeInterval = 10) async throws -> MgtServerWidgetSummary {
        guard !serverUrl.isEmpty else {
            throw MgtSaicError.network("Geçersiz sunucu adresi.")
        }
        guard !token.isEmpty else {
            throw MgtSaicError.authFailed("Sunucu oturumu yok.")
        }
        var items: [URLQueryItem] = []
        if let vin, !vin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(URLQueryItem(name: "vin", value: vin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()))
        }
        let url = try makeURL(path: "/api/v1/widget", queryItems: items)
        var req = URLRequest(url: url, timeoutInterval: timeoutSeconds)
        req.httpMethod = "GET"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeoutSeconds
        cfg.timeoutIntervalForResource = max(timeoutSeconds + 2, 12)
        let quickSession = URLSession(configuration: cfg)
        defer { quickSession.finishTasksAndInvalidate() }

        let (data, response) = try await quickSession.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw MgtSaicError.network("Geçersiz sunucu yanıtı.")
        }
        if http.statusCode == 401 {
            throw MgtSaicError.authFailed("Sunucu oturumu geçersiz.")
        }
        if http.statusCode == 404 {
            let ov = try await fetchOverviewQuick(vin: vin, timeoutSeconds: timeoutSeconds)
            return Self.widgetSummary(from: ov, requestedVin: vin)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw MgtSaicError.network(extractServerError(from: data) ?? "Sunucu hatası (\(http.statusCode)).")
        }
        return try JSONDecoder().decode(MgtServerWidgetSummary.self, from: data)
    }

    private static func widgetSummary(from ov: MgtServerOverview, requestedVin: String?) -> MgtServerWidgetSummary {
        let s = ov.latestSample
        let hz = ov.latest1hz
        let sTs = s?.ts ?? 0
        let hzTs = hz?.ts ?? 0
        let hzNewer = hzTs > sTs
        let activeVin = ov.activeVin ?? s?.vin ?? hz?.vin ?? requestedVin
        let matchingVehicle = ov.vehicles.first { $0.vin == activeVin } ?? ov.vehicles.first
        let chg = hzNewer ? (hz?.charging ?? s?.charging) : (s?.charging ?? hz?.charging)
        let isDc: Int? = {
            if hzNewer, let dc = hz?.isDc, dc == 0 || dc == 1 { return dc }
            if let code = s?.chargeCode { return (code == 10 || code == 11 || code == 12) ? 1 : 0 }
            if let dc = hz?.isDc, dc == 0 || dc == 1 { return dc }
            return nil
        }()
        let pow: Double? = (chg == 0)
            ? 0.0
            : (hzNewer ? (hz?.powerKw.map { abs($0) } ?? s?.chargingPowerKw) : (s?.chargingPowerKw ?? hz?.powerKw.map { abs($0) }))
        let remMin = (chg == 0) ? nil : s?.chargeRemainingMin
        return MgtServerWidgetSummary(
            ok: true,
            activeVin: activeVin,
            vehicleTitle: matchingVehicle?.name,
            soc: hzNewer ? (hz?.soc ?? s?.soc) : (s?.soc ?? hz?.soc),
            rangeKm: hzNewer ? (hz?.rangeKm ?? s?.rangeKm) : (s?.rangeKm ?? hz?.rangeKm),
            targetSoc: s?.targetSoc,
            locked: s?.locked,
            climateOn: s?.climateOn,
            charging: chg,
            gunConnected: s?.gunConnected,
            isDc: isDc,
            chargingPowerKw: pow,
            chargeRemainingMin: remMin,
            chargeRemainingTs: (remMin != nil && sTs > 0) ? sTs : nil,
            speedKmh: hzNewer ? (hz?.speedKmh ?? s?.speedKmh) : (s?.speedKmh ?? hz?.speedKmh),
            updatedAt: max(sTs, hzTs) > 0 ? max(sTs, hzTs) : nil,
            mg4controlLive: ov.mg4controlLive,
            mg4controlConnected: ov.mg4controlConnected,
            serverTime: Date().timeIntervalSince1970 * 1000.0
        )
    }

    public func requestServerPoll(vin: String) async throws -> String {
        try await callAction(action: "refresh", payload: ["vin": vin])
    }

    private struct VehiclePatchBody: Encodable {
        var name: String?
    }

    public func sendDestination(vin: String, url: URL) async throws {
        let encodedVin = pathEncode(vin.uppercased())
        let response = try await sendAuthorizedJSON(
            method: "POST", path: "/api/v1/vehicles/\(encodedVin)/destination",
            bodyData: JSONEncoder().encode(["url": url.absoluteString]), as: [String: Bool].self
        )
        guard response["ok"] == true else {
            throw MgtSaicError.rejected("Hedef kaydedilemedi.")
        }
    }

    public func updateVehicleName(vin: String, name: String?) async throws -> MgtServerVehicle {
        let encodedVin = pathEncode(vin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())
        let cleaned = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload = VehiclePatchBody(name: (cleaned?.isEmpty == false) ? String(cleaned!.prefix(40)) : nil)
        let body = try JSONEncoder().encode(payload)
        let res = try await sendAuthorizedJSON(
            method: "PATCH",
            path: "/api/v1/vehicles/\(encodedVin)",
            bodyData: body,
            as: MgtServerVehiclePatchResponse.self
        )
        return res.vehicle
    }

    public func fetchTrips(
        vin: String? = nil,
        limit: Int = 500,
        minDistanceKm: Double? = nil,
        includeShort: Bool = false
    ) async throws -> [MgtServerTrip] {
        var items: [URLQueryItem] = [
            URLQueryItem(name: "limit", value: String(min(500, max(1, limit)))),
        ]
        if let vin, !vin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(URLQueryItem(name: "vin", value: vin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()))
        }
        if let minDistanceKm, minDistanceKm.isFinite {
            let clamped = min(50.0, max(0.0, minDistanceKm))
            items.append(URLQueryItem(name: "minDistanceKm", value: String(clamped)))
        }
        if includeShort {
            items.append(URLQueryItem(name: "includeShort", value: "true"))
        }
        var result: [MgtServerTrip] = []
        var cursor: String?
        var seen = Set<String>()
        repeat {
            try Task.checkCancellation()
            var page = items
            if let cursor { page.append(URLQueryItem(name: "cursor", value: cursor)) }
            let res = try await sendAuthorizedJSON(
                method: "GET", path: "/api/v1/trips", queryItems: page,
                as: MgtServerTripsResponse.self
            )
            result.append(contentsOf: res.trips.filter { seen.insert($0.id).inserted })
            if let next = res.nextCursor, next == cursor || res.trips.isEmpty {
                throw URLError(.cannotParseResponse)
            }
            cursor = res.nextCursor
        } while cursor != nil
        return result
    }

    public func fetchTripDetail(tripId: String, maxPoints: Int = 360) async throws -> MgtServerTripDetailResponse {
        let encodedId = pathEncode(tripId)
        let items = [URLQueryItem(name: "maxPoints", value: String(min(2000, max(20, maxPoints))))]
        return try await sendAuthorizedJSON(
            method: "GET",
            path: "/api/v1/trips/\(encodedId)",
            queryItems: items,
            as: MgtServerTripDetailResponse.self
        )
    }

    public func fetchCharges(vin: String? = nil, limit: Int = 500) async throws -> [MgtServerCharge] {
        var items: [URLQueryItem] = [
            URLQueryItem(name: "limit", value: String(min(500, max(1, limit)))),
        ]
        if let vin, !vin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(URLQueryItem(name: "vin", value: vin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()))
        }
        var result: [MgtServerCharge] = []
        var cursor: String?
        var seen = Set<String>()
        repeat {
            try Task.checkCancellation()
            var page = items
            if let cursor { page.append(URLQueryItem(name: "cursor", value: cursor)) }
            let res = try await sendAuthorizedJSON(
                method: "GET", path: "/api/v1/charges", queryItems: page,
                as: MgtServerChargesResponse.self
            )
            result.append(contentsOf: res.charges.filter { seen.insert($0.id).inserted })
            if let next = res.nextCursor, next == cursor || res.charges.isEmpty {
                throw URLError(.cannotParseResponse)
            }
            cursor = res.nextCursor
        } while cursor != nil
        return result
    }

    public func fetchChargeDetail(chargeId: String, maxPoints: Int = 360) async throws -> MgtServerChargeDetailResponse {
        let encodedId = pathEncode(chargeId)
        let items = [URLQueryItem(name: "maxPoints", value: String(min(2000, max(20, maxPoints))))]
        return try await sendAuthorizedJSON(
            method: "GET",
            path: "/api/v1/charges/\(encodedId)",
            queryItems: items,
            as: MgtServerChargeDetailResponse.self
        )
    }

    public func compareCharges(idA: String, idB: String) async throws -> MgtServerChargeCompareResponse {
        let items = [
            URLQueryItem(name: "a", value: idA),
            URLQueryItem(name: "b", value: idB),
        ]
        return try await sendAuthorizedJSON(
            method: "GET",
            path: "/api/v1/charges/compare",
            queryItems: items,
            as: MgtServerChargeCompareResponse.self
        )
    }

    private struct ChargeCostPatchBody: Encodable {
        var costTry: Double?
        var unitPriceTry: Double?
        var currency: String

        enum CodingKeys: String, CodingKey {
            case costTry, unitPriceTry, currency
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            if let costTry { try c.encode(costTry, forKey: .costTry) }
            if let unitPriceTry { try c.encode(unitPriceTry, forKey: .unitPriceTry) }
            try c.encode(currency, forKey: .currency)
        }
    }

    public func updateChargeCost(
        chargeId: String,
        costTry: Double? = nil,
        unitPriceTry: Double? = nil,
        currency: String = "TRY"
    ) async throws -> MgtServerCharge {
        let encodedId = pathEncode(chargeId)
        let body = try JSONEncoder().encode(ChargeCostPatchBody(costTry: costTry, unitPriceTry: unitPriceTry, currency: currency))
        let res = try await sendAuthorizedJSON(
            method: "PATCH",
            path: "/api/v1/charges/\(encodedId)/cost",
            bodyData: body,
            as: MgtServerChargeCostResponse.self
        )
        return res.charge
    }

    public func fetchHealth(vin: String? = nil, months: Int = 12) async throws -> MgtServerHealthReport {
        var items: [URLQueryItem] = [
            URLQueryItem(name: "months", value: String(min(60, max(1, months)))),
        ]
        if let vin, !vin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(URLQueryItem(name: "vin", value: vin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()))
        }
        return try await sendAuthorizedJSON(
            method: "GET",
            path: "/api/v1/health",
            queryItems: items,
            as: MgtServerHealthReport.self
        )
    }

    public func fetchSettings() async throws -> MgtServerSettingsResponse {
        try await sendAuthorizedJSON(
            method: "GET",
            path: "/api/v1/settings",
            as: MgtServerSettingsResponse.self
        )
    }

    public func patchSettings(_ patch: MgtServerSettingsPatch) async throws -> MgtServerSettingsResponse {
        let body = try JSONEncoder().encode(patch)
        return try await sendAuthorizedJSON(
            method: "PATCH",
            path: "/api/v1/settings",
            bodyData: body,
            as: MgtServerSettingsResponse.self
        )
    }

    public func fetchDeviceKeys() async throws -> [MgtServerDeviceKey] {
        let res = try await sendAuthorizedJSON(
            method: "GET",
            path: "/api/v1/device-keys",
            as: MgtServerDeviceKeysResponse.self
        )
        return res.keys
    }

    private struct CreateDeviceKeyBody: Encodable {
        var label: String
        var vin: String?

        enum CodingKeys: String, CodingKey {
            case label, vin
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(label, forKey: .label)
            if let vin, !vin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try c.encode(vin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(), forKey: .vin)
            }
        }
    }

    public func createDeviceKey(label: String, vin: String? = nil) async throws -> MgtServerCreatedDeviceKey {
        let cleanLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = try JSONEncoder().encode(CreateDeviceKeyBody(label: cleanLabel.isEmpty ? "MG4Control" : cleanLabel, vin: vin))
        let res = try await sendAuthorizedJSON(
            method: "POST",
            path: "/api/v1/device-keys",
            bodyData: body,
            as: MgtServerCreateDeviceKeyResponse.self
        )
        return res.key
    }

    public func revokeDeviceKey(id: String) async throws {
        let encodedId = pathEncode(id)
        _ = try await sendAuthorizedJSON(
            method: "DELETE",
            path: "/api/v1/device-keys/\(encodedId)",
            as: MgtServerSimpleOkResponse.self
        )
    }

    public func fetchBackups() async throws -> [MgtServerBackup] {
        let res = try await sendAuthorizedJSON(
            method: "GET",
            path: "/api/v1/backups",
            as: MgtServerBackupsResponse.self
        )
        return res.backups
    }

    public func runBackup() async throws -> MgtServerRunBackupResponse {
        try await sendAuthorizedJSON(
            method: "POST",
            path: "/api/v1/backups/run",
            as: MgtServerRunBackupResponse.self
        )
    }

    // MARK: - Internal Helpers

    private func pathEncode(_ segment: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return segment.addingPercentEncoding(withAllowedCharacters: allowed) ?? segment
    }

    private func makeURL(path: String, queryItems: [URLQueryItem] = []) throws -> URL {
        guard !serverUrl.isEmpty else {
            throw MgtSaicError.network("Geçersiz sunucu adresi.")
        }
        guard var comps = URLComponents(string: "\(serverUrl)\(path)") else {
            throw MgtSaicError.network("Geçersiz sunucu adresi.")
        }
        if !queryItems.isEmpty {
            comps.queryItems = queryItems
        }
        guard let url = comps.url else {
            throw MgtSaicError.network("Geçersiz sunucu adresi.")
        }
        return url
    }

    private func sendAuthorizedJSON<T: Decodable>(
        method: String,
        path: String,
        queryItems: [URLQueryItem] = [],
        bodyData: Data? = nil,
        as type: T.Type
    ) async throws -> T {
        guard !serverUrl.isEmpty else {
            throw MgtSaicError.network("Geçersiz sunucu adresi.")
        }
        guard !token.isEmpty else {
            throw MgtSaicError.authFailed("Sunucu oturumu yok.")
        }
        let url = try makeURL(path: path, queryItems: queryItems)
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let bodyData {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = bodyData
        }

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw MgtSaicError.network("Sunucuya ulaşılamadı.")
        }
        guard let http = response as? HTTPURLResponse else {
            throw MgtSaicError.network("Geçersiz sunucu yanıtı.")
        }

        if http.statusCode == 401 {
            throw MgtSaicError.authFailed("Sunucu oturumu geçersiz.")
        }
        guard (200..<300).contains(http.statusCode) else {
            let message = extractServerError(from: data) ?? "Sunucu hatası (\(http.statusCode))."
            if http.statusCode == 403 || http.statusCode == 404 || http.statusCode == 422 || http.statusCode == 400 {
                throw MgtSaicError.rejected(message)
            }
            throw MgtSaicError.network(message)
        }

        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw MgtSaicError.network("Sunucu yanıtı okunamadı.")
        }
    }

    private func extractServerError(from data: Data) -> String? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        if let msg = json["message"] as? String, !msg.isEmpty { return msg }
        if let detail = json["detail"] as? String, !detail.isEmpty { return detail }
        if let details = json["detail"] as? [[String: Any]],
           let firstMsg = details.first?["msg"] as? String, !firstMsg.isEmpty {
            return firstMsg
        }
        if let err = json["error"] as? String, !err.isEmpty { return err }
        return nil
    }
}
