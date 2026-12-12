import XCTest
@testable import Soft10LiveChat

final class CoreConfigureTests: XCTestCase {
    func testNotConfiguredCallsFail() async {
        let h = CoreHarness(configure: false)
        do {
            try await h.core.identify(h.alice())
            XCTFail("should throw")
        } catch let error as Soft10LiveChatError {
            XCTAssertEqual(error.code, .notConfigured)
        } catch { XCTFail("unexpected \(error)") }
        XCTAssertNil(h.core.embedURL())
        let count = await h.core.refreshUnread()
        XCTAssertEqual(count, 0)
        XCTAssertTrue(h.transport.requests.isEmpty)
    }

    func testInvalidWidgetIdEmitsAnErrorAndStaysUnconfigured() {
        let h = CoreHarness(configure: false)
        XCTAssertFalse(h.core.configure(widgetId: "bad id", baseURL: nil, language: nil, unreadPollInterval: 60, debug: false))
        XCTAssertFalse(h.core.isConfigured)
        XCTAssertEqual(h.events.events, [.error(Soft10LiveChatError(code: .invalidArgument, message: "Invalid widget id"))])
    }

    func testInvalidBaseURLIsRejected() {
        let h = CoreHarness(configure: false)
        XCTAssertFalse(h.core.configure(widgetId: testWidget, baseURL: URL(string: "ftp://x.y")!, language: nil, unreadPollInterval: 60, debug: false))
    }

    func testDefaultBaseURLAndDeviceLanguageInEmbedURL() {
        let h = CoreHarness(preferredLanguages: ["tr-TR"])
        let url = h.core.embedURL()?.absoluteString ?? ""
        XCTAssertTrue(url.hasPrefix("https://backend-chat.soft10.az/widget/mobile?"), url)
        XCTAssertTrue(url.contains("lang=tr"))
    }

    func testExplicitLanguageBeatsDeviceLanguageAndSetLanguageChangesIt() {
        let h = CoreHarness(preferredLanguages: ["tr-TR"], configure: false)
        h.core.configure(widgetId: testWidget, baseURL: nil, language: .ru, unreadPollInterval: 0, debug: false)
        XCTAssertEqual(h.core.effectiveLanguage, .ru)
        let surface = FakeSurface()
        h.core.surfaceDidAppear(surface)
        h.core.setLanguage(.az)
        XCTAssertEqual(h.core.effectiveLanguage, .az)
        XCTAssertEqual(surface.sent, [.setLanguage(.az)])
    }

    func testUnsupportedDeviceLanguageMeansWidgetDefault() {
        let h = CoreHarness(preferredLanguages: ["de-DE"])
        XCTAssertNil(h.core.effectiveLanguage)
        XCTAssertFalse(h.core.embedURL()!.absoluteString.contains("lang="))
    }

    func testPollIntervalNormalisation() {
        XCTAssertEqual(UnreadPolling.normalize(0), 0)
        XCTAssertEqual(UnreadPolling.normalize(-5), 0)
        XCTAssertEqual(UnreadPolling.normalize(10), 30)
        XCTAssertEqual(UnreadPolling.normalize(30), 30)
        XCTAssertEqual(UnreadPolling.normalize(90), 90)
        XCTAssertEqual(UnreadPolling.normalize(.nan), 60)
    }

    func testPollingStartsOnlyWhenEnabledActiveAndHidden() {
        let h = CoreHarness(configure: false)
        h.core.configure(widgetId: testWidget, baseURL: nil, language: nil, unreadPollInterval: 45, debug: false)
        XCTAssertTrue(h.core.isPolling)
        h.core.setAppActive(false)
        XCTAssertFalse(h.core.isPolling, "background stops polling")
        h.core.setAppActive(true)
        XCTAssertTrue(h.core.isPolling)
        let surface = FakeSurface()
        h.core.surfaceDidAppear(surface)
        XCTAssertFalse(h.core.isPolling, "no polling while the chat is open")
        h.core.surfaceDidDisappear(surface)
        XCTAssertTrue(h.core.isPolling)
        h.core.configure(widgetId: testWidget, baseURL: nil, language: nil, unreadPollInterval: 0, debug: false)
        XCTAssertFalse(h.core.isPolling, "0 turns polling off")
    }
}

