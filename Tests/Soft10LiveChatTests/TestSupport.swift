import Foundation
import XCTest
@testable import Soft10LiveChat

/// A scripted HTTP layer: responses are looked up by "METHOD /path"; every request is recorded.
final class MockTransport: HTTPTransport {
    typealias Responder = (URLRequest) -> Result<HTTPResponse, Error>

    private let lock = NSLock()
    private var routes: [String: [(responder: Responder, served: Bool)]] = [:]
    private(set) var requests: [URLRequest] = []

    /// Queue one response for a route. Responses already served are dropped (a new stub replaces
    /// a used one); the last queued response repeats.
    func on(_ route: String, _ responder: @escaping Responder) {
        lock.lock(); defer { lock.unlock() }
        var queue = routes[route, default: []].filter { !$0.served }
        queue.append((responder, false))
        routes[route] = queue
    }

    func on(_ route: String, status: Int = 200, json: [String: Any]) {
        on(route) { _ in .success(MockTransport.response(status: status, json: json)) }
    }

    func send(_ request: URLRequest, completion: @escaping (Result<HTTPResponse, Error>) -> Void) {
        let key = "\(request.httpMethod ?? "GET") \(request.url?.path ?? "")"
        lock.lock()
        requests.append(request)
        var responder: Responder?
        if var queue = routes[key], !queue.isEmpty {
            responder = queue[0].responder
            if queue.count > 1 { queue.removeFirst() } else { queue[0].served = true }
            routes[key] = queue
        }
        lock.unlock()
        completion(responder?(request) ?? .success(MockTransport.response(status: 200, json: ["success": true, "data": ["count": 0]])))
    }

    func requests(for route: String) -> [URLRequest] {
        lock.lock(); defer { lock.unlock() }
        return requests.filter { "\($0.httpMethod ?? "GET") \($0.url?.path ?? "")" == route }
    }

    static func response(status: Int, json: [String: Any], headers: [String: String] = [:]) -> HTTPResponse {
        HTTPResponse(status: status, headers: headers, body: (try? JSONSerialization.data(withJSONObject: json)) ?? Data())
    }

    static func ok(_ data: [String: Any]) -> [String: Any] {
        ["success": true, "statusCode": 200, "message": "ok", "data": data]
    }

    static func failure(status: Int, code: String, message: String = "failed") -> [String: Any] {
        ["success": false, "statusCode": status, "message": message, "code": code]
    }

    static func body(of request: URLRequest) -> [String: Any] {
        guard let data = request.httpBody else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }
}

final class FakeSurface: ChatSurface {
    private let lock = NSLock()
    private var _reloads = 0
    private var _sent: [BridgeOutbound] = []
    private var _dismissed = 0
    var reloads: Int { lock.lock(); defer { lock.unlock() }; return _reloads }
    var sent: [BridgeOutbound] { lock.lock(); defer { lock.unlock() }; return _sent }
    var dismissals: Int { lock.lock(); defer { lock.unlock() }; return _dismissed }
    func reloadPage() { lock.lock(); _reloads += 1; lock.unlock() }
    func sendBridge(_ message: BridgeOutbound) { lock.lock(); _sent.append(message); lock.unlock() }
    func dismissChat() { lock.lock(); _dismissed += 1; lock.unlock() }
}

/// Thread-safe event recorder.
final class EventLog {
    private let lock = NSLock()
    private var items: [Soft10LiveChatEvent] = []
    var events: [Soft10LiveChatEvent] { lock.lock(); defer { lock.unlock() }; return items }
    func append(_ event: Soft10LiveChatEvent) { lock.lock(); items.append(event); lock.unlock() }
}

let validHash = String(repeating: "a", count: 64)
let anonToken = String(repeating: "b", count: 64)
let sessionA = "lcs_" + String(repeating: "1", count: 64)
let sessionB = "lcs_" + String(repeating: "2", count: 64)
let testWidget = "lc_0123456789abcdef0123456789abcdef"
let testBase = URL(string: "https://backend-chat.soft10.az")!

struct CoreHarness {
    let core: Soft10LiveChatCore
    let transport: MockTransport
    let secure: InMemoryStore
    let plain: InMemoryStore
    let events: EventLog
    let clock: Clock

    final class Clock {
        var date = Date(timeIntervalSince1970: 1_800_000_000)
        func advance(_ seconds: TimeInterval) { date = date.addingTimeInterval(seconds) }
    }

    init(preferredLanguages: [String] = ["en-US"], configure: Bool = true) {
        let transport = MockTransport()
        let secure = InMemoryStore()
        let plain = InMemoryStore()
        let clock = Clock()
        self.transport = transport
        self.secure = secure
        self.plain = plain
        self.clock = clock
        self.core = Soft10LiveChatCore(
            transport: transport,
            secureStore: secure,
            plainStore: plain,
            deviceInfo: { DeviceInfo(appId: "az.test.app", appVersion: "1.2.3", osVersion: "18.1", model: "iPhone15,2") },
            now: { clock.date },
            devicePreferredLanguages: { preferredLanguages },
            deliver: { $0() }
        )
        let log = EventLog()
        self.events = log
        _ = core.addEventListener { log.append($0) }
        if configure {
            core.configure(widgetId: testWidget, baseURL: nil, language: nil, unreadPollInterval: 0, debug: false)
        }
    }

    /// Waits for the unread request that `configure` starts in the background.
    func settle() async {
        for _ in 0..<100 where transport.requests(for: "GET /api/live-chat/sdk/unread").isEmpty {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        try? await Task.sleep(nanoseconds: 20_000_000)
    }

    func store() -> CredentialStore { CredentialStore(secure: secure, plain: plain, widgetId: testWidget) }

    func stubIdentifyOK(token: String = sessionA, rotated: Bool = true, userId: String = "42") {
        transport.on("POST /api/live-chat/sdk/identify", json: MockTransport.ok([
            "session_token": token, "expires_at": "2027-03-13T10:00:00.000Z", "rotated": rotated, "user_id": userId,
        ]))
    }

    func alice(_ id: String = "42") -> Soft10Identity {
        Soft10Identity(userId: id, userHash: validHash, name: "Aysel", email: "a@example.com", attributes: ["plan": "gold", "orders": 12, "vip": true])
    }
}
