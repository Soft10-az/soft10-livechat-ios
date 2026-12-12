import XCTest
@testable import Soft10LiveChat

final class RestClientTests: XCTestCase {
    private var transport: MockTransport!
    private var client: RestClient!

    override func setUp() {
        transport = MockTransport()
        client = RestClient(baseURL: testBase, widgetId: testWidget, transport: transport, userAgent: "Soft10LiveChat/0.1.0 (ios)")
    }

    private func request(session: String? = nil, anonymous: String? = nil) -> IdentifyRequest {
        IdentifyRequest(
            identity: Soft10Identity(userId: "42", userHash: validHash, name: "Aysel", email: "a@example.com", phone: "+994501234567",
                                     attributes: ["plan": "gold", "orders": 12, "vip": true, "ratio": 1.5]),
            installId: "2f0f6a2e-6c2f-4f43-9d8f-1b7c3f6d9a10",
            device: DeviceInfo(appId: "az.shop.app", appVersion: "4.2.0", osVersion: "18.1", model: "iPhone15,2"),
            sessionToken: session,
            anonymousToken: anonymous
        )
    }

    private func identifyResult(_ request: IdentifyRequest) -> Result<IdentifyResult, Soft10LiveChatError> {
        var result: Result<IdentifyResult, Soft10LiveChatError>!
        client.identify(request) { result = $0 }
        return result
    }

    // MARK: identify

