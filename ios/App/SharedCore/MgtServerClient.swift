import Foundation

public final class MgtServerClient: @unchecked Sendable {
    private let serverUrl: String
    private let token: String
    private let session: URLSession

    public init(serverUrl: String, token: String) {
        self.serverUrl = serverUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        self.token = token
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 20
        self.session = URLSession(configuration: cfg)
    }

    public func sendCommand(vin: String, command: String, extra: [String: String] = [:]) async throws -> String {
        guard !serverUrl.isEmpty, !token.isEmpty,
              let url = URL(string: "\(serverUrl)/api/mobile/action") else {
            throw MgtSaicError.authFailed("Sunucu oturumu bulunamadı.")
        }
        var payload = extra
        payload["vin"] = vin
        payload["command"] = command
        payload["inline"] = "1"
        payload["back"] = "/"

        let body: [String: Any] = [
            "action": "command",
            "payload": payload,
        ]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: req)
        let http = response as? HTTPURLResponse
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if let status = http?.statusCode, status >= 200 && status < 300, (json["ok"] as? Bool) == true {
            return (json["message"] as? String) ?? "Komut sunucuya iletildi."
        }
        throw MgtSaicError.rejected((json["message"] as? String) ?? (json["error"] as? String) ?? "Komut gönderilemedi.")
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
        return MgtSaicTelemetry(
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
    }
}
