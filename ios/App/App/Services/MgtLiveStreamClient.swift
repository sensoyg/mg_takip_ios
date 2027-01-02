import Foundation

struct MgtLiveStatusEvent: Sendable, Equatable {
    var vin: String?
    var mg4controlConnected: Bool
    var mg4controlLive: Bool
    var lastSeenAt: Double?
    var data: MgtServerLiveFrame?
}

/// Foreground-only WebSocket client for `/api/v1/live/ws` (App target only — never compiled into widgets).
@MainActor
final class MgtLiveStreamClient {
    var onLiveFrame: ((_ vin: String, _ ts: Double, _ frame: MgtServerLiveFrame, _ mg4controlConnected: Bool?) -> Void)?
    var onStatus: ((_ event: MgtLiveStatusEvent) -> Void)?
    var onConnectionChange: ((_ connected: Bool) -> Void)?
    var onAuthFailure: (() -> Void)?
    var onPricingUpdated: ((_ vin: String?) -> Void)?

    private var session: URLSession?
    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var delegateProxy: WebSocketDelegateProxy?

    private var connectionId: UInt64 = 0
    private var lastFailedConnId: UInt64?
    private var isIntentionalDisconnect = true
    private var stoppedForAuthFailure = false
    private var activeServerUrl = ""
    private var activeToken = ""
    private var activeVin: String?
    private var isConnected = false
    private var reconnectAttempt = 0

    private let backoffSteps: [TimeInterval] = [1, 2, 4, 8, 15, 30]
    private let decoder = JSONDecoder()

    func connect(serverUrl: String, token: String, vin: String?) {
        guard let normalized = MgtServerClient.normalizeServerUrl(serverUrl),
              !token.isEmpty else {
            disconnect()
            return
        }
        let cleanVin: String? = {
            guard let raw = vin?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
                  !raw.isEmpty else {
                return nil
            }
            return raw
        }()

        let sameTarget = activeServerUrl == normalized && activeToken == token && activeVin == cleanVin
        if sameTarget && !isIntentionalDisconnect && !stoppedForAuthFailure && webSocketTask != nil {
            return
        }

        reconnectTask?.cancel()
        reconnectTask = nil
        teardownSocket(resetBackoff: !sameTarget)

        isIntentionalDisconnect = false
        stoppedForAuthFailure = false
        activeServerUrl = normalized
        activeToken = token
        activeVin = cleanVin

        openSocket()
    }

    func disconnect() {
        isIntentionalDisconnect = true
        stoppedForAuthFailure = false
        reconnectTask?.cancel()
        reconnectTask = nil
        teardownSocket(resetBackoff: true)
        setConnected(false)
    }

    // MARK: - Connection Lifecycle

    private func openSocket() {
        guard !isIntentionalDisconnect, !stoppedForAuthFailure else { return }
        guard let url = MgtServerClient(serverUrl: activeServerUrl, token: activeToken)
            .makeLiveWebSocketURL(vin: activeVin) else {
            return
        }

        connectionId &+= 1
        let connId = connectionId

        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("Bearer \(activeToken)", forHTTPHeaderField: "Authorization")

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 30
        cfg.waitsForConnectivity = false

        let proxy = WebSocketDelegateProxy(
            connId: connId,
            onOpen: { [weak self] openedId in
                Task { @MainActor [weak self] in
                    self?.markConnected(connId: openedId)
                }
            },
            onClose: { [weak self] closedId, closeCode, _ in
                Task { @MainActor [weak self] in
                    self?.handleClose(connId: closedId, closeCode: closeCode)
                }
            },
            onComplete: { [weak self] completedId, response, closeCode, error in
                Task { @MainActor [weak self] in
                    guard let error else { return }
                    self?.handleFailure(connId: completedId, response: response, closeCode: closeCode, error: error)
                }
            }
        )

        let newSession = URLSession(configuration: cfg, delegate: proxy, delegateQueue: nil)
        let task = newSession.webSocketTask(with: req)
        task.maximumMessageSize = 256 * 1024

        delegateProxy = proxy
        session = newSession
        webSocketTask = task
        task.resume()

        startReceiveLoop(task: task, connId: connId)
    }

