import Foundation
#if canImport(Combine)
import Combine
#endif
#if canImport(UIKit)
import UIKit
#endif

/// Soft10 Live Chat for iOS.
///
/// The SDK shows your Soft10 live chat widget full screen and adds identify, logout, an unread
/// badge and events. Every method may be called from any thread; listeners run on the main thread.
///
/// ```swift
/// Soft10LiveChat.configure(widgetId: "lc_...")
/// Soft10LiveChat.identify(Soft10Identity(userId: user.id, userHash: user.soft10UserHash, name: user.name))
/// Soft10LiveChat.present(from: self)
/// ```
public enum Soft10LiveChat {
    private static var core: Soft10LiveChatCore { .shared }

    /// SDK version, also sent as `sdk_version` and in the user agent.
    public static var version: String { SDKInfo.version }

    // MARK: - Configure

    /// Call once at launch, before any other method.
    ///
    /// - Parameters:
    ///   - widgetId: the widget id from the panel (`lc_...`).
    ///   - baseUrl: backend host, default `https://backend-chat.soft10.az`.
    ///   - language: page language; default is the device language if supported, else the widget's.
    ///   - unreadPollInterval: seconds between unread checks while the chat is hidden. Default 60, minimum 30, 0 turns polling off.
    ///   - debug: log to the unified log (subsystem `io.soft10.livechat`). Tokens are never logged in full.
    public static func configure(
        widgetId: String,
        baseUrl: URL? = nil,
        language: Soft10Language? = nil,
        unreadPollInterval: TimeInterval = 60,
        debug: Bool = false
    ) {
        let accepted = core.configure(
            widgetId: widgetId,
            baseURL: baseUrl,
            language: language,
            unreadPollInterval: unreadPollInterval,
            debug: debug
        )
        if accepted { PlatformSupport.startObservingLifecycle(core) }
    }

    // MARK: - Identity

    /// Signs in a user. `identity.userHash` must come from your server (HMAC-SHA256 of the user id).
    public static func identify(_ identity: Soft10Identity) async throws {
        try await core.identify(identity)
    }

    /// Fire and forget. Failures arrive as `.error` events.
    public static func identify(_ identity: Soft10Identity) {
        Task {
            do { try await core.identify(identity) } catch {
                core.reportError(error)
            }
        }
    }

    /// Completion handler variant. The handler runs on the main thread.
    public static func identify(_ identity: Soft10Identity, completion: @escaping (Result<Void, Soft10LiveChatError>) -> Void) {
        Task {
            let result: Result<Void, Soft10LiveChatError>
            do { try await core.identify(identity); result = .success(()) } catch {
                result = .failure(Soft10LiveChatError.wrap(error))
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    /// Signs the user out and returns to a fresh anonymous visitor. Never fails from the app's point of view.
    public static func logout() async {
        await core.logout()
    }

    public static func logout() {
        Task { await core.logout() }
    }

    public static func logout(completion: @escaping () -> Void) {
        Task {
            await core.logout()
            DispatchQueue.main.async { completion() }
        }
    }

    /// True while a signed-in session is stored.
    public static var isIdentified: Bool { core.isIdentified }
    /// The signed-in user id, or nil when anonymous.
    public static var userId: String? { core.userId }

    // MARK: - Show and hide

    /// Closes the chat if it is open.
    public static func hide() {
        core.dismissChat()
    }

    /// True while the chat screen is on screen.
    public static var isShown: Bool { core.isShown }

    // MARK: - Unread

    /// The last known unread count.
    public static var unreadCount: Int { core.unreadCount }

    /// Asks the server for the current count. Returns the last known value if the call fails.
    @discardableResult
    public static func refreshUnreadCount() async -> Int {
        await core.refreshUnread()
    }

    public static func refreshUnreadCount(completion: @escaping (Int) -> Void) {
        Task {
            let count = await core.refreshUnread()
            DispatchQueue.main.async { completion(count) }
        }
    }

    /// Calls `listener` on the main thread whenever the unread count changes.
    @discardableResult
    public static func addUnreadCountListener(_ listener: @escaping (Int) -> Void) -> Soft10Subscription {
        core.addUnreadCountListener(listener)
    }

    // MARK: - Events

    /// Calls `listener` on the main thread for every event.
    @discardableResult
    public static func addEventListener(_ listener: @escaping (Soft10LiveChatEvent) -> Void) -> Soft10Subscription {
        core.addEventListener(listener)
    }

    #if canImport(Combine)
    /// Combine publisher of all events (delivered on the main thread).
    public static var eventPublisher: AnyPublisher<Soft10LiveChatEvent, Never> { core.eventPublisher }
    /// Combine publisher of the unread count (distinct values, delivered on the main thread).
    public static var unreadCountPublisher: AnyPublisher<Int, Never> { core.unreadCountPublisher }
    #endif

    // MARK: - Settings

    /// Changes the page language at runtime.
    public static func setLanguage(_ language: Soft10Language) {
        core.setLanguage(language)
    }

    public static func setDebugLogging(_ enabled: Bool) {
        core.setDebugLogging(enabled)
    }
}

extension Soft10LiveChatError {
    static func wrap(_ error: Error) -> Soft10LiveChatError {
        if let known = error as? Soft10LiveChatError { return known }
        return Soft10LiveChatError(code: .network, message: error.localizedDescription)
    }
}

extension Soft10LiveChatCore {
    func reportError(_ error: Error) {
        let wrapped = Soft10LiveChatError.wrap(error)
        addErrorForwarding(wrapped)
    }
}
