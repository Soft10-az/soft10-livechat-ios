import XCTest
@testable import Soft10LiveChat

final class EmbedURLTests: XCTestCase {
    func testBuildsTheEmbedURL() {
        let url = EmbedURL.make(baseURL: testBase, widgetId: testWidget, language: .az, sdkVersion: "0.1.0")
        let components = URLComponents(url: url!, resolvingAgainstBaseURL: false)!
        XCTAssertEqual(components.scheme, "https")
        XCTAssertEqual(components.host, "backend-chat.soft10.az")
        XCTAssertEqual(components.path, "/widget/mobile")
        let items = Dictionary(uniqueKeysWithValues: components.queryItems!.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(items["widget_id"], testWidget)
        XCTAssertEqual(items["lang"], "az")
        XCTAssertEqual(items["sdk"], "ios")
        XCTAssertEqual(items["sdk_version"], "0.1.0")
    }

    func testLanguageIsOptional() {
        let url = EmbedURL.make(baseURL: testBase, widgetId: testWidget, language: nil)!
        XCTAssertFalse(url.absoluteString.contains("lang="))
    }

    func testBaseURLWithPortAndPathIsNormalised() {
        let base = EmbedURL.normalizedBaseURL(URL(string: "http://localhost:3000/ignored?x=1#frag")!)!
        XCTAssertEqual(base.absoluteString, "http://localhost:3000")
        let url = EmbedURL.make(baseURL: base, widgetId: "lc_1", language: nil)!
        XCTAssertTrue(url.absoluteString.hasPrefix("http://localhost:3000/widget/mobile?widget_id=lc_1"))
    }

    func testRejectsNonHTTPBaseURLs() {
        XCTAssertNil(EmbedURL.normalizedBaseURL(URL(string: "ftp://example.com")!))
        XCTAssertNil(EmbedURL.normalizedBaseURL(URL(string: "javascript:alert(1)")!))
        XCTAssertNil(EmbedURL.normalizedBaseURL(URL(string: "file:///etc/hosts")!))
    }

    func testWidgetIdValidation() {
        XCTAssertTrue(EmbedURL.isValidWidgetId(testWidget))
        XCTAssertFalse(EmbedURL.isValidWidgetId(""))
        XCTAssertFalse(EmbedURL.isValidWidgetId("lc 1"))
        XCTAssertFalse(EmbedURL.isValidWidgetId("lc_1&x=2"))
        XCTAssertFalse(EmbedURL.isValidWidgetId(String(repeating: "a", count: 129)))
    }

    func testDeviceLanguagePicksFirstSupported() {
        XCTAssertEqual(Soft10Language.fromDevice(["de-DE", "tr-TR", "en-US"]), .tr)
        XCTAssertEqual(Soft10Language.fromDevice(["az-Latn-AZ"]), .az)
        XCTAssertEqual(Soft10Language.fromDevice(["ru_RU"]), .ru)
        XCTAssertNil(Soft10Language.fromDevice(["de-DE", "fr-FR"]))
    }
}

final class NavigationPolicyTests: XCTestCase {
    private func decide(_ string: String) -> NavigationDecision {
        NavigationPolicy.decide(url: URL(string: string), baseURL: testBase)
    }

    func testEmbedPageIsAllowed() {
        XCTAssertEqual(decide("https://backend-chat.soft10.az/widget/mobile?widget_id=lc_1&lang=en"), .allow)
        XCTAssertEqual(decide("https://BACKEND-CHAT.soft10.az:443/widget/mobile"), .allow)
    }

    func testOtherPagesOnOurOriginLeaveTheWebView() {
        XCTAssertEqual(decide("https://backend-chat.soft10.az/uploads/file.pdf"), .openExternally)
        XCTAssertEqual(decide("https://backend-chat.soft10.az/widget/mobile/extra"), .openExternally)
    }

    func testForeignOriginsLeaveTheWebView() {
        XCTAssertEqual(decide("https://example.com/widget/mobile"), .openExternally)
        XCTAssertEqual(decide("http://backend-chat.soft10.az/widget/mobile"), .openExternally, "scheme differs")
        XCTAssertEqual(decide("https://backend-chat.soft10.az.evil.com/widget/mobile"), .openExternally)
        XCTAssertEqual(decide("https://backend-chat.soft10.az:8443/widget/mobile"), .openExternally, "port differs")
    }

    func testMailAndPhoneAreExternal() {
        XCTAssertEqual(decide("mailto:help@soft10.io"), .openExternally)
        XCTAssertEqual(decide("tel:+994501234567"), .openExternally)
    }

    func testDangerousSchemesAreDropped() {
        XCTAssertEqual(decide("javascript:alert(1)"), .block)
        XCTAssertEqual(decide("file:///etc/passwd"), .block)
        XCTAssertEqual(decide("intent://scan/#Intent;scheme=zxing;end"), .block)
        XCTAssertEqual(decide("myapp://open"), .block)
        XCTAssertEqual(decide("data:text/html,hi"), .block)
        XCTAssertEqual(decide("about:blank"), .block)
        XCTAssertEqual(NavigationPolicy.decide(url: nil, baseURL: testBase), .block)
    }

    func testOriginPolicyWithSecurityOriginStyleArguments() {
        // WKSecurityOrigin reports port 0 for the default port.
        XCTAssertTrue(OriginPolicy.sameOrigin(scheme: "https", host: "backend-chat.soft10.az", port: 0, base: testBase))
        XCTAssertFalse(OriginPolicy.sameOrigin(scheme: "https", host: "other.az", port: 0, base: testBase))
        XCTAssertFalse(OriginPolicy.sameOrigin(scheme: "http", host: "backend-chat.soft10.az", port: 0, base: testBase))
        XCTAssertFalse(OriginPolicy.sameOrigin(scheme: nil, host: nil, port: nil, base: testBase))
        let local = URL(string: "http://localhost:3000")!
        XCTAssertTrue(OriginPolicy.sameOrigin(scheme: "http", host: "localhost", port: 3000, base: local))
        XCTAssertFalse(OriginPolicy.sameOrigin(scheme: "http", host: "localhost", port: 0, base: local))
    }

    func testExternalURLParsing() {
        XCTAssertNotNil(ExternalURL.parse("https://soft10.io/a"))
        XCTAssertNotNil(ExternalURL.parse(" mailto:a@b.co "))
        XCTAssertNotNil(ExternalURL.parse("tel:123"))
        XCTAssertNil(ExternalURL.parse("javascript:alert(1)"))
        XCTAssertNil(ExternalURL.parse("file:///x"))
        XCTAssertNil(ExternalURL.parse("sms:123"))
        XCTAssertNil(ExternalURL.parse("not a url"))
    }
}
