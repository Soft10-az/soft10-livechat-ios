import Foundation

/// Bridge protocol version spoken by this SDK.
let bridgeProtocolVersion = 1

// MARK: - Native to web

struct BridgeInsets: Equatable {
    var top: Double
    var right: Double
    var bottom: Double
    var left: Double
    static let zero = BridgeInsets(top: 0, right: 0, bottom: 0, left: 0)

    var json: [String: Any] {
        ["top": max(0, top), "right": max(0, right), "bottom": max(0, bottom), "left": max(0, left)]
    }
}

struct BridgeCredential: Equatable {
    enum Kind: String { case session, visitor, none }
    var kind: Kind
    var token: String?

    static let none = BridgeCredential(kind: .none, token: nil)

    var json: [String: Any] {
        var result: [String: Any] = ["kind": kind.rawValue]
        if kind != .none, let token = token { result["token"] = token }
        return result
    }
}

/// The payload of `init`, the answer to every `ready`.
struct InitPayload: Equatable {
    var credential: BridgeCredential
    var language: Soft10Language?
    var visible: Bool
    var insets: BridgeInsets?
    var prefillMessage: String?
    var debug: Bool

    var json: [String: Any] {
        var result: [String: Any] = ["credential": credential.json, "visible": visible]
        if let language = language { result["language"] = language.rawValue }
        if let insets = insets { result["insets"] = insets.json }
        if let text = prefillMessage, !text.isEmpty { result["prefill_message"] = String(text.prefix(1000)) }
        if debug { result["debug"] = true }
        return result
    }
}

enum BridgeOutbound: Equatable {
    case initialize(InitPayload)
    case visibility(Bool)
    case setLanguage(Soft10Language)
    case prefillMessage(String)
    case setInsets(BridgeInsets)
    case ping(id: String)

    var type: String {
        switch self {
        case .initialize: return "init"
        case .visibility: return "visibility"
        case .setLanguage: return "set_language"
        case .prefillMessage: return "prefill_message"
        case .setInsets: return "set_insets"
        case .ping: return "ping"
        }
    }

    var data: [String: Any] {
        switch self {
        case .initialize(let payload): return payload.json
        case .visibility(let visible): return ["visible": visible]
        case .setLanguage(let language): return ["language": language.rawValue]
        case .prefillMessage(let text): return ["text": String(text.prefix(1000))]
        case .setInsets(let insets): return insets.json
        case .ping: return [:]
        }
    }

    var id: String? {
        if case .ping(let id) = self { return id }
        return nil
    }
}

// MARK: - Web to native

enum BridgeInbound: Equatable {
    case ready(protocolVersion: Int, widgetVersion: String)
    case closeRequested
    case unreadCount(Int)
    case messageReceived(Soft10Message)
    case conversationStarted(conversationId: String)
    case visitorToken(String)
    case openURL(String)
    case error(code: String, message: String?)
    case pong(id: String?)
    case log(level: String, message: String)
}

enum BridgeDecodeResult: Equatable {
    case message(BridgeInbound)
    /// Unknown type, malformed envelope or malformed data: ignored (forward compatible).
    case ignored
    /// A `v` this SDK does not speak.
    case unsupportedVersion(Int?)
}

enum BridgeCodec {
    // MARK: encode

    /// The envelope as a compact JSON string.
    static func encode(_ message: BridgeOutbound) -> String {
        var envelope: [String: Any] = ["v": bridgeProtocolVersion, "type": message.type, "data": message.data]
        if let id = message.id { envelope["id"] = id }
        let data = (try? JSONSerialization.data(withJSONObject: envelope, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    /// JavaScript that hands the envelope to the page. Safe to evaluate even before the page defined its bridge.
    static func javascript(forEnvelopeJSON json: String) -> String {
        // U+2028 and U+2029 are legal in JSON but break older JavaScript engines when used in a literal.
        let escaped = json
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
        return "window.Soft10LiveChat && window.Soft10LiveChat.receive(\(escaped));"
    }

    // MARK: decode

    static func decode(_ raw: String) -> BridgeDecodeResult {
        guard let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let envelope = object as? [String: Any],
              let type = envelope["type"] as? String else { return .ignored }
        guard let version = intValue(envelope["v"]) else { return .unsupportedVersion(nil) }
        guard version == bridgeProtocolVersion else { return .unsupportedVersion(version) }
        let body = envelope["data"] as? [String: Any] ?? [:]

        switch type {
        case "ready":
            return .message(.ready(
                protocolVersion: intValue(body["protocol"]) ?? bridgeProtocolVersion,
                widgetVersion: body["widget_version"] as? String ?? ""
            ))
        case "close_requested":
            return .message(.closeRequested)
        case "unread_count":
            guard let count = intValue(body["count"]), count >= 0 else { return .ignored }
            return .message(.unreadCount(count))
        case "message_received":
            guard let id = stringValue(body["id"]),
                  let conversationId = stringValue(body["conversation_id"]),
                  let fromRaw = body["from"] as? String,
                  let from = Soft10Message.Sender(rawValue: fromRaw) else { return .ignored }
            return .message(.messageReceived(Soft10Message(
                id: id,
                conversationId: conversationId,
                preview: body["preview"] as? String ?? "",
                from: from,
                at: body["at"] as? String ?? ""
            )))
        case "conversation_started":
            guard let conversationId = stringValue(body["conversation_id"]) else { return .ignored }
            return .message(.conversationStarted(conversationId: conversationId))
        case "visitor_token":
            guard let token = body["token"] as? String, !token.isEmpty else { return .ignored }
            return .message(.visitorToken(token))
        case "open_url":
            guard let url = body["url"] as? String else { return .ignored }
            return .message(.openURL(url))
        case "error":
            guard let code = body["code"] as? String else { return .ignored }
            return .message(.error(code: code, message: body["message"] as? String))
        case "pong":
            return .message(.pong(id: stringValue(envelope["id"])))
        case "log":
            guard let message = body["message"] as? String else { return .ignored }
            return .message(.log(level: body["level"] as? String ?? "debug", message: message))
        default:
            return .ignored
        }
    }

    // MARK: helpers

    private static func intValue(_ value: Any?) -> Int? {
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            let double = number.doubleValue
            return double.rounded() == double ? number.intValue : nil
        }
        return nil
    }

    private static func stringValue(_ value: Any?) -> String? {
        if let string = value as? String, !string.isEmpty { return string }
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return number.stringValue }
        return nil
    }
}