final class IdentityTests: XCTestCase {
    func testValidation() {
        XCTAssertNil(Soft10LiveChatCore.validate(Soft10Identity(userId: "42", userHash: validHash)))
        XCTAssertNil(Soft10LiveChatCore.validate(Soft10Identity(userId: "42", userHash: String(repeating: "A", count: 64))), "uppercase hex is accepted")
        XCTAssertEqual(Soft10LiveChatCore.validate(Soft10Identity(userId: "", userHash: validHash))?.code, .invalidArgument)
        XCTAssertEqual(Soft10LiveChatCore.validate(Soft10Identity(userId: String(repeating: "x", count: 192), userHash: validHash))?.code, .invalidArgument)
        XCTAssertEqual(Soft10LiveChatCore.validate(Soft10Identity(userId: "a\nb", userHash: validHash))?.code, .invalidArgument)
        XCTAssertEqual(Soft10LiveChatCore.validate(Soft10Identity(userId: "42", userHash: "abc"))?.code, .invalidArgument)
        XCTAssertEqual(Soft10LiveChatCore.validate(Soft10Identity(userId: "42", userHash: String(repeating: "z", count: 64)))?.code, .invalidArgument)
        XCTAssertEqual(Soft10LiveChatCore.validate(Soft10Identity(userId: "42", userHash: validHash, attributes: ["Bad Key": "x"]))?.code, .invalidArgument)
        let tooMany = Dictionary(uniqueKeysWithValues: (0..<21).map { ("k\($0)", Soft10AttributeValue.bool(true)) })
        XCTAssertEqual(Soft10LiveChatCore.validate(Soft10Identity(userId: "42", userHash: validHash, attributes: tooMany))?.code, .invalidArgument)
        XCTAssertEqual(Soft10LiveChatCore.validate(Soft10Identity(userId: "42", userHash: validHash, attributes: ["a": .string(String(repeating: "v", count: 256))]))?.code, .invalidArgument)
    }

    func testInvalidIdentityMakesNoRequest() async {
        let h = CoreHarness()
        _ = await h.core.refreshUnread()
        let before = h.transport.requests.count
        do { try await h.core.identify(Soft10Identity(userId: "42", userHash: "short")); XCTFail() } catch {}
        XCTAssertEqual(h.transport.requests.count, before)
    }

    func testIdentifyStoresTheSessionAndDropsTheAnonymousToken() async throws {
        let h = CoreHarness()
        h.store().anonymousToken = anonToken
        h.stubIdentifyOK()
        let surface = FakeSurface()
        h.core.surfaceDidAppear(surface)

        try await h.core.identify(h.alice())

        let store = h.store()
        XCTAssertEqual(store.sessionToken, sessionA)
        XCTAssertNil(store.anonymousToken)
        XCTAssertEqual(store.identity, StoredIdentity(userId: "42", userHash: validHash))
        XCTAssertTrue(h.core.isIdentified)
        XCTAssertEqual(h.core.userId, "42")
        XCTAssertEqual(h.events.events.filter { if case .identityChanged = $0 { return true } else { return false } }, [.identityChanged(.identified(userId: "42"))])
        XCTAssertEqual(surface.reloads, 1, "a loaded web view reloads")
        // The request carried the anonymous token (merge suggestion) but no session.
        let body = MockTransport.body(of: h.transport.requests(for: "POST /api/live-chat/sdk/identify")[0])
        XCTAssertEqual(body["anonymous_token"] as? String, anonToken)
        XCTAssertNil(body["session_token"])
        XCTAssertEqual((body["device"] as? [String: Any])?["install_id"] as? String, h.store().installId)
    }

