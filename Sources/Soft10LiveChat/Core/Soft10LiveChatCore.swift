import Foundation
#if canImport(Combine)
import Combine
#endif

/// What the core needs from the chat screen. Implemented by the view controller.
protocol ChatSurface: AnyObject {
    /// Reload the embed page (credential changed). The page answers the new `ready` with `init`.
    func reloadPage()
    /// Send a bridge message to the page.
    func sendBridge(_ message: BridgeOutbound)
    /// Close the chat screen.
    func dismissChat()
}

struct CoreConfiguration: Equatable {
    var widgetId: String
    var baseURL: URL
    /// Explicit language from `configure` or `setLanguage`; nil means "device language, else the widget's".
    var language: Soft10Language?
    var unreadPollInterval: TimeInterval
    var debug: Bool
}

enum UnreadPolling {
    static let defaultInterval: TimeInterval = 60
    static let minimumInterval: TimeInterval = 30

    /// 0 (or negative) turns polling off; anything else is at least 30 seconds.
    static func normalize(_ value: TimeInterval) -> TimeInterval {
        guard value.isFinite else { return defaultInterval }
        if value <= 0 { return 0 }
        return max(minimumInterval, value)
    }
}

/// The SDK engine: configuration, identity state machine, unread count, events.
/// Free of UIKit; every collaborator is injectable so the logic is unit tested.
/// Safe to call from any thread: state is lock protected, listeners run on the main thread.
final class Soft10LiveChatCore {
    static let shared = Soft10LiveChatCore()

    /// At most one automatic silent re-identify per this many seconds (design doc section 7).
    static let autoReidentifyInterval: TimeInterval = 60

    // Collaborators
    private let transport: HTTPTransport
    private let secureStore: SecureStore
    private let plainStore: KeyValueStore
    private let deviceInfo: () -> DeviceInfo
    private let now: () -> Date
    private let deliver: (@escaping () -> Void) -> Void
    private let devicePreferredLanguages: () -> [String]
    let logger = SDKLogger()

    // State (guarded by `lock`)
    private let lock = NSLock()
    private var context: (config: CoreConfiguration, store: CredentialStore, rest: RestClient)?
    private var unreadValue = 0
    private weak var surface: ChatSurface?
    private var appActive = true
    private var epoch = 0
    private var lastAutoReidentify: Date?
    private var rateLimitedUntil: Date?
    private var publishedIdentity: Soft10IdentityState = .anonymous
    private var pollTask: Task<Void, Never>?
    private var eventListeners: [Int: (Soft10LiveChatEvent) -> Void] = [:]
    private var unreadListeners: [Int: (Int) -> Void] = [:]
    private var nextListenerId = 0

    #if canImport(Combine)
    private let eventSubject = PassthroughSubject<Soft10LiveChatEvent, Never>()
    private let unreadSubject = CurrentValueSubject<Int, Never>(0)
    var eventPublisher: AnyPublisher<Soft10LiveChatEvent, Never> { eventSubject.eraseToAnyPublisher() }
    var unreadCountPublisher: AnyPublisher<Int, Never> { unreadSubject.removeDuplicates().eraseToAnyPublisher() }
    #endif

    init(
        transport: HTTPTransport? = nil,
        secureStore: SecureStore? = nil,
        plainStore: KeyValueStore? = nil,
        deviceInfo: @escaping () -> DeviceInfo = { DeviceInfo.current() },
        now: @escaping () -> Date = Date.init,
        devicePreferredLanguages: @escaping () -> [String] = { Locale.preferredLanguages },
        deliver: ((@escaping () -> Void) -> Void)? = nil
    ) {
        self.transport = transport ?? URLSessionTransport()
        self.secureStore = secureStore ?? KeychainStore()
        self.plainStore = plainStore ?? UserDefaultsStore()
        self.deviceInfo = deviceInfo
        self.now = now
        self.devicePreferredLanguages = devicePreferredLanguages
        self.deliver = deliver ?? { work in
            if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
        }
    }

    // MARK: - Locking helper

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    // MARK: - Configure