    private func teardownSocket(resetBackoff: Bool) {
        connectionId &+= 1
        lastFailedConnId = nil

        pingTask?.cancel()
        pingTask = nil
        receiveTask?.cancel()
        receiveTask = nil

        let oldTask = webSocketTask
        webSocketTask = nil
        oldTask?.cancel(with: .normalClosure, reason: nil)

        let oldSession = session
        session = nil
        oldSession?.invalidateAndCancel()

        delegateProxy = nil
        if resetBackoff {
            reconnectAttempt = 0
        }
    }

    private func markConnected(connId: UInt64) {
        guard connId == connectionId, !isIntentionalDisconnect, !stoppedForAuthFailure else { return }
        lastFailedConnId = nil
        reconnectAttempt = 0
        if !isConnected {
            setConnected(true)
        }
        if pingTask == nil {
            startPingLoop(connId: connId)
        }
    }

    private func setConnected(_ connected: Bool) {
        guard isConnected != connected else { return }
        isConnected = connected
        onConnectionChange?(connected)
    }

    private func handleClose(connId: UInt64, closeCode: URLSessionWebSocketTask.CloseCode) {
        if closeCode.rawValue == 4401,
           !isIntentionalDisconnect,
           (connId == connectionId || connId == lastFailedConnId) {
            handleAuthRejected()
            return
        }
        guard connId == connectionId, !isIntentionalDisconnect else { return }
        teardownSocket(resetBackoff: false)
        setConnected(false)
        scheduleReconnect()
    }

    private func handleFailure(
        connId: UInt64,
        response: URLResponse?,
        closeCode: URLSessionWebSocketTask.CloseCode?,
        error: Error
    ) {
        let isAuthFailure = closeCode?.rawValue == 4401
            || (response as? HTTPURLResponse)?.statusCode == 401
        if isAuthFailure,
           !isIntentionalDisconnect,
           (connId == connectionId || connId == lastFailedConnId) {
            handleAuthRejected()
            return
        }
        guard connId == connectionId, !isIntentionalDisconnect else { return }
        if let urlError = error as? URLError, urlError.code == .cancelled {
            return
        }
        teardownSocket(resetBackoff: false)
        lastFailedConnId = connId
        setConnected(false)
        scheduleReconnect()
    }

    private func handleAuthRejected() {
        guard !stoppedForAuthFailure else { return }
        stoppedForAuthFailure = true
        reconnectTask?.cancel()
        reconnectTask = nil
        teardownSocket(resetBackoff: true)
        setConnected(false)
        onAuthFailure?()
    }