    func testSameUserSendsTheStoredSessionAndKeepsTheTokenWithoutReload() async throws {
        let h = CoreHarness()
        h.stubIdentifyOK()
        try await h.core.identify(h.alice())
        let surface = FakeSurface()
        h.core.surfaceDidAppear(surface)
        h.stubIdentifyOK(rotated: false)   // queued second response
        try await h.core.identify(h.alice())

        let sent = h.transport.requests(for: "POST /api/live-chat/sdk/identify")
        XCTAssertEqual(MockTransport.body(of: sent[1])["session_token"] as? String, sessionA)
        XCTAssertEqual(surface.reloads, 0, "the token did not change")
        XCTAssertEqual(h.events.events.filter { if case .identityChanged = $0 { return true } else { return false } }.count, 1, "no duplicate identityChanged")
    }

    func testSwitchingUserForgetsTheOldSessionAndAnonymousToken() async throws {
        let h = CoreHarness()
        h.stubIdentifyOK(token: sessionA, userId: "42")
        try await h.core.identify(h.alice("42"))
        let surface = FakeSurface()
        h.core.surfaceDidAppear(surface)
        h.store().anonymousToken = anonToken
        h.transport.on("POST /api/live-chat/sdk/identify", json: MockTransport.ok(["session_token": sessionB, "rotated": true, "user_id": "43"]))
        try await h.core.identify(h.alice("43"))

        let body = MockTransport.body(of: h.transport.requests(for: "POST /api/live-chat/sdk/identify")[1])
        XCTAssertNil(body["session_token"])
        XCTAssertNil(body["anonymous_token"])
        XCTAssertEqual(h.store().sessionToken, sessionB)
        XCTAssertEqual(h.core.userId, "43")
        XCTAssertEqual(surface.reloads, 1)
        XCTAssertEqual(h.events.events.last, .identityChanged(.identified(userId: "43")))
    }

    func testInvalidUserHashForgetsTheStoredIdentityAndStaysAnonymous() async throws {
        let h = CoreHarness()
        h.stubIdentifyOK()
        try await h.core.identify(h.alice())
        h.transport.on("POST /api/live-chat/sdk/identify", status: 401, json: MockTransport.failure(status: 401, code: "INVALID_USER_HASH"))
        do { try await h.core.identify(h.alice()); XCTFail("should throw") } catch let error as Soft10LiveChatError {
            XCTAssertEqual(error.code, .invalidUserHash)
        }
        XCTAssertNil(h.store().identity)
        XCTAssertNil(h.store().sessionToken)
        XCTAssertFalse(h.core.isIdentified)
        XCTAssertEqual(h.events.events.last, .identityChanged(.anonymous))
    }

    func testNetworkFailureLeavesTheStateUntouched() async throws {
        let h = CoreHarness()
        h.stubIdentifyOK()
        try await h.core.identify(h.alice())
        h.transport.on("POST /api/live-chat/sdk/identify") { _ in .failure(URLError(.timedOut)) }
        do { try await h.core.identify(h.alice("43")); XCTFail() } catch let error as Soft10LiveChatError {
            XCTAssertEqual(error.code, .network)
        }
        XCTAssertEqual(h.store().sessionToken, sessionA)
        XCTAssertEqual(h.store().identity?.userId, "42")
        XCTAssertEqual(h.core.userId, "42")
    }

    func testLogoutClearsEverythingAndRevokesOnTheServer() async throws {
        let h = CoreHarness()
        h.stubIdentifyOK()
        h.transport.on("POST /api/live-chat/sdk/logout", json: MockTransport.ok(["revoked": true]))
        try await h.core.identify(h.alice())
        let surface = FakeSurface()
        h.core.surfaceDidAppear(surface)

        await h.core.logout()

        let store = h.store()
        XCTAssertNil(store.sessionToken); XCTAssertNil(store.anonymousToken); XCTAssertNil(store.identity)
        XCTAssertFalse(h.core.isIdentified)
        XCTAssertEqual(h.events.events.last, .identityChanged(.anonymous))
        XCTAssertEqual(surface.reloads, 1)
        XCTAssertEqual(h.core.unreadCount, 0)
        let logout = h.transport.requests(for: "POST /api/live-chat/sdk/logout")
        XCTAssertEqual(logout.count, 1)
        XCTAssertEqual(logout[0].value(forHTTPHeaderField: "visitor-token"), sessionA)
        XCTAssertEqual(h.core.makeInitPayload(visible: true, insets: nil, prefill: nil).credential, .none, "a fresh anonymous visitor after logout")
    }