    @discardableResult
    func configure(widgetId: String, baseURL: URL?, language: Soft10Language?, unreadPollInterval: TimeInterval, debug: Bool) -> Bool {
        logger.enabled = debug
        guard EmbedURL.isValidWidgetId(widgetId) else {
            emit(.error(Soft10LiveChatError(code: .invalidArgument, message: "Invalid widget id")))
            return false
        }
        let rawBase = baseURL ?? SDKInfo.defaultBaseURL
        guard let base = EmbedURL.normalizedBaseURL(rawBase) else {
            emit(.error(Soft10LiveChatError(code: .invalidArgument, message: "baseUrl must be an http or https URL")))
            return false
        }
        let config = CoreConfiguration(
            widgetId: widgetId,
            baseURL: base,
            language: language,
            unreadPollInterval: UnreadPolling.normalize(unreadPollInterval),
            debug: debug
        )
        let store = CredentialStore(secure: secureStore, plain: plainStore, widgetId: widgetId)
        let rest = RestClient(baseURL: base, widgetId: widgetId, transport: transport)
        locked {
            context = (config, store, rest)
            epoch += 1
            rateLimitedUntil = nil
            unreadValue = 0
            publishedIdentity = Self.state(of: store)
        }
        setUnreadNotifying(0, force: false)
        logger.log("configured widget \(widgetId) at \(base.absoluteString)")
        updatePolling()
        Task { [weak self] in await self?.refreshUnread() }
        return true
    }

    var isConfigured: Bool { locked { context != nil } }
    var configuration: CoreConfiguration? { locked { context?.config } }

    func setDebugLogging(_ enabled: Bool) {
        logger.enabled = enabled
        locked { if var ctx = context { ctx.config.debug = enabled; context = ctx } }
    }

    /// Effective page language: explicit setting, else a supported device language, else nil (widget default).
    var effectiveLanguage: Soft10Language? {
        locked { context?.config.language } ?? Soft10Language.fromDevice(devicePreferredLanguages())
    }

    func setLanguage(_ language: Soft10Language) {
        locked { if var ctx = context { ctx.config.language = language; context = ctx } }
        currentSurface?.sendBridge(.setLanguage(language))
    }

    func embedURL() -> URL? {
        guard let config = configuration else { return nil }
        return EmbedURL.make(baseURL: config.baseURL, widgetId: config.widgetId, language: effectiveLanguage)
    }

    // MARK: - Identity state

    private static func state(of store: CredentialStore) -> Soft10IdentityState {
        if store.sessionToken != nil, let identity = store.identity { return .identified(userId: identity.userId) }
        return .anonymous
    }

    var identityState: Soft10IdentityState {
        guard let store = locked({ context?.store }) else { return .anonymous }
        return Self.state(of: store)
    }

    var isIdentified: Bool {
        if case .identified = identityState { return true }
        return false
    }

    var userId: String? {
        if case .identified(let id) = identityState { return id }
        return nil
    }

    /// Emits `identityChanged` when the state differs from what was last published.
    private func publishIdentityState() {
        let current = identityState
        let changed: Bool = locked {
            if publishedIdentity == current { return false }
            publishedIdentity = current
            return true
        }
        if changed { emit(.identityChanged(current)) }
    }

