import Foundation

struct IdentifyResult: Equatable {
    var sessionToken: String
    var expiresAt: String?
    var rotated: Bool
    var userId: String?
}

struct UnreadResult: Equatable {
    var count: Int
    var lastPreview: String?
}

struct IdentifyRequest {
    var identity: Soft10Identity
    var installId: String
    var device: DeviceInfo
    var sessionToken: String?
    var anonymousToken: String?
}

/// The three native REST calls: identify, logout, unread (design doc sections 3 and 4.5).
final class RestClient {
    private let baseURL: URL
    private let widgetId: String
    private let transport: HTTPTransport
    private let userAgent: String

    init(baseURL: URL, widgetId: String, transport: HTTPTransport, userAgent: String = SDKInfo.userAgent) {
        self.baseURL = baseURL
        self.widgetId = widgetId
        self.transport = transport
        self.userAgent = userAgent
    }

    // MARK: request building (pure, tested)

    static func identifyBody(_ request: IdentifyRequest) -> [String: Any] {
        var body: [String: Any] = [
            "user_id": request.identity.userId,
            "user_hash": request.identity.userHash,
        ]
        if let name = request.identity.name { body["name"] = name }
        if let email = request.identity.email { body["email"] = email }
        if let phone = request.identity.phone { body["phone"] = phone }
        if let attributes = request.identity.attributes, !attributes.isEmpty {
            body["attributes"] = attributes.mapValues { $0.jsonValue }
        }
        var device: [String: Any] = ["install_id": request.installId, "platform": SDKInfo.platform, "sdk_version": SDKInfo.version]
        if let value = request.device.appId { device["app_id"] = value }
        if let value = request.device.appVersion { device["app_version"] = value }
        if let value = request.device.osVersion { device["os_version"] = value }
        if let value = request.device.model { device["model"] = value }
        body["device"] = device
        if let token = request.sessionToken { body["session_token"] = token }
        if let token = request.anonymousToken { body["anonymous_token"] = token }
        return body
    }

    private func makeRequest(path: String, method: String, visitorToken: String?, body: [String: Any]?) -> URLRequest? {
        guard let url = URL(string: baseURL.absoluteString + path) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(widgetId, forHTTPHeaderField: "live-chat-id")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token = visitorToken { request.setValue(token, forHTTPHeaderField: "visitor-token") }
        if let body = body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        }
        return request
    }

    // MARK: calls

    func identify(_ request: IdentifyRequest, completion: @escaping (Result<IdentifyResult, Soft10LiveChatError>) -> Void) {
        guard let urlRequest = makeRequest(path: "/api/live-chat/sdk/identify", method: "POST", visitorToken: nil, body: Self.identifyBody(request)) else {
            completion(.failure(Soft10LiveChatError(code: .invalidArgument, message: "Invalid base URL")))
            return
        }
        perform(urlRequest) { result in
            switch result {
            case .failure(let error): completion(.failure(error))
            case .success(let data):
                guard let token = data["session_token"] as? String, !token.isEmpty else {
                    completion(.failure(Soft10LiveChatError(code: .server, message: "Identify response has no session token")))
                    return
                }
                completion(.success(IdentifyResult(
                    sessionToken: token,
                    expiresAt: data["expires_at"] as? String,
                    rotated: data["rotated"] as? Bool ?? true,
                    userId: data["user_id"] as? String
                )))
            }
        }
    }

    func logout(sessionToken: String, completion: @escaping (Result<Bool, Soft10LiveChatError>) -> Void) {
        guard let urlRequest = makeRequest(path: "/api/live-chat/sdk/logout", method: "POST", visitorToken: sessionToken, body: [:]) else {
            completion(.failure(Soft10LiveChatError(code: .invalidArgument, message: "Invalid base URL")))
            return
        }
        perform(urlRequest) { result in
            switch result {
            case .failure(let error): completion(.failure(error))
            case .success(let data): completion(.success(data["revoked"] as? Bool ?? false))
            }
        }
    }

    func unread(credential: String?, completion: @escaping (Result<UnreadResult, Soft10LiveChatError>) -> Void) {
        guard let urlRequest = makeRequest(path: "/api/live-chat/sdk/unread", method: "GET", visitorToken: credential, body: nil) else {
            completion(.failure(Soft10LiveChatError(code: .invalidArgument, message: "Invalid base URL")))
            return
        }
        perform(urlRequest) { result in
            switch result {
            case .failure(let error): completion(.failure(error))
            case .success(let data):
                let count = (data["count"] as? NSNumber)?.intValue ?? 0
                let preview = (data["last"] as? [String: Any])?["preview"] as? String
                completion(.success(UnreadResult(count: max(0, count), lastPreview: preview)))
            }
        }
    }

    // MARK: transport and error mapping

    private func perform(_ request: URLRequest, completion: @escaping (Result<[String: Any], Soft10LiveChatError>) -> Void) {
        transport.send(request) { result in
            switch result {
            case .failure(let error):
                completion(.failure(Soft10LiveChatError(code: .network, message: error.localizedDescription)))
            case .success(let response):
                completion(Self.parse(response))
            }
        }
    }

    /// Maps an HTTP response to the `data` object or a typed error. Pure, unit tested.
    static func parse(_ response: HTTPResponse) -> Result<[String: Any], Soft10LiveChatError> {
        let json = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any]
        if (200..<300).contains(response.status) {
            guard let json = json else {
                return .failure(Soft10LiveChatError(code: .server, message: "Malformed response", httpStatus: response.status))
            }
            if json["success"] as? Bool == false {
                return .failure(error(status: response.status, code: json["code"] as? String, message: json["message"] as? String, headers: response.headers))
            }
            return .success(json["data"] as? [String: Any] ?? [:])
        }
        return .failure(error(status: response.status, code: json?["code"] as? String, message: json?["message"] as? String, headers: response.headers))
    }

    static func error(status: Int, code: String?, message: String?, headers: [String: String]) -> Soft10LiveChatError {
        let text = message ?? "HTTP \(status)"
        let mapped: Soft10LiveChatError.Code
        switch (code ?? "") {
        case "INVALID_REQUEST": mapped = .invalidArgument
        case "INVALID_USER_HASH": mapped = .invalidUserHash
        case "SESSION_INVALID": mapped = .sessionInvalid
        case "MOBILE_SDK_DISABLED": mapped = .mobileSdkDisabled
        case "IDENTITY_NOT_CONFIGURED": mapped = .identityNotConfigured
        case "RATE_LIMITED": mapped = .rateLimited
        case "IDENTITY_SECRET_UNREADABLE": mapped = .server
        default:
            switch status {
            case 429: mapped = .rateLimited
            case 400: mapped = .invalidArgument
            case 403, 404: mapped = .widgetUnavailable
            default: mapped = .server
            }
        }
        let retry: TimeInterval? = mapped == .rateLimited ? headers["retry-after"].flatMap { TimeInterval($0.trimmingCharacters(in: .whitespaces)) } : nil
        return Soft10LiveChatError(code: mapped, message: text, httpStatus: status, retryAfter: retry)
    }
}