    func testLogoutSucceedsLocallyWhenTheServerFails() async throws {
        let h = CoreHarness()
        h.stubIdentifyOK()
        try await h.core.identify(h.alice())
        h.transport.on("POST /api/live-chat/sdk/logout") { _ in .failure(URLError(.notConnectedToInternet)) }
        await h.core.logout()
        XCTAssertFalse(h.core.isIdentified)
        XCTAssertNil(h.store().sessionToken)
    }

    func testLogoutWhenAnonymousMakesNoServerCall() async {
        let h = CoreHarness()
        await h.core.logout()
        XCTAssertTrue(h.transport.requests(for: "POST /api/live-chat/sdk/logout").isEmpty)
    }

    func testLogoutDuringIdentifyWinsOverTheLateResponse() async throws {
        let h = CoreHarness()
        var logoutTask: Task<Void, Never>?
        h.transport.on("POST /api/live-chat/sdk/identify") { _ in
            // The user logs out while identify is in flight (synchronous part of logout runs first).
            logoutTask = Task { await h.core.logout() }
            return .success(MockTransport.response(status: 200, json: MockTransport.ok(["session_token": sessionA, "rotated": true, "user_id": "42"])))
        }
        _ = try? await h.core.identify(h.alice())
        await logoutTask?.value
        XCTAssertNil(h.store().sessionToken)
        XCTAssertFalse(h.core.isIdentified)
    }
}

final class SessionRecoveryTests: XCTestCase {
    private func identified(_ h: CoreHarness) async throws {
        h.stubIdentifyOK(token: sessionA)
        try await h.core.identify(h.alice())
    }

    func testSessionInvalidFromThePageReidentifiesOnceAndReloads() async throws {
        let h = CoreHarness()
        try await identified(h)
        let surface = FakeSurface()
        h.core.surfaceDidAppear(surface)
        h.transport.on("POST /api/live-chat/sdk/identify", json: MockTransport.ok(["session_token": sessionB, "rotated": true, "user_id": "42"]))

        await h.core.handleSessionInvalid()

        XCTAssertEqual(h.store().sessionToken, sessionB)
        XCTAssertEqual(surface.reloads, 1)
        let second = h.transport.requests(for: "POST /api/live-chat/sdk/identify")[1]
        XCTAssertNil(MockTransport.body(of: second)["session_token"], "the dead session is not presented again")
        XCTAssertEqual(MockTransport.body(of: second)["user_hash"] as? String, validHash, "the stored hash is reused")
        XCTAssertTrue(h.events.events.contains(.error(Soft10LiveChatError(code: .sessionInvalid, message: "The chat session is no longer valid"))))
        XCTAssertTrue(h.core.isIdentified)
    }

    func testNoRetryLoopWithinSixtySeconds() async throws {
        let h = CoreHarness()
        try await identified(h)
        h.transport.on("POST /api/live-chat/sdk/identify", json: MockTransport.ok(["session_token": sessionB, "rotated": true, "user_id": "42"]))
        await h.core.handleSessionInvalid()           // first recovery
        let identifyCalls = h.transport.requests(for: "POST /api/live-chat/sdk/identify").count
        h.clock.advance(10)
        await h.core.handleSessionInvalid()           // too soon: no identify
        XCTAssertEqual(h.transport.requests(for: "POST /api/live-chat/sdk/identify").count, identifyCalls)
        XCTAssertNil(h.store().sessionToken)
        h.clock.advance(61)
        await h.core.handleSessionInvalid()           // not signed in: nothing to invalidate
    }

