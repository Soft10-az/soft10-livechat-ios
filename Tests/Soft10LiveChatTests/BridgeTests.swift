import XCTest
@testable import Soft10LiveChat

final class BridgeCodecTests: XCTestCase {
    private func json(_ text: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
    }

    // MARK: encode

    func testEncodeInitWithSessionCredential() {
        let payload = InitPayload(
            credential: BridgeCredential(kind: .session, token: sessionA),
            language: .az, visible: true,
            insets: BridgeInsets(top: 47, right: 0, bottom: 34, left: 0),
            prefillMessage: "Hello", debug: true
        )
        let envelope = json(BridgeCodec.encode(.initialize(payload)))
        XCTAssertEqual(envelope["v"] as? Int, 1)
        XCTAssertEqual(envelope["type"] as? String, "init")
        XCTAssertNil(envelope["id"])
        let data = envelope["data"] as? [String: Any]
        XCTAssertEqual((data?["credential"] as? [String: Any])?["kind"] as? String, "session")
        XCTAssertEqual((data?["credential"] as? [String: Any])?["token"] as? String, sessionA)
        XCTAssertEqual(data?["language"] as? String, "az")
        XCTAssertEqual(data?["visible"] as? Bool, true)
        XCTAssertEqual((data?["insets"] as? [String: Any])?["bottom"] as? Int, 34)
        XCTAssertEqual(data?["prefill_message"] as? String, "Hello")
        XCTAssertEqual(data?["debug"] as? Bool, true)
    }

    func testEncodeInitWithNoCredentialHasNoTokenAndOmitsOptionals() {
        let payload = InitPayload(credential: .none, language: nil, visible: false, insets: nil, prefillMessage: nil, debug: false)
        let data = json(BridgeCodec.encode(.initialize(payload)))["data"] as? [String: Any]
        XCTAssertEqual(data?["credential"] as? [String: String], ["kind": "none"])
        XCTAssertEqual(data?["visible"] as? Bool, false)
        XCTAssertNil(data?["language"])
        XCTAssertNil(data?["insets"])
        XCTAssertNil(data?["prefill_message"])
        XCTAssertNil(data?["debug"])
    }