    static func validate(_ identity: Soft10Identity) -> Soft10LiveChatError? {
        let id = identity.userId
        if id.isEmpty || id.count > 191 {
            return Soft10LiveChatError(code: .invalidArgument, message: "userId must be 1 to 191 characters")
        }
        if id.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
            return Soft10LiveChatError(code: .invalidArgument, message: "userId must not contain control characters")
        }
        let hash = identity.userHash
        let isHex = hash.unicodeScalars.allSatisfy {
            ($0.value >= 48 && $0.value <= 57) || ($0.value >= 65 && $0.value <= 70) || ($0.value >= 97 && $0.value <= 102)
        }
        if hash.count != 64 || !isHex {
            return Soft10LiveChatError(code: .invalidArgument, message: "userHash must be 64 hex characters")
        }
        if let attributes = identity.attributes {
            if attributes.count > 20 {
                return Soft10LiveChatError(code: .invalidArgument, message: "attributes allows at most 20 keys")
            }
            for (key, value) in attributes {
                let keyOk = !key.isEmpty && key.count <= 40 && key.unicodeScalars.allSatisfy {
                    ($0.value >= 97 && $0.value <= 122) || ($0.value >= 48 && $0.value <= 57) || $0 == "_"
                }
                if !keyOk {
                    return Soft10LiveChatError(code: .invalidArgument, message: "attribute keys must match [a-z0-9_]{1,40}")
                }
                if case .string(let text) = value, text.count > 255 {
                    return Soft10LiveChatError(code: .invalidArgument, message: "attribute values are limited to 255 characters")
                }
            }
        }
        return nil
    }

    // MARK: - identify / logout

    func identify(_ identity: Soft10Identity) async throws {
        guard let ctx = locked({ context }) else {
            throw Soft10LiveChatError(code: .notConfigured, message: "Call Soft10LiveChat.configure first")
        }
        if let invalid = Self.validate(identity) { throw invalid }

        let myEpoch: Int = locked { epoch += 1; return epoch }
        let store = ctx.store
        let stored = store.identity
        let sameUser = stored?.userId == identity.userId
        let previousState = Self.state(of: store)
        let hadSession = store.sessionToken != nil
        let request = IdentifyRequest(
            identity: identity,
            installId: store.installId,
            device: deviceInfo(),
            sessionToken: sameUser ? store.sessionToken : nil,
            anonymousToken: (stored == nil || sameUser) ? store.anonymousToken : nil
        )
        logger.log("identify user \(identity.userId) (same user: \(sameUser), session: \(SDKLogger.redact(request.sessionToken)))")

        let result: Result<IdentifyResult, Soft10LiveChatError> = await withCheckedContinuation { continuation in
            ctx.rest.identify(request) { continuation.resume(returning: $0) }
        }
        // Superseded by a newer identify, a logout or a reconfigure: drop the result.
        guard locked({ epoch }) == myEpoch, locked({ context?.store === store }) else { return }

        switch result {
        case .success(let ok):
            store.sessionToken = ok.sessionToken
            store.identity = StoredIdentity(userId: identity.userId, userHash: identity.userHash)
            store.anonymousToken = nil
            let userChanged: Bool = {
                if case .identified(let id) = previousState { return id != identity.userId }
                return true
            }()
            publishIdentityState()
            if ok.rotated || userChanged || !hadSession { currentSurface?.reloadPage() }
            Task { [weak self] in await self?.refreshUnread() }
        case .failure(let error):
            if error.code == .invalidUserHash {
                store.identity = nil
                store.sessionToken = nil
                publishIdentityState()
                if hadSession { currentSurface?.reloadPage() }
            }
            throw error
        }
    }

    func logout() async {
        guard let ctx = locked({ context }) else { return }
        locked { epoch += 1 }
        let token = ctx.store.sessionToken
        ctx.store.clearAll()
        logger.log("logout (session: \(SDKLogger.redact(token)))")
        publishIdentityState()
        setUnreadNotifying(0, force: false)
        currentSurface?.reloadPage()
        if let token = token {
            // Best effort: the local state is already cleared.
            let _: Result<Bool, Soft10LiveChatError> = await withCheckedContinuation { continuation in
                ctx.rest.logout(sessionToken: token) { continuation.resume(returning: $0) }
            }
        }
    }

    /// SESSION_INVALID from a REST call or from the page: drop the session and re-identify once if possible.
    func handleSessionInvalid() async {
        guard let ctx = locked({ context }) else { return }
        guard ctx.store.sessionToken != nil else { return }
        ctx.store.sessionToken = nil
        emit(.error(Soft10LiveChatError(code: .sessionInvalid, message: "The chat session is no longer valid")))
        await reidentifyFromStoredIdentityIfAllowed()
        publishIdentityState()
    }

    /// Silent re-identify with the stored user id and hash, at most once per `autoReidentifyInterval`.
    /// Always leaves a reloaded page (as the new user or as anonymous).
    @discardableResult
    private func reidentifyFromStoredIdentityIfAllowed() async -> Bool {
        guard let ctx = locked({ context }) else { return false }
        let allowed: Bool = locked {
            if let last = lastAutoReidentify, now().timeIntervalSince(last) < Self.autoReidentifyInterval { return false }
            lastAutoReidentify = now()
            return true
        }
        guard allowed, let stored = ctx.store.identity else {
            currentSurface?.reloadPage()
            return false
        }
        do {
            try await identify(Soft10Identity(userId: stored.userId, userHash: stored.userHash))
            return true
        } catch {
            currentSurface?.reloadPage()
            return false
        }
    }

    // MARK: - Unread

    var unreadCount: Int { locked { unreadValue } }

    @discardableResult
    func refreshUnread() async -> Int {
        guard let ctx = locked({ context }) else { return unreadCount }
        // While the chat is on screen the page reports its own count.
        if locked({ surface != nil }) { return unreadCount }
        if let until = locked({ rateLimitedUntil }), now() < until { return unreadCount }

        let credential = ctx.store.sessionToken ?? ctx.store.anonymousToken
        let result: Result<UnreadResult, Soft10LiveChatError> = await withCheckedContinuation { continuation in
            ctx.rest.unread(credential: credential) { continuation.resume(returning: $0) }
        }
        // The credential changed while the request was in flight: the answer belongs to someone else.
        guard locked({ context?.store === ctx.store }), (ctx.store.sessionToken ?? ctx.store.anonymousToken) == credential else {
            return unreadCount
        }
        switch result {
        case .success(let value):
            setUnreadNotifying(value.count, force: false)
        case .failure(let error):
            switch error.code {
            case .sessionInvalid:
                await handleSessionInvalid()
            case .rateLimited:
                let wait = error.retryAfter ?? UnreadPolling.defaultInterval
                locked { rateLimitedUntil = now().addingTimeInterval(wait) }
            case .mobileSdkDisabled, .widgetUnavailable:
                emit(.error(error))
            default:
                logger.log("unread failed: \(error.description)")
            }
        }
        return unreadCount
    }

    private func setUnreadNotifying(_ count: Int, force: Bool) {
        let changed: Bool = locked {
            if unreadValue == count && !force { return false }
            unreadValue = count
            return true
        }
        guard changed else { return }
        emitUnread(count)
        emit(.unreadCountChanged(count))
    }

    // MARK: - Lifecycle

    func setAppActive(_ active: Bool) {
        locked { appActive = active }
        updatePolling()
        guard let surface = locked({ self.surface }) else {
            if active {
                Task { [weak self] in
                    await self?.refreshUnread()
                    await self?.retryIdentifyIfNeeded()
                }
            }
            return
        }
        surface.sendBridge(.visibility(active))
    }

    var isAppActive: Bool { locked { appActive } }

    /// The chat screen appeared.
    func surfaceDidAppear(_ newSurface: ChatSurface) {
        locked { surface = newSurface }
        updatePolling()
        emit(.shown)
    }

    /// The chat screen is gone.
    func surfaceDidDisappear(_ old: ChatSurface) {
        let wasCurrent: Bool = locked {
            guard surface === old else { return false }
            surface = nil
            return true
        }
        guard wasCurrent else { return }
        updatePolling()
        emit(.hidden)
        Task { [weak self] in await self?.refreshUnread() }
    }

    private var currentSurface: ChatSurface? { locked { surface } }

    var isShown: Bool { locked { surface != nil } }
    func dismissChat() { locked({ surface })?.dismissChat() }

    /// After the app comes back: if a stored identity has no session (an earlier recovery failed), try again.
    private func retryIdentifyIfNeeded() async {
        guard let ctx = locked({ context }), ctx.store.identity != nil, ctx.store.sessionToken == nil else { return }
        await reidentifyFromStoredIdentityIfAllowed()
        publishIdentityState()
    }

    // MARK: - Polling

    private func updatePolling() {
        let task: Task<Void, Never>? = locked {
            pollTask?.cancel()
            pollTask = nil
            guard let config = context?.config, config.unreadPollInterval > 0, appActive, surface == nil else { return nil }
            let interval = config.unreadPollInterval
            let created = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                    if Task.isCancelled { break }
                    await self?.refreshUnread()
                }
            }
            pollTask = created
            return created
        }
        _ = task
    }

    var isPolling: Bool { locked { pollTask != nil } }

    // MARK: - Bridge hooks (called by the chat screen)

    func makeInitPayload(visible: Bool, insets: BridgeInsets?, prefill: String?) -> InitPayload {
        let credential: BridgeCredential
        if let store = locked({ context?.store }) {
            if let session = store.sessionToken {
                credential = BridgeCredential(kind: .session, token: session)
            } else if let anonymous = store.anonymousToken {
                credential = BridgeCredential(kind: .visitor, token: anonymous)
            } else {
                credential = .none
            }
        } else {
            credential = .none
        }
        return InitPayload(
            credential: credential,
            language: effectiveLanguage,
            visible: visible,
            insets: insets,
            prefillMessage: prefill,
            debug: logger.enabled
        )
    }

    /// Handles a decoded message from the page. `open_url` is handled by the screen (it needs UIKit).
    func handleBridge(_ message: BridgeInbound) {
        switch message {
        case .ready, .openURL, .pong:
            break
        case .closeRequested:
            dismissChat()
        case .unreadCount(let count):
            setUnreadNotifying(count, force: false)
        case .messageReceived(let value):
            emit(.messageReceived(value))
        case .conversationStarted(let id):
            emit(.conversationStarted(conversationId: id))
        case .visitorToken(let token):
            if let store = locked({ context?.store }), store.sessionToken == nil, Self.isVisitorToken(token) {
                store.anonymousToken = token.lowercased()
            }
        case .error(let code, let text):
            handlePageError(code: code, message: text)
        case .log(let level, let text):
            logger.log("[page \(level)] \(text)")
        }
    }

    func handleUnsupportedVersion(_ version: Int?) {
        logger.log("page speaks unsupported protocol version \(version.map(String.init) ?? "?")")
        emit(.error(Soft10LiveChatError(code: .unsupportedProtocol, message: "The chat page uses a bridge protocol this SDK does not support. Update the SDK.")))
    }

    private func handlePageError(code: String, message: String?) {
        switch code {
        case "session_invalid":
            Task { [weak self] in await self?.handleSessionInvalid() }
        case "mobile_sdk_disabled":
            emit(.error(Soft10LiveChatError(code: .mobileSdkDisabled, message: message ?? "Mobile apps are not allowed for this widget")))
            dismissChat()
        case "widget_unavailable":
            emit(.error(Soft10LiveChatError(code: .widgetUnavailable, message: message ?? "The widget is unavailable")))
            dismissChat()
        case "unsupported_protocol":
            emit(.error(Soft10LiveChatError(code: .unsupportedProtocol, message: message ?? "Unsupported bridge protocol")))
        default:
            logger.log("unknown page error code \(code)")
        }
    }

    /// Reports a failure of a fire-and-forget call as an `error` event.
    func addErrorForwarding(_ error: Soft10LiveChatError) { emit(.error(error)) }

    func reportNotConfigured() {
        emit(.error(Soft10LiveChatError(code: .notConfigured, message: "Call Soft10LiveChat.configure first")))
    }

    /// Emitted by the screen when the page never sent `ready`.
    func reportPageTimeout() {
        emit(.error(Soft10LiveChatError(code: .network, message: "The chat page did not load")))
    }

    static func isVisitorToken(_ value: String) -> Bool {
        value.count == 64 && value.unicodeScalars.allSatisfy {
            ($0.value >= 48 && $0.value <= 57) || ($0.value >= 65 && $0.value <= 70) || ($0.value >= 97 && $0.value <= 102)
        }
    }

    // MARK: - Listeners and events

    func addEventListener(_ listener: @escaping (Soft10LiveChatEvent) -> Void) -> Soft10Subscription {
        let id: Int = locked { nextListenerId += 1; eventListeners[nextListenerId] = listener; return nextListenerId }
        return Soft10Subscription { [weak self] in self?.locked { self?.eventListeners[id] = nil } }
    }

    func addUnreadCountListener(_ listener: @escaping (Int) -> Void) -> Soft10Subscription {
        let id: Int = locked { nextListenerId += 1; unreadListeners[nextListenerId] = listener; return nextListenerId }
        return Soft10Subscription { [weak self] in self?.locked { self?.unreadListeners[id] = nil } }
    }

    private func emit(_ event: Soft10LiveChatEvent) {
        let listeners = locked { Array(eventListeners.values) }
        logger.log("event \(event)")
        deliver { [weak self] in
            listeners.forEach { $0(event) }
            #if canImport(Combine)
            self?.eventSubject.send(event)
            #endif
        }
    }

    private func emitUnread(_ count: Int) {
        let listeners = locked { Array(unreadListeners.values) }
        deliver { [weak self] in
            listeners.forEach { $0(count) }
            #if canImport(Combine)
            self?.unreadSubject.send(count)
            #endif
        }
    }
}