    private func scheduleReconnect() {
        guard !isIntentionalDisconnect, !stoppedForAuthFailure, reconnectTask == nil else { return }
        let idx = min(reconnectAttempt, backoffSteps.count - 1)
        let base = backoffSteps[idx]
        reconnectAttempt = min(reconnectAttempt + 1, backoffSteps.count)
        let jitter = Double.random(in: 0...(base * 0.35))
        let delay = base + jitter

        reconnectTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000.0))
            guard let self, !Task.isCancelled else { return }
            self.reconnectTask = nil
            guard !self.isIntentionalDisconnect, !self.stoppedForAuthFailure else { return }
            self.openSocket()
        }
    }

    // MARK: - Loops

    private func startReceiveLoop(task: URLSessionWebSocketTask, connId: UInt64) {
        receiveTask?.cancel()
        receiveTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.connectionId == connId, !self.isIntentionalDisconnect else { return }
                do {
                    let message = try await task.receive()
                    guard self.connectionId == connId, !self.isIntentionalDisconnect else { return }
                    self.markConnected(connId: connId)
                    self.handleMessage(message, connId: connId)
                } catch {
                    guard self.connectionId == connId, !self.isIntentionalDisconnect else { return }
                    self.handleFailure(connId: connId, response: task.response, closeCode: task.closeCode, error: error)
                    return
                }
            }
        }
    }

    private func startPingLoop(connId: UInt64) {
        pingTask?.cancel()
        pingTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                guard let self, !Task.isCancelled, self.connectionId == connId,
                      !self.isIntentionalDisconnect, let task = self.webSocketTask else {
                    return
                }
                task.sendPing { [weak self] error in
                    guard let error else { return }
                    Task { @MainActor [weak self] in
                        self?.handleFailure(connId: connId, response: task.response, closeCode: task.closeCode, error: error)
                    }
                }
            }
        }
    }

    // MARK: - Frame Parsing

    private func handleMessage(_ message: URLSessionWebSocketTask.Message, connId: UInt64) {
        let rawData: Data?
        switch message {
        case .data(let data):
            rawData = data
        case .string(let text):
            rawData = text.data(using: .utf8)
        @unknown default:
            rawData = nil
        }
        guard let data = rawData,
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let type = dict["type"] as? String else {
            return
        }

        switch type {
        case "live_frame":
            guard let frameObj = dict["data"] as? [String: Any],
                  let frameData = try? JSONSerialization.data(withJSONObject: frameObj),
                  var frame = try? decoder.decode(MgtServerLiveFrame.self, from: frameData) else {
                return
            }
            let vin = ((dict["vin"] as? String) ?? activeVin ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased()
            let envelopeTs = Self.parseDouble(dict["ts"]) ?? frame.ts ?? 0
            if frame.ts == nil, envelopeTs > 0 {
                frame.ts = envelopeTs
            }
            let mg4Connected = Self.parseBool(dict["mg4controlConnected"])
            onLiveFrame?(vin, envelopeTs, frame, mg4Connected)

        case "status":
            let vinRaw = (dict["vin"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let vin = (vinRaw?.isEmpty == false) ? vinRaw : nil
            let mg4Connected = Self.parseBool(dict["mg4controlConnected"]) ?? false
            let mg4Live = Self.parseBool(dict["mg4controlLive"]) ?? mg4Connected
            let lastSeenAt = Self.parseDouble(dict["lastSeenAt"])
            var frame: MgtServerLiveFrame?
            if let frameObj = dict["data"] as? [String: Any],
               let frameData = try? JSONSerialization.data(withJSONObject: frameObj) {
                frame = try? decoder.decode(MgtServerLiveFrame.self, from: frameData)
            }
            onStatus?(
                MgtLiveStatusEvent(
                    vin: vin,
                    mg4controlConnected: mg4Connected,
                    mg4controlLive: mg4Live,
                    lastSeenAt: lastSeenAt,
                    data: frame
                )
            )

        case "pricing_updated":
            let vinRaw = (dict["vin"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let vin = (vinRaw?.isEmpty == false) ? vinRaw : nil
            onPricingUpdated?(vin)

        case "ping":
            let ts = Self.parseDouble(dict["ts"]) ?? (Date().timeIntervalSince1970 * 1000.0)
            let pong: [String: Any] = ["type": "pong", "ts": Int64(ts)]
            if connId == connectionId,
               let outData = try? JSONSerialization.data(withJSONObject: pong),
               let outText = String(data: outData, encoding: .utf8) {
                webSocketTask?.send(.string(outText)) { _ in }
            }

        case "pong":
            break

        default:
            break
        }
    }

    private static func parseDouble(_ value: Any?) -> Double? {
        if value is Bool {
            return nil
        }
        if let n = value as? NSNumber {
            let d = n.doubleValue
            return d.isFinite ? d : nil
        }
        if let s = value as? String, let d = Double(s), d.isFinite {
            return d
        }
        return nil
    }

    private static func parseBool(_ value: Any?) -> Bool? {
        if let b = value as? Bool { return b }
        if let n = value as? NSNumber { return n.intValue != 0 }
        if let s = value as? String {
            let lower = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if lower == "true" || lower == "1" { return true }
            if lower == "false" || lower == "0" { return false }
        }
        return nil
    }
}

private final class WebSocketDelegateProxy: NSObject, URLSessionWebSocketDelegate {
    private let connId: UInt64
    private let onOpen: (UInt64) -> Void
    private let onClose: (UInt64, URLSessionWebSocketTask.CloseCode, Data?) -> Void
    private let onComplete: (UInt64, URLResponse?, URLSessionWebSocketTask.CloseCode?, Error?) -> Void

    init(
        connId: UInt64,
        onOpen: @escaping (UInt64) -> Void,
        onClose: @escaping (UInt64, URLSessionWebSocketTask.CloseCode, Data?) -> Void,
        onComplete: @escaping (UInt64, URLResponse?, URLSessionWebSocketTask.CloseCode?, Error?) -> Void
    ) {
        self.connId = connId
        self.onOpen = onOpen
        self.onClose = onClose
        self.onComplete = onComplete
        super.init()
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didOpenWithProtocol proto: String?
    ) {
        onOpen(connId)
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        onClose(connId, closeCode, reason)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        onComplete(connId, task.response, (task as? URLSessionWebSocketTask)?.closeCode, error)
    }
}
