import Foundation

/// Languages the chat page supports.
public enum Soft10Language: String, CaseIterable, Sendable {
    case az, en, tr, ru

    /// The first supported language among the device's preferred languages, or nil.
    static func fromDevice(_ preferred: [String] = Locale.preferredLanguages) -> Soft10Language? {
        for tag in preferred {
            let code = tag.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? ""
            if let language = Soft10Language(rawValue: code) { return language }
        }
        return nil
    }
}

/// A value of the optional `attributes` map of an identity.
public enum Soft10AttributeValue: Equatable, Sendable,
    ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral, ExpressibleByBooleanLiteral
{
    case string(String)
    case number(Double)
    case bool(Bool)

    public init(stringLiteral value: String) { self = .string(value) }
    public init(integerLiteral value: Int) { self = .number(Double(value)) }
    public init(floatLiteral value: Double) { self = .number(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }

    var jsonValue: Any {
        switch self {
        case .string(let value): return value
        case .number(let value):
            // Whole numbers go out as integers (12, not 12.0).
            if value.rounded() == value, abs(value) < 1e15 { return Int(value) }
            return value
        case .bool(let value): return value
        }
    }
}

/// A signed-in user of the host app.
///
/// `userHash` must be computed on YOUR server: lowercase hex HMAC-SHA256 of `userId`
/// with the widget's identity secret as the key. Never ship the secret in the app.
public struct Soft10Identity: Equatable, Sendable {
    public var userId: String
    public var userHash: String
    public var name: String?
    public var email: String?
    public var phone: String?
    public var attributes: [String: Soft10AttributeValue]?

    public init(
        userId: String,
        userHash: String,
        name: String? = nil,
        email: String? = nil,
        phone: String? = nil,
        attributes: [String: Soft10AttributeValue]? = nil
    ) {
        self.userId = userId
        self.userHash = userHash
        self.name = name
        self.email = email
        self.phone = phone
        self.attributes = attributes
    }
}

/// Whether the SDK currently talks to the chat as a signed-in user or as an anonymous visitor.
public enum Soft10IdentityState: Equatable, Sendable {
    case identified(userId: String)
    case anonymous
}

/// Errors reported by the SDK. Server codes map one to one.
public struct Soft10LiveChatError: Error, Equatable, CustomStringConvertible, Sendable {
    public enum Code: String, Sendable {
        case notConfigured
        case invalidArgument
        case invalidUserHash
        case identityNotConfigured
        case mobileSdkDisabled
        case widgetUnavailable
        case sessionInvalid
        case rateLimited
        case network
        case server
        case unsupportedProtocol
    }

    public let code: Code
    public let message: String
    public let httpStatus: Int?
    /// Seconds to wait, set for `rateLimited` when the server sent `Retry-After`.
    public let retryAfter: TimeInterval?

    public init(code: Code, message: String, httpStatus: Int? = nil, retryAfter: TimeInterval? = nil) {
        self.code = code
        self.message = message
        self.httpStatus = httpStatus
        self.retryAfter = retryAfter
    }

    public var description: String { "Soft10LiveChatError(\(code.rawValue)): \(message)" }
}

/// A live message to the visitor, as reported by the page over the bridge.
public struct Soft10Message: Equatable, Sendable {
    public enum Sender: String, Sendable { case agent, ai, bot }

    public let id: String
    public let conversationId: String
    /// Text cut to 140 characters; empty for a file.
    public let preview: String
    public let from: Sender
    /// ISO 8601 timestamp as sent by the server.
    public let at: String
}

/// Events delivered to `addEventListener` and `eventPublisher`.
public enum Soft10LiveChatEvent: Equatable, Sendable {
    case shown
    case hidden
    case messageReceived(Soft10Message)
    case conversationStarted(conversationId: String)
    case unreadCountChanged(Int)
    case identityChanged(Soft10IdentityState)
    case error(Soft10LiveChatError)
}

/// Handle returned by the listener methods. Call `cancel()` to stop listening.
public final class Soft10Subscription: @unchecked Sendable {
    private var onCancel: (() -> Void)?
    private let lock = NSLock()

    init(onCancel: @escaping () -> Void) { self.onCancel = onCancel }

    public func cancel() {
        lock.lock()
        let action = onCancel
        onCancel = nil
        lock.unlock()
        action?()
    }

}