    func testRecoveryAfterTheThrottleWindowTriesAgain() async throws {
        let h = CoreHarness()
        try await identified(h)
        h.transport.on("POST /api/live-chat/sdk/identify", json: MockTransport.ok(["session_token": sessionB, "rotated": true, "user_id": "42"]))
        await h.core.handleSessionInvalid()
        h.clock.advance(61)
        await h.core.handleSessionInvalid()
        XCTAssertEqual(h.transport.requests(for: "POST /api/live-chat/sdk/identify").count, 3)
    }

    func testAnonymousUserWithSessionInvalidJustReloads() async {
        let h = CoreHarness()
        let surface = FakeSurface()
        h.core.surfaceDidAppear(surface)
        await h.core.handleSessionInvalid()   // no session stored: ignored
        XCTAssertEqual(surface.reloads, 0)
        XCTAssertTrue(h.transport.requests(for: "POST /api/live-chat/sdk/identify").isEmpty)
    }

    func testFailedRecoveryLeavesAnonymousAndReloads() async throws {
        let h = CoreHarness()
        try await identified(h)
        let surface = FakeSurface()
        h.core.surfaceDidAppear(surface)
        h.transport.on("POST /api/live-chat/sdk/identify", status: 401, json: MockTransport.failure(status: 401, code: "INVALID_USER_HASH"))
        await h.core.handleSessionInvalid()    // secret rotated: the stored hash no longer verifies
        XCTAssertFalse(h.core.isIdentified)
        XCTAssertNil(h.store().identity)
        XCTAssertGreaterThanOrEqual(surface.reloads, 1)
        XCTAssertEqual(h.events.events.last, .identityChanged(.anonymous))
    }