    func testIdentifyRequestShape() throws {
        transport.on("POST /api/live-chat/sdk/identify", json: MockTransport.ok(["session_token": sessionA, "expires_at": "2027-01-01T00:00:00.000Z", "rotated": true, "user_id": "42"]))
        let result = identifyResult(request(session: sessionA, anonymous: anonToken))
        XCTAssertEqual(try result.get(), IdentifyResult(sessionToken: sessionA, expiresAt: "2027-01-01T00:00:00.000Z", rotated: true, userId: "42"))

        let sent = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(sent.httpMethod, "POST")
        XCTAssertEqual(sent.url?.absoluteString, "https://backend-chat.soft10.az/api/live-chat/sdk/identify")
        XCTAssertEqual(sent.value(forHTTPHeaderField: "live-chat-id"), testWidget)
        XCTAssertEqual(sent.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(sent.value(forHTTPHeaderField: "User-Agent"), "Soft10LiveChat/0.1.0 (ios)")
        XCTAssertNil(sent.value(forHTTPHeaderField: "visitor-token"))

        let body = MockTransport.body(of: sent)
        XCTAssertEqual(body["user_id"] as? String, "42")
        XCTAssertEqual(body["user_hash"] as? String, validHash)
        XCTAssertEqual(body["name"] as? String, "Aysel")
        XCTAssertEqual(body["email"] as? String, "a@example.com")
        XCTAssertEqual(body["phone"] as? String, "+994501234567")
        XCTAssertEqual(body["session_token"] as? String, sessionA)
        XCTAssertEqual(body["anonymous_token"] as? String, anonToken)
        let attributes = try XCTUnwrap(body["attributes"] as? [String: Any])
        XCTAssertEqual(attributes["plan"] as? String, "gold")
        XCTAssertEqual(attributes["orders"] as? Int, 12)
        XCTAssertEqual(attributes["vip"] as? Bool, true)
        XCTAssertEqual(attributes["ratio"] as? Double, 1.5)
        let device = try XCTUnwrap(body["device"] as? [String: Any])
        XCTAssertEqual(device["install_id"] as? String, "2f0f6a2e-6c2f-4f43-9d8f-1b7c3f6d9a10")
        XCTAssertEqual(device["platform"] as? String, "ios")
        XCTAssertEqual(device["sdk_version"] as? String, SDKInfo.version)
        XCTAssertEqual(device["app_id"] as? String, "az.shop.app")
        XCTAssertEqual(device["model"] as? String, "iPhone15,2")
    }

    func testIdentifyOmitsEmptyOptionals() {
        let body = RestClient.identifyBody(IdentifyRequest(
            identity: Soft10Identity(userId: "7", userHash: validHash),
            installId: "install-0001", device: DeviceInfo(), sessionToken: nil, anonymousToken: nil
        ))
        XCTAssertNil(body["name"]); XCTAssertNil(body["email"]); XCTAssertNil(body["phone"])
        XCTAssertNil(body["attributes"]); XCTAssertNil(body["session_token"]); XCTAssertNil(body["anonymous_token"])
    }

    func testIdentifyWithoutSessionTokenInResponseIsAServerError() {
        transport.on("POST /api/live-chat/sdk/identify", json: MockTransport.ok([:]))
        XCTAssertEqual(identifyResult(request()).failureCode, .server)
    }

    func testIdentifyErrorMapping() {
        let cases: [(Int, String, Soft10LiveChatError.Code)] = [
            (400, "INVALID_REQUEST", .invalidArgument),
            (401, "INVALID_USER_HASH", .invalidUserHash),
            (401, "SESSION_INVALID", .sessionInvalid),
            (403, "MOBILE_SDK_DISABLED", .mobileSdkDisabled),
            (403, "IDENTITY_NOT_CONFIGURED", .identityNotConfigured),
            (429, "RATE_LIMITED", .rateLimited),
            (500, "IDENTITY_SECRET_UNREADABLE", .server),
        ]
        for (status, code, expected) in cases {
            let transport = MockTransport()
            transport.on("POST /api/live-chat/sdk/identify", status: status, json: MockTransport.failure(status: status, code: code))
            let client = RestClient(baseURL: testBase, widgetId: testWidget, transport: transport)
            var result: Result<IdentifyResult, Soft10LiveChatError>!
            client.identify(request()) { result = $0 }
            XCTAssertEqual(result.failureCode, expected, "\(status) \(code)")
            XCTAssertEqual(result.failureError?.httpStatus, status)
        }
    }

    func testUnknownWidgetWithoutCodeIsWidgetUnavailable() {
        transport.on("POST /api/live-chat/sdk/identify", status: 403, json: ["success": false, "statusCode": 403, "message": "Widget not found"])
        let result = identifyResult(request())
        XCTAssertEqual(result.failureCode, .widgetUnavailable)
        XCTAssertEqual(result.failureError?.message, "Widget not found")
    }

    func testRateLimitedCarriesRetryAfter() {
        transport.on("POST /api/live-chat/sdk/identify") { _ in
            .success(MockTransport.response(status: 429, json: MockTransport.failure(status: 429, code: "RATE_LIMITED"), headers: ["retry-after": "42"]))
        }
        XCTAssertEqual(identifyResult(request()).failureError?.retryAfter, 42)
    }

    func testTransportFailureIsANetworkError() {
        transport.on("POST /api/live-chat/sdk/identify") { _ in .failure(URLError(.notConnectedToInternet)) }
        XCTAssertEqual(identifyResult(request()).failureCode, .network)
    }

    func testNonJSONErrorBodyStillMapsByStatus() {
        let transport = MockTransport()
        transport.on("POST /api/live-chat/sdk/identify") { _ in .success(HTTPResponse(status: 502, headers: [:], body: Data("<html>Bad gateway</html>".utf8))) }
        let client = RestClient(baseURL: testBase, widgetId: testWidget, transport: transport)
        var result: Result<IdentifyResult, Soft10LiveChatError>!
        client.identify(request()) { result = $0 }
        XCTAssertEqual(result.failureCode, .server)
        XCTAssertEqual(result.failureError?.httpStatus, 502)
    }

    // MARK: logout

    func testLogoutSendsTheSessionTokenHeader() throws {
        transport.on("POST /api/live-chat/sdk/logout", json: MockTransport.ok(["revoked": true]))
        var result: Result<Bool, Soft10LiveChatError>!
        client.logout(sessionToken: sessionA) { result = $0 }
        XCTAssertEqual(try result.get(), true)
        let sent = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(sent.url?.path, "/api/live-chat/sdk/logout")
        XCTAssertEqual(sent.value(forHTTPHeaderField: "visitor-token"), sessionA)
        XCTAssertEqual(sent.value(forHTTPHeaderField: "live-chat-id"), testWidget)
    }

    // MARK: unread

    func testUnreadParsesCountAndLastPreview() throws {
        transport.on("GET /api/live-chat/sdk/unread", json: MockTransport.ok([
            "count": 2, "last": ["id": 9123, "preview": "Salam", "from": "agent", "at": "2026-12-13T10:04:11.000Z"],
        ]))
        var result: Result<UnreadResult, Soft10LiveChatError>!
        client.unread(credential: sessionA) { result = $0 }
        XCTAssertEqual(try result.get(), UnreadResult(count: 2, lastPreview: "Salam"))
        let sent = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(sent.httpMethod, "GET")
        XCTAssertEqual(sent.value(forHTTPHeaderField: "visitor-token"), sessionA)
        XCTAssertNil(sent.httpBody)
    }

    func testUnreadWithoutCredentialSendsNoTokenHeader() throws {
        transport.on("GET /api/live-chat/sdk/unread", json: MockTransport.ok(["count": 0, "last": NSNull()]))
        var result: Result<UnreadResult, Soft10LiveChatError>!
        client.unread(credential: nil) { result = $0 }
        XCTAssertEqual(try result.get(), UnreadResult(count: 0, lastPreview: nil))
        XCTAssertNil(transport.requests.first?.value(forHTTPHeaderField: "visitor-token"))
    }

    func testUnreadSessionInvalid() {
        transport.on("GET /api/live-chat/sdk/unread", status: 401, json: MockTransport.failure(status: 401, code: "SESSION_INVALID"))
        var result: Result<UnreadResult, Soft10LiveChatError>!
        client.unread(credential: sessionA) { result = $0 }
        XCTAssertEqual(result.failureCode, .sessionInvalid)
    }

    func testSuccessFalseInA200BodyIsAnError() {
        let parsed = RestClient.parse(MockTransport.response(status: 200, json: MockTransport.failure(status: 200, code: "INVALID_USER_HASH")))
        if case .failure(let error) = parsed { XCTAssertEqual(error.code, .invalidUserHash) } else { XCTFail("expected failure") }
    }
}

extension Result {
    var failureError: Failure? { if case .failure(let error) = self { return error }; return nil }
}
extension Result where Failure == Soft10LiveChatError {
    var failureCode: Soft10LiveChatError.Code? { failureError?.code }
}
