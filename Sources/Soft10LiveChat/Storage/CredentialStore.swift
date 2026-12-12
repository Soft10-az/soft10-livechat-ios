import Foundation

/// The identity the app signed in with, kept so the SDK can re-identify silently after `SESSION_INVALID`.
struct StoredIdentity: Codable, Equatable {
    var userId: String
    var userHash: String
}

/// All persisted SDK state. Tokens, user id and hash live in the secure store (Keychain);
/// the install id lives in plain app storage so it dies with the installation.
final class CredentialStore {
    private let secure: SecureStore
    private let plain: KeyValueStore
    private let widgetId: String

    init(secure: SecureStore, plain: KeyValueStore, widgetId: String) {
        self.secure = secure
        self.plain = plain
        self.widgetId = widgetId
    }

    private func key(_ name: String) -> String { "\(name).\(widgetId)" }

    /// A random UUID created once per installation.
    var installId: String {
        let storageKey = "io.soft10.livechat.install_id"
        if let existing = plain.string(forKey: storageKey), existing.count >= 8 { return existing }
        let created = UUID().uuidString.lowercased()
        plain.setString(created, forKey: storageKey)
        return created
    }

    /// The `lcs_...` session token of the signed-in user.
    var sessionToken: String? {
        get { secure.string(forKey: key("session_token")) }
        set { secure.setString(newValue, forKey: key("session_token")) }
    }

    /// The anonymous visitor token (64 hex) handed over by the page.
    var anonymousToken: String? {
        get { secure.string(forKey: key("anonymous_token")) }
        set { secure.setString(newValue, forKey: key("anonymous_token")) }
    }

    var identity: StoredIdentity? {
        get {
            guard let text = secure.string(forKey: key("identity")),
                  let data = text.data(using: .utf8) else { return nil }
            return try? JSONDecoder().decode(StoredIdentity.self, from: data)
        }
        set {
            guard let value = newValue, let data = try? JSONEncoder().encode(value) else {
                secure.setString(nil, forKey: key("identity"))
                return
            }
            secure.setString(String(decoding: data, as: UTF8.self), forKey: key("identity"))
        }
    }

    /// Forget everything tied to a user, including the anonymous token (logout).
    func clearAll() {
        sessionToken = nil
        anonymousToken = nil
        identity = nil
    }
}