    func testUnreadEndpointSessionInvalidTriggersRecovery() async throws {
        let h = CoreHarness()
        try await identified(h)
        // configure() and identify() each refresh the unread count in the background. Let both
        // land first, or on a slow machine one of them meets the 401 below, starts the recovery
        // itself and the call under test returns before that recovery finishes.
        await waitForUnreadRequests(h, count: 2)
        h.transport.on("GET /api/live-chat/sdk/unread", status: 401, json: MockTransport.failure(status: 401, code: "SESSION_INVALID"))
        // The new session is valid: the refresh that follows the recovery sign-in succeeds.
        h.transport.on("GET /api/live-chat/sdk/unread", json: MockTransport.ok(["count": 0]))
        h.transport.on("POST /api/live-chat/sdk/identify", json: MockTransport.ok(["session_token": sessionB, "rotated": true, "user_id": "42"]))
        _ = await h.core.refreshUnread()
        for _ in 0..<50 where h.store().sessionToken != sessionB { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(h.store().sessionToken, sessionB)
        XCTAssertEqual(h.transport.requests(for: "POST /api/live-chat/sdk/identify").count, 2, "one sign-in plus exactly one recovery")
    }

    private func waitForUnreadRequests(_ h: CoreHarness, count: Int) async {
        for _ in 0..<200 where h.transport.requests(for: "GET /api/live-chat/sdk/unread").count < count {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        try? await Task.sleep(nanoseconds: 20_000_000)
    }

    func testBecomingActiveRetriesAMissingSession() async throws {
        let h = CoreHarness()
        try await identified(h)
        h.transport.on("POST /api/live-chat/sdk/identify") { _ in .failure(URLError(.notConnectedToInternet)) }
        await h.core.handleSessionInvalid()   // recovery fails on the network, identity kept
        XCTAssertNotNil(h.store().identity)
        XCTAssertNil(h.store().sessionToken)
        h.clock.advance(120)
        h.transport.on("POST /api/live-chat/sdk/identify", json: MockTransport.ok(["session_token": sessionB, "rotated": true, "user_id": "42"]))
        h.core.setAppActive(false)
        h.core.setAppActive(true)
        for _ in 0..<50 where h.store().sessionToken == nil { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(h.store().sessionToken, sessionB)
    }
}

final class UnreadTests: XCTestCase {
    func testRefreshUpdatesTheCountAndNotifies() async {
        let h = CoreHarness()
        await h.settle()
        var seen: [Int] = []
        _ = h.core.addUnreadCountListener { seen.append($0) }
        h.transport.on("GET /api/live-chat/sdk/unread", json: MockTransport.ok(["count": 3, "last": ["preview": "Hi"]]))
        let count = await h.core.refreshUnread()
        XCTAssertEqual(count, 3)
        XCTAssertEqual(h.core.unreadCount, 3)
        XCTAssertEqual(seen.last, 3)
        XCTAssertTrue(h.events.events.contains(.unreadCountChanged(3)))
        _ = await h.core.refreshUnread()
        XCTAssertEqual(seen.filter { $0 == 3 }.count, 1, "an unchanged count does not notify again")
    }

    func testAnonymousVisitorTokenIsSentWhenThereIsNoSession() async {
        let h = CoreHarness()
        await h.settle()
        h.store().anonymousToken = anonToken
        _ = await h.core.refreshUnread()
        XCTAssertEqual(h.transport.requests(for: "GET /api/live-chat/sdk/unread").last?.value(forHTTPHeaderField: "visitor-token"), anonToken)
    }

    func testSessionTokenWinsOverAnonymous() async throws {
        let h = CoreHarness()
        await h.settle()
        h.stubIdentifyOK()
        try await h.core.identify(h.alice())
        _ = await h.core.refreshUnread()
        XCTAssertEqual(h.transport.requests(for: "GET /api/live-chat/sdk/unread").last?.value(forHTTPHeaderField: "visitor-token"), sessionA)
    }

    func testNoRequestWhileTheChatIsOpen() async {
        let h = CoreHarness()
        await h.settle()
        _ = await h.core.refreshUnread()
        let before = h.transport.requests(for: "GET /api/live-chat/sdk/unread").count
        let surface = FakeSurface()
        h.core.surfaceDidAppear(surface)
        _ = await h.core.refreshUnread()
        withExtendedLifetime(surface) {}
        XCTAssertEqual(h.transport.requests(for: "GET /api/live-chat/sdk/unread").count, before)
    }

    func testPageReportedCountIsUsedWhileOpenAndZeroWhenRead() {
        let h = CoreHarness()
        let surface = FakeSurface()
        h.core.surfaceDidAppear(surface)
        h.core.handleBridge(.unreadCount(2))
        XCTAssertEqual(h.core.unreadCount, 2)
        h.core.handleBridge(.unreadCount(0))
        XCTAssertEqual(h.core.unreadCount, 0)
    }

    func testRateLimitKeepsTheLastValueAndBacksOff() async {
        let h = CoreHarness()
        await h.settle()
        h.transport.on("GET /api/live-chat/sdk/unread", json: MockTransport.ok(["count": 4]))
        _ = await h.core.refreshUnread()
        h.transport.on("GET /api/live-chat/sdk/unread") { _ in
            .success(MockTransport.response(status: 429, json: MockTransport.failure(status: 429, code: "RATE_LIMITED"), headers: ["retry-after": "90"]))
        }
        let limited = await h.core.refreshUnread()
        XCTAssertEqual(limited, 4)
        let calls = h.transport.requests(for: "GET /api/live-chat/sdk/unread").count
        _ = await h.core.refreshUnread()
        XCTAssertEqual(h.transport.requests(for: "GET /api/live-chat/sdk/unread").count, calls, "backing off")
        h.clock.advance(91)
        _ = await h.core.refreshUnread()
        XCTAssertEqual(h.transport.requests(for: "GET /api/live-chat/sdk/unread").count, calls + 1)
    }

    func testNetworkFailureKeepsTheLastValue() async {
        let h = CoreHarness()
        await h.settle()
        h.transport.on("GET /api/live-chat/sdk/unread", json: MockTransport.ok(["count": 2]))
        _ = await h.core.refreshUnread()
        h.transport.on("GET /api/live-chat/sdk/unread") { _ in .failure(URLError(.notConnectedToInternet)) }
        let count = await h.core.refreshUnread()
        XCTAssertEqual(count, 2)
    }

    func testClosingTheChatRefreshesTheCount() async throws {
        let h = CoreHarness()
        await h.settle()
        let surface = FakeSurface()
        h.core.surfaceDidAppear(surface)
        let before = h.transport.requests(for: "GET /api/live-chat/sdk/unread").count
        h.core.surfaceDidDisappear(surface)
        for _ in 0..<50 where h.transport.requests(for: "GET /api/live-chat/sdk/unread").count == before { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertGreaterThan(h.transport.requests(for: "GET /api/live-chat/sdk/unread").count, before)
        XCTAssertEqual(h.events.events.filter { $0 == .hidden }.count, 1)
    }
}

final class BridgeHandlingTests: XCTestCase {
    func testInitPayloadCredentialPriority() {
        let h = CoreHarness()
        XCTAssertEqual(h.core.makeInitPayload(visible: true, insets: nil, prefill: nil).credential, .none)
        h.store().anonymousToken = anonToken
        XCTAssertEqual(h.core.makeInitPayload(visible: true, insets: nil, prefill: nil).credential, BridgeCredential(kind: .visitor, token: anonToken))
        h.store().sessionToken = sessionA
        h.store().identity = StoredIdentity(userId: "42", userHash: validHash)
        XCTAssertEqual(h.core.makeInitPayload(visible: true, insets: nil, prefill: nil).credential, BridgeCredential(kind: .session, token: sessionA))
    }

    func testInitPayloadCarriesVisibilityInsetsPrefillLanguageAndDebug() {
        let h = CoreHarness(preferredLanguages: ["az-AZ"])
        h.core.setDebugLogging(true)
        let payload = h.core.makeInitPayload(visible: false, insets: BridgeInsets(top: 47, right: 0, bottom: 34, left: 0), prefill: "Hi")
        XCTAssertEqual(payload.language, .az)
        XCTAssertFalse(payload.visible)
        XCTAssertEqual(payload.insets?.top, 47)
        XCTAssertEqual(payload.prefillMessage, "Hi")
        XCTAssertTrue(payload.debug)
    }

    func testVisitorTokenIsStoredForAnonymousUsersOnly() {
        let h = CoreHarness()
        h.core.handleBridge(.visitorToken(anonToken.uppercased()))
        XCTAssertEqual(h.store().anonymousToken, anonToken, "stored lowercased")
        h.core.handleBridge(.visitorToken("not-a-token"))
        XCTAssertEqual(h.store().anonymousToken, anonToken, "malformed tokens are ignored")
        h.store().sessionToken = sessionA
        h.store().anonymousToken = nil
        h.core.handleBridge(.visitorToken(String(repeating: "c", count: 64)))
        XCTAssertNil(h.store().anonymousToken, "never store an anonymous token next to a session")
    }

    func testMessagesAndConversationEventsAreEmitted() {
        let h = CoreHarness()
        let message = Soft10Message(id: "1", conversationId: "2", preview: "Hi", from: .ai, at: "2026-12-13T10:00:00.000Z")
        h.core.handleBridge(.messageReceived(message))
        h.core.handleBridge(.conversationStarted(conversationId: "2"))
        XCTAssertEqual(h.events.events, [.messageReceived(message), .conversationStarted(conversationId: "2")])
    }

    func testCloseRequestedDismissesTheChat() {
        let h = CoreHarness()
        let surface = FakeSurface()
        h.core.surfaceDidAppear(surface)
        h.core.handleBridge(.closeRequested)
        XCTAssertEqual(surface.dismissals, 1)
    }

    func testShownAndHiddenEventsFollowTheSurface() {
        let h = CoreHarness()
        let surface = FakeSurface()
        h.core.surfaceDidAppear(surface)
        XCTAssertTrue(h.core.isShown)
        h.core.surfaceDidDisappear(surface)
        XCTAssertFalse(h.core.isShown)
        XCTAssertEqual(h.events.events.filter { $0 == .shown || $0 == .hidden }, [.shown, .hidden])
        h.core.surfaceDidDisappear(FakeSurface())   // a stale surface is ignored
        XCTAssertEqual(h.events.events.filter { $0 == .hidden }.count, 1)
    }

    func testPageErrorCodes() {
        let h = CoreHarness()
        let surface = FakeSurface()
        h.core.surfaceDidAppear(surface)
        h.core.handleBridge(.error(code: "mobile_sdk_disabled", message: nil))
        XCTAssertEqual(surface.dismissals, 1)
        h.core.handleBridge(.error(code: "widget_unavailable", message: nil))
        XCTAssertEqual(surface.dismissals, 2)
        h.core.handleBridge(.error(code: "unsupported_protocol", message: nil))
        h.core.handleBridge(.error(code: "something_else", message: nil))
        let codes = h.events.events.compactMap { event -> Soft10LiveChatError.Code? in
            if case .error(let error) = event { return error.code }
            return nil
        }
        XCTAssertEqual(codes, [.mobileSdkDisabled, .widgetUnavailable, .unsupportedProtocol])
    }

    func testSessionInvalidFromThePageRunsRecovery() async throws {
        let h = CoreHarness()
        h.stubIdentifyOK(token: sessionA)
        try await h.core.identify(h.alice())
        h.transport.on("POST /api/live-chat/sdk/identify", json: MockTransport.ok(["session_token": sessionB, "rotated": true, "user_id": "42"]))
        h.core.handleBridge(.error(code: "session_invalid", message: nil))
        for _ in 0..<50 where h.store().sessionToken == sessionA || h.store().sessionToken == nil { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(h.store().sessionToken, sessionB)
    }

    func testListenerSubscriptionCancel() {
        let h = CoreHarness()
        var count = 0
        let subscription = h.core.addEventListener { _ in count += 1 }
        h.core.handleBridge(.conversationStarted(conversationId: "1"))
        subscription.cancel()
        subscription.cancel()
        h.core.handleBridge(.conversationStarted(conversationId: "2"))
        XCTAssertEqual(count, 1)
    }

    func testVisibilityIsForwardedToTheOpenChatWhenTheAppChangesState() {
        let h = CoreHarness()
        let surface = FakeSurface()
        h.core.surfaceDidAppear(surface)
        h.core.setAppActive(false)
        h.core.setAppActive(true)
        XCTAssertEqual(surface.sent, [.visibility(false), .visibility(true)])
    }
}

final class TypesTests: XCTestCase {
    func testAttributeValueLiteralsAndJSON() {
        let values: [String: Soft10AttributeValue] = ["a": "x", "b": 3, "c": 2.5, "d": true]
        XCTAssertEqual(values["a"], .string("x"))
        XCTAssertEqual(values["b"]?.jsonValue as? Int, 3)
        XCTAssertEqual(values["c"]?.jsonValue as? Double, 2.5)
        XCTAssertEqual(values["d"]?.jsonValue as? Bool, true)
    }

    func testErrorDescriptionNeverNeedsTheMessageToBeSet() {
        let error = Soft10LiveChatError(code: .rateLimited, message: "slow down", httpStatus: 429, retryAfter: 5)
        XCTAssertEqual(error.description, "Soft10LiveChatError(rateLimited): slow down")
    }

    func testRedaction() {
        XCTAssertEqual(SDKLogger.redact(sessionA), "lcs_11...")
        XCTAssertEqual(SDKLogger.redact(nil), "<none>")
        XCTAssertFalse(SDKLogger.redact(validHash).contains(validHash))
    }
}
