import Foundation
import os

/// SDK constants.
enum SDKInfo {
    static let version = "0.1.0"
    static let platform = "ios"
    static let defaultBaseURL = URL(string: "https://backend-chat.soft10.az")!
    static var userAgent: String { "Soft10LiveChat/\(version) (\(platform))" }
}

// MARK: - HTTP

struct HTTPResponse {
    let status: Int
    let headers: [String: String]
    let body: Data
}

/// The HTTP layer under `RestClient`. The default talks to URLSession; tests inject a mock.
protocol HTTPTransport {
    func send(_ request: URLRequest, completion: @escaping (Result<HTTPResponse, Error>) -> Void)
}

final class URLSessionTransport: HTTPTransport {
    private let session: URLSession

    init(session: URLSession? = nil) {
        if let session = session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 20
            configuration.waitsForConnectivity = false
            self.session = URLSession(configuration: configuration)
        }
    }

    func send(_ request: URLRequest, completion: @escaping (Result<HTTPResponse, Error>) -> Void) {
        let task = session.dataTask(with: request) { data, response, error in
            if let error = error {
                completion(.failure(error))
                return
            }
            guard let http = response as? HTTPURLResponse else {
                completion(.failure(URLError(.badServerResponse)))
                return
            }
            var headers: [String: String] = [:]
            for (key, value) in http.allHeaderFields {
                if let key = key as? String, let value = value as? String { headers[key.lowercased()] = value }
            }
            completion(.success(HTTPResponse(status: http.statusCode, headers: headers, body: data ?? Data())))
        }
        task.resume()
    }
}

// MARK: - Storage protocols

/// Secure storage for credentials (the Keychain in production).
protocol SecureStore: AnyObject {
    func string(forKey key: String) -> String?
    /// Passing nil removes the item.
    func setString(_ value: String?, forKey key: String)
}

/// Plain app storage for non-secret values such as the install id (UserDefaults in production).
protocol KeyValueStore: AnyObject {
    func string(forKey key: String) -> String?
    func setString(_ value: String?, forKey key: String)
}

final class UserDefaultsStore: KeyValueStore {
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    func string(forKey key: String) -> String? { defaults.string(forKey: key) }
    func setString(_ value: String?, forKey key: String) {
        if let value = value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
    }
}

/// Dictionary backed store used by tests and as the fallback when the Keychain is unavailable.
final class InMemoryStore: SecureStore, KeyValueStore {
    private var values: [String: String] = [:]
    private let lock = NSLock()
    func string(forKey key: String) -> String? { lock.lock(); defer { lock.unlock() }; return values[key] }
    func setString(_ value: String?, forKey key: String) {
        lock.lock(); defer { lock.unlock() }
        values[key] = value
    }
}

// MARK: - Device info

struct DeviceInfo: Equatable {
    var appId: String?
    var appVersion: String?
    var osVersion: String?
    var model: String?

    static func current() -> DeviceInfo {
        var system = utsname()
        uname(&system)
        let machine = withUnsafePointer(to: &system.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(_SYS_NAMELEN)) { String(cString: $0) }
        }
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return DeviceInfo(
            appId: Bundle.main.bundleIdentifier,
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            osVersion: "\(version.majorVersion).\(version.minorVersion)",
            model: machine
        )
    }
}

// MARK: - Logging

/// Debug logger. Off by default. Never pass a full token or hash: use `redact`.
final class SDKLogger {
    private let logger = Logger(subsystem: "io.soft10.livechat", category: "Soft10LiveChat")
    private let lock = NSLock()
    private var _enabled = false

    var enabled: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _enabled }
        set { lock.lock(); _enabled = newValue; lock.unlock() }
    }

    func log(_ message: String) {
        guard enabled else { return }
        logger.debug("\(message, privacy: .public)")
    }

    /// Shows the first 6 characters of a secret value only.
    static func redact(_ value: String?) -> String {
        guard let value = value, !value.isEmpty else { return "<none>" }
        return String(value.prefix(6)) + "..."
    }
}
