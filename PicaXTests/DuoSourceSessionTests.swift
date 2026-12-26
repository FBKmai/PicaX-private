import XCTest
@testable import PicaX

@MainActor
final class DuoSourceSessionTests: XCTestCase {
    func testAccountRestartRecoversSecretFromSeparateStoreAndLogoutDeletesBoth() throws {
        // Exercise the same secure serialization as PlatformCredentialVault under an isolated test service.
        let namespace = "PicaXTests.credentials.\(UUID().uuidString)"
        let key = ComicPlatform.picacg.id
        defer { try? SecureCodableStore.delete(service: namespace, account: key) }
        var metadata: Data?
        let store = PlatformAccountService.Store(load: {
            guard let data = metadata,
                  var account = try? JSONDecoder().decode(PlatformAccount.self, from: data),
                  let secrets = try? SecureCodableStore.load(PlatformCredentialSecrets.self, service: namespace, account: key)
            else { return [:] }
            account.credential = account.credential.applying(secrets)
            return [.picacg: account]
        }, save: { account in
            try SecureCodableStore.save(account.credential.secrets, service: namespace, account: key)
            var redacted = account
            redacted.credential = account.credential.removingSecrets()
            metadata = try JSONEncoder().encode(redacted)
        }, delete: { _ in
            try SecureCodableStore.delete(service: namespace, account: key)
            metadata = nil
        })
        var login = PlatformCredential.empty
        login.password = UUID().uuidString
        login.token = UUID().uuidString
        login.source = .api
        let first = PlatformAccountService(store: store)
        try first.saveValidatedAccount(PlatformAccount(platform: .picacg, username: "fixture", credential: login))
        let redacted = try JSONDecoder().decode(PlatformAccount.self, from: XCTUnwrap(metadata))
        XCTAssertFalse(redacted.credential.hasSensitiveData)
        let second = PlatformAccountService(store: store)
        XCTAssertTrue(second.account(for: .picacg)?.recoveryPassword == login.password)
        XCTAssertTrue(second.account(for: .picacg)?.credential.token == login.token)
        try second.logout(platform: .picacg)
        XCTAssertNil(metadata)
        XCTAssertNil(try SecureCodableStore.load(PlatformCredentialSecrets.self, service: namespace, account: key))
    }

    func testGalleryOnlyReceivesItsOwnCookiesAndCDNRemainsAnonymous() throws {
        var web = PlatformCredential.empty
        web.source = .web
        web.cookies = [
            StoredHTTPCookie(name: "ipb_member_id", value: "42", domain: ".e-hentai.org"),
            StoredHTTPCookie(name: "ipb_pass_hash", value: "fixture", domain: ".e-hentai.org"),
            StoredHTTPCookie(name: "igneous", value: "private", domain: ".exhentai.org"),
            StoredHTTPCookie(name: "unrelated", value: "other", domain: ".example.com")
        ]
        let account = PlatformAccount(platform: .eHentai, username: "reader", credential: web)
        let visible = try XCTUnwrap(EhentaiImageHost(URL(string: "https://s.e-hentai.org/cover")!))
        let alternate = try XCTUnwrap(EhentaiImageHost(URL(string: "https://s.exhentai.org/cover")!))
        let cdn = try XCTUnwrap(EhentaiImageHost(URL(string: "https://ehgt.org/cover")!))
        let normalCookies = try XCTUnwrap(visible.headers(account: account)["Cookie"])
        let alternateCookies = try XCTUnwrap(alternate.headers(account: account)["Cookie"])
        XCTAssertTrue(normalCookies.contains("ipb_member_id=42"))
        XCTAssertFalse(normalCookies.contains("igneous"))
        XCTAssertTrue(alternateCookies.contains("igneous=private"))
        XCTAssertFalse(alternateCookies.contains("unrelated"))
        XCTAssertNil(cdn.headers(account: account)["Cookie"])
        XCTAssertNil(ComicContentService.galleryDomain(URL(string: "https://exhentai.org.example.org/cover")!))
        XCTAssertNil(ComicContentService.galleryDomain(URL(string: "http://exhentai.org/cover")!))
    }

    func testImageRequestsCarrySourceRefererButNoAccountCookies() async throws {
        for host in ["w1.gold-usergeneratedcontent.net", "img4.qy0.ru"] {
            let url = try XCTUnwrap(URL(string: "https://\(host)/page.webp?verify=a%2Bb"))
            let request = await ImageCacheService.imageRequest(for: url)
            XCTAssertEqual(request.url, url)
            XCTAssertNotNil(request.value(forHTTPHeaderField: "Referer"))
            XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
        }
    }
}