    func testEncodeOtherMessages() {
        XCTAssertEqual(BridgeCodec.encode(.visibility(true)), #"{"data":{"visible":true},"type":"visibility","v":1}"#)
        XCTAssertEqual(BridgeCodec.encode(.setLanguage(.tr)), #"{"data":{"language":"tr"},"type":"set_language","v":1}"#)
        XCTAssertEqual(BridgeCodec.encode(.ping(id: "p1")), #"{"data":{},"id":"p1","type":"ping","v":1}"#)
        let prefill = json(BridgeCodec.encode(.prefillMessage(String(repeating: "x", count: 1500))))
        XCTAssertEqual(((prefill["data"] as? [String: Any])?["text"] as? String)?.count, 1000)
        let insets = json(BridgeCodec.encode(.setInsets(BridgeInsets(top: -5, right: 1, bottom: 2, left: 3))))
        XCTAssertEqual((insets["data"] as? [String: Any])?["top"] as? Int, 0, "negative insets are clamped")
    }

    func testJavaScriptWrapper() {
        let js = BridgeCodec.javascript(forEnvelopeJSON: BridgeCodec.encode(.visibility(false)))
        XCTAssertEqual(js, #"window.Soft10LiveChat && window.Soft10LiveChat.receive({"data":{"visible":false},"type":"visibility","v":1});"#)
    }

    func testJavaScriptEscapesLineSeparators() {
        let js = BridgeCodec.javascript(forEnvelopeJSON: "{\"text\":\"a\u{2028}b\u{2029}c\"}")
        XCTAssertFalse(js.contains("\u{2028}"))
        XCTAssertFalse(js.contains("\u{2029}"))
        XCTAssertTrue(js.contains("\\u2028"))
    }

    // MARK: decode

    func testDecodeReady() {
        let result = BridgeCodec.decode(#"{"v":1,"type":"ready","data":{"protocol":1,"widget_version":"1.9.0"}}"#)
        XCTAssertEqual(result, .message(.ready(protocolVersion: 1, widgetVersion: "1.9.0")))
    }

    func testDecodeMessagesToNative() {
        XCTAssertEqual(BridgeCodec.decode(#"{"v":1,"type":"close_requested","data":{}}"#), .message(.closeRequested))
        XCTAssertEqual(BridgeCodec.decode(#"{"v":1,"type":"unread_count","data":{"count":3}}"#), .message(.unreadCount(3)))
        XCTAssertEqual(
            BridgeCodec.decode(#"{"v":1,"type":"message_received","data":{"id":9123,"conversation_id":77,"preview":"Salam","from":"agent","at":"2026-12-13T10:04:11.000Z"}}"#),
            .message(.messageReceived(Soft10Message(id: "9123", conversationId: "77", preview: "Salam", from: .agent, at: "2026-12-13T10:04:11.000Z")))
        )
        XCTAssertEqual(BridgeCodec.decode(#"{"v":1,"type":"conversation_started","data":{"conversation_id":"c1"}}"#), .message(.conversationStarted(conversationId: "c1")))
        XCTAssertEqual(BridgeCodec.decode(#"{"v":1,"type":"visitor_token","data":{"token":"abc"}}"#), .message(.visitorToken("abc")))
        XCTAssertEqual(BridgeCodec.decode(#"{"v":1,"type":"open_url","data":{"url":"https://soft10.io"}}"#), .message(.openURL("https://soft10.io")))
        XCTAssertEqual(BridgeCodec.decode(#"{"v":1,"type":"error","data":{"code":"session_invalid"}}"#), .message(.error(code: "session_invalid", message: nil)))
        XCTAssertEqual(BridgeCodec.decode(#"{"v":1,"type":"pong","data":{},"id":"p1"}"#), .message(.pong(id: "p1")))
        XCTAssertEqual(BridgeCodec.decode(#"{"v":1,"type":"log","data":{"level":"warn","message":"x"}}"#), .message(.log(level: "warn", message: "x")))
    }

    func testUnknownTypeIsIgnored() {
        XCTAssertEqual(BridgeCodec.decode(#"{"v":1,"type":"something_new","data":{}}"#), .ignored)
    }

    func testMalformedInputIsIgnored() {
        XCTAssertEqual(BridgeCodec.decode("not json"), .ignored)
        XCTAssertEqual(BridgeCodec.decode("[1,2]"), .ignored)
        XCTAssertEqual(BridgeCodec.decode(#"{"v":1,"data":{}}"#), .ignored, "no type")
        XCTAssertEqual(BridgeCodec.decode(#"{"v":1,"type":"unread_count","data":{"count":-2}}"#), .ignored)
        XCTAssertEqual(BridgeCodec.decode(#"{"v":1,"type":"unread_count","data":{"count":true}}"#), .ignored)
        XCTAssertEqual(BridgeCodec.decode(#"{"v":1,"type":"message_received","data":{"id":1}}"#), .ignored)
        XCTAssertEqual(BridgeCodec.decode(#"{"v":1,"type":"message_received","data":{"id":1,"conversation_id":2,"from":"robot"}}"#), .ignored)
    }

    func testVersionMismatch() {
        XCTAssertEqual(BridgeCodec.decode(#"{"v":2,"type":"ready","data":{}}"#), .unsupportedVersion(2))
        XCTAssertEqual(BridgeCodec.decode(#"{"type":"ready","data":{}}"#), .unsupportedVersion(nil))
    }
}

final class BridgeSessionTests: XCTestCase {
    private var scripts: [String] = []
    private var events: [BridgeInbound] = []
    private var unsupported: [Int?] = []
    private var payloadCalls = 0

    private func makeSession() -> BridgeSession {
        scripts = []; events = []; unsupported = []; payloadCalls = 0
        return BridgeSession(
            initProvider: { [unowned self] in
                self.payloadCalls += 1
                return InitPayload(credential: .none, language: .en, visible: true, insets: nil, prefillMessage: nil, debug: false)
            },
            evaluate: { [unowned self] in self.scripts.append($0) },
            onEvent: { [unowned self] in self.events.append($0) },
            onUnsupportedVersion: { [unowned self] in self.unsupported.append($0) }
        )
    }

    private let ready = #"{"v":1,"type":"ready","data":{"protocol":1,"widget_version":"1.9.0"}}"#

    func testEveryReadyIsAnsweredWithInit() {
        let session = makeSession()
        session.receive(raw: ready)
        session.receive(raw: ready)
        session.receive(raw: ready)
        XCTAssertEqual(scripts.filter { $0.contains(#""type":"init""#) }.count, 3)
        XCTAssertEqual(payloadCalls, 3, "the payload is rebuilt for each ready")
        XCTAssertEqual(events.count, 3)
    }

    func testNothingIsSentBeforeTheFirstReady() {
        let session = makeSession()
        session.send(.prefillMessage("Hi"))
        session.send(.visibility(true))
        session.send(.setInsets(.zero))
        XCTAssertTrue(scripts.isEmpty)
        XCTAssertFalse(session.isReady)
    }

    func testQueuedMessagesFlushAfterInitAndStateMessagesAreDropped() {
        let session = makeSession()
        session.send(.prefillMessage("Hi"))
        session.send(.visibility(true))
        session.send(.setInsets(.zero))
        session.receive(raw: ready)
        XCTAssertEqual(scripts.count, 2)
        XCTAssertTrue(scripts[0].contains(#""type":"init""#))
        XCTAssertTrue(scripts[1].contains(#""type":"prefill_message""#))
        XCTAssertTrue(session.isReady)
    }

    func testMessagesGoOutImmediatelyWhenReady() {
        let session = makeSession()
        session.receive(raw: ready)
        scripts.removeAll()
        session.send(.visibility(false))
        XCTAssertEqual(scripts.count, 1)
        XCTAssertTrue(scripts[0].contains(#""visible":false"#))
    }

    func testReloadMakesThePageNotReadyUntilTheNextReady() {
        let session = makeSession()
        session.receive(raw: ready)
        session.pageDidStartLoading()
        scripts.removeAll()
        session.send(.visibility(true))
        session.send(.setLanguage(.ru))
        XCTAssertTrue(scripts.isEmpty)
        session.receive(raw: ready)
        XCTAssertEqual(scripts.count, 2)
        XCTAssertTrue(scripts[0].contains(#""type":"init""#))
        XCTAssertTrue(scripts[1].contains(#""type":"set_language""#))
    }

    func testOtherMessagesAreForwardedAndMalformedOnesIgnored() {
        let session = makeSession()
        session.receive(raw: #"{"v":1,"type":"close_requested","data":{}}"#)
        session.receive(raw: "garbage")
        session.receive(raw: #"{"v":1,"type":"future_thing","data":{}}"#)
        XCTAssertEqual(events, [.closeRequested])
        XCTAssertTrue(scripts.isEmpty, "only ready triggers init")
    }

    func testUnsupportedVersionIsReportedAndNotAnswered() {
        let session = makeSession()
        session.receive(raw: #"{"v":9,"type":"ready","data":{}}"#)
        XCTAssertEqual(unsupported.count, 1)
        XCTAssertTrue(scripts.isEmpty)
        XCTAssertTrue(events.isEmpty)
    }

    func testInitIsSentBeforeTheReadyEventIsForwarded() {
        let session = makeSession()
        session.receive(raw: ready)
        XCTAssertEqual(scripts.count, 1)
        XCTAssertEqual(events, [.ready(protocolVersion: 1, widgetVersion: "1.9.0")])
    }
}
