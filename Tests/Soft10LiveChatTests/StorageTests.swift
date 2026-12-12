import XCTest
@testable import Soft10LiveChat

final class CredentialStoreTests: XCTestCase {
    private func make(widget: String = testWidget, secure: InMemoryStore = InMemoryStore(), plain: InMemoryStore = InMemoryStore()) -> CredentialStore {
        CredentialStore(secure: secure, plain: plain, widgetId: widget)
    }

    func testInstallIdIsCreatedOnceAndPersisted() {
        let plain = InMemoryStore()
        let first = make(plain: plain).installId
        XCTAssertEqual(first, make(plain: plain).installId)
        XCTAssertNotNil(UUID(uuidString: first))
        XCTAssertEqual(first, first.lowercased())
        XCTAssertNotEqual(first, make().installId, "a new installation gets a new id")
    }

    func testInstallIdLivesInPlainStorageNotTheKeychain() {
        let secure = InMemoryStore()
        let plain = InMemoryStore()
        let id = make(secure: secure, plain: plain).installId
        XCTAssertEqual(plain.string(forKey: "io.soft10.livechat.install_id"), id)
        XCTAssertNil(secure.string(forKey: "io.soft10.livechat.install_id"))
    }

    func testTokensAndIdentityLiveInTheSecureStore() {
        let secure = InMemoryStore()
        let plain = InMemoryStore()
        let store = make(secure: secure, plain: plain)
        store.sessionToken = sessionA
        store.anonymousToken = anonToken
        store.identity = StoredIdentity(userId: "42", userHash: validHash)
        XCTAssertEqual(make(secure: secure, plain: plain).sessionToken, sessionA)
        XCTAssertEqual(make(secure: secure, plain: plain).anonymousToken, anonToken)
        XCTAssertEqual(make(secure: secure, plain: plain).identity, StoredIdentity(userId: "42", userHash: validHash))
        XCTAssertNil(plain.string(forKey: "session_token.\(testWidget)"))
    }

    func testClearAllRemovesEverythingButTheInstallId() {
        let plain = InMemoryStore()
        let store = make(plain: plain)
        let install = store.installId
        store.sessionToken = sessionA
        store.anonymousToken = anonToken
        store.identity = StoredIdentity(userId: "42", userHash: validHash)
        store.clearAll()
        XCTAssertNil(store.sessionToken)
        XCTAssertNil(store.anonymousToken)
        XCTAssertNil(store.identity)
        XCTAssertEqual(store.installId, install)
    }

    func testStateIsPerWidget() {
        let secure = InMemoryStore()
        let a = make(widget: "lc_a", secure: secure)
        let b = make(widget: "lc_b", secure: secure)
        a.sessionToken = sessionA
        XCTAssertNil(b.sessionToken)
    }

    func testCorruptStoredIdentityReadsAsNil() {
        let secure = InMemoryStore()
        secure.setString("{not json", forKey: "identity.\(testWidget)")
        XCTAssertNil(make(secure: secure).identity)
    }

    #if os(iOS) || os(macOS)
    func testKeychainRoundTrip() throws {
        let service = "io.soft10.livechat.tests.\(UUID().uuidString)"
        let keychain = KeychainStore(service: service)
        keychain.setString("secret-1", forKey: "k")
        guard keychain.string(forKey: "k") != nil else {
            // A sandbox without keychain access (CI): the logic above is covered with the in-memory store.
            throw XCTSkip("Keychain is not available in this environment")
        }
        XCTAssertEqual(keychain.string(forKey: "k"), "secret-1")
        keychain.setString("secret-2", forKey: "k")
        XCTAssertEqual(keychain.string(forKey: "k"), "secret-2")
        keychain.setString(nil, forKey: "k")
        XCTAssertNil(keychain.string(forKey: "k"))
    }
    #endif
}
