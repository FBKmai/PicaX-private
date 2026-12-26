import XCTest
@testable import PicaX

@MainActor
final class PlatformSessionTests: XCTestCase {
    private func makeService() -> ComicContentService {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SessionStub.self]
        let session = URLSession(configuration: configuration)
        addTeardownBlock { session.invalidateAndCancel() }
        return ComicContentService(session: session)
    }

    private func account(_ platform: ComicPlatform = .picacg, token: String? = "old", password: String? = "fixture") -> PlatformAccount {
        var credential = PlatformCredential.empty
        credential.source = .api
        credential.token = token
        credential.password = password
        return PlatformAccount(platform: platform, username: "reader", credential: credential)
    }

    func testPasswordLoginRetainsRecoverySecretOnlyInVaultPayload() async throws {
        let service = makeService()
        for platform in [ComicPlatform.picacg, .htManga] {
            let signedIn = try await service.validateLogin(platform: platform, username: " reader ", password: " a&+ ")
            XCTAssertTrue(signedIn.recoveryPassword == " a&+ ")
            XCTAssertTrue(signedIn.credential.secrets.password == signedIn.recoveryPassword)
            XCTAssertFalse(signedIn.credential.removingSecrets().hasSensitiveData)
            let encoded = try JSONEncoder().encode(signedIn)
            XCTAssertTrue(try JSONDecoder().decode(PlatformAccount.self, from: encoded).credential.password == nil)
        }
        XCTAssertTrue(" a&+ ".loginFormValue == "%20a%26%2B%20")
    }

    func testImportCredentialsOnlyTravelInMemoryAndRespectSelection() throws {
        var preview = PicaXBackup(formatVersion: 1, createdAt: Date(), includedContent: [.accounts], defaults: [:], downloadFiles: [])
        preview.importedAccounts = [account()]
        let selected = BackupService.filteredBackup(preview, includedContent: [.accounts])
        XCTAssertTrue(selected.importedAccounts?.first?.recoveryPassword != nil)
        XCTAssertTrue(BackupService.filteredBackup(preview, includedContent: []).importedAccounts == nil)
        let decoded = try JSONDecoder().decode(PicaXBackup.self, from: JSONEncoder().encode(selected))
        XCTAssertTrue(decoded.importedAccounts == nil)
    }

    func testStoredTokenWinsAndBothKindsOf401RenewJustOnce() async throws {
        let service = makeService()
        for token in ["valid", "old", "envelope"] {
            let store = SessionStore(account(token: token))
            let accounts = store.service()
            let snapshot = try XCTUnwrap(accounts.account(for: .picacg))
            _ = try await service.loadPicacgProfile(account: snapshot)
            _ = try await service.loadPicacgProfile(account: snapshot) // stale copy, same login
            XCTAssertEqual(store.saves, token == "valid" ? 0 : 1)
            XCTAssertTrue(store.account?.credential.token == (token == "valid" ? "valid" : "new"))
            XCTAssertNil(accounts.reloginMessage(for: .picacg))
        }
    }

    func testLegacyPasswordOnlyAccountRestoresAtLaunchAndThrottlesForeground() async throws {
        let store = SessionStore(account(token: nil))
        let accounts = store.service()
        await accounts.restoreSessionsIfNeeded(service: makeService())
        XCTAssertEqual(store.saves, 1)
        XCTAssertTrue(store.account?.credential.token == "new")
        let session = try XCTUnwrap(accounts.account(for: .picacg)?.session)
        XCTAssertFalse(session.beginCheck(minimumInterval: 300))
        XCTAssertFalse(ComicPlatform.hitomi.supportsSessionCheck)
        XCTAssertFalse(ComicPlatform.local.supportsSessionCheck)
    }

    func testTokenOnlyRejectionNeedsManualLoginButDoesNotEraseAccount() async throws {
        let store = SessionStore(account(password: nil))
        let accounts = store.service()
        await accounts.restoreSessionsIfNeeded(service: makeService())
        XCTAssertNotNil(accounts.reloginMessage(for: .picacg))
        XCTAssertTrue(accounts.isLoggedIn(.picacg))
        XCTAssertEqual(store.saves, 0)
        try accounts.saveValidatedAccount(account(token: "valid"))
        XCTAssertNil(accounts.reloginMessage(for: .picacg))
    }

    func testSecondRejectionStopsRetryAndSubsequentAutomaticAttempts() async throws {
        let store = SessionStore(account())
        let accounts = store.service()
        let snapshot = try XCTUnwrap(accounts.account(for: .picacg))
        let service = makeService()
        var attempts = 0
        for _ in 0..<2 {
            do {
                try await service.withAuthenticatedSession(snapshot) { _ -> Void in
                    attempts += 1
                    throw ComicContentError.server("HTTP 401")
                }
                XCTFail("Expected rejection")
            } catch ComicContentError.loginRequired { }
        }
        XCTAssertEqual(attempts, 2)
        XCTAssertEqual(store.saves, 1)
        XCTAssertNotNil(accounts.reloginMessage(for: .picacg))
    }

    func testTransientErrorsDoNotSignInOrClearCredentials() async throws {
        let store = SessionStore(account())
        let accounts = store.service()
        let snapshot = try XCTUnwrap(accounts.account(for: .picacg))
        let errors: [Error] = [URLError(.timedOut), CancellationError(), ComicContentError.server("HTTP 403"),
                               ComicContentError.server("HTTP 503"), ComicContentError.invalidResponse("parse")]
        let service = makeService()
        for error in errors {
            do {
                try await service.withAuthenticatedSession(snapshot) { _ -> Void in throw error }
                XCTFail("Expected request failure")
            } catch { XCTAssertFalse(ComicContentService.isSessionRejection(error)) }
        }
        XCTAssertEqual(store.saves, 0)
        XCTAssertTrue(accounts.account(for: .picacg) == snapshot)
        XCTAssertNil(accounts.reloginMessage(for: .picacg))
    }

    func testConcurrentRecoveryAndDelayedRejectionShareOneWrite() async throws {
        let store = SessionStore(account())
        let accounts = store.service()
        let original = try XCTUnwrap(accounts.account(for: .picacg))
        let session = try XCTUnwrap(original.session)
        var renewals = 0
        let tasks = (0..<6).map { _ in
            Task { @MainActor in
                try await session.recover(original) {
                    renewals += 1
                    await Task.yield()
                    return self.account(token: "new")
                }
            }
        }
        for task in tasks {
            let result = try await task.value
            XCTAssertTrue(result.credential.token == "new")
        }
        XCTAssertEqual(renewals, 1)
        XCTAssertEqual(store.saves, 1)
        XCTAssertTrue(accounts.account(for: .picacg)?.credential.token == "new")
    }

    func testLogoutAndExplicitReplacementFenceOffInflightAndStaleRequests() async throws {
        for replace in [false, true] {
            let store = SessionStore(account())
            let accounts = store.service()
            let original = try XCTUnwrap(accounts.account(for: .picacg))
            let session = try XCTUnwrap(original.session)
            do {
                _ = try await session.recover(original) {
                    try accounts.logout(platform: .picacg)
                    if replace { try accounts.saveValidatedAccount(self.account(token: "replacement")) }
                    return self.account(token: "late")
                }
                XCTFail("Late result after logout")
            } catch is CancellationError { }
            XCTAssertThrowsError(try session.current(.picacg))
            XCTAssertEqual(store.saves, replace ? 1 : 0)
            XCTAssertEqual(accounts.isLoggedIn(.picacg), replace)
            XCTAssertTrue(store.account?.credential.token == (replace ? "replacement" : nil))
        }
    }

    func testFailedRenewalIsThrottledWithoutLogoutOrReauthenticationPrompt() async throws {
        let store = SessionStore(account())
        let accounts = store.service()
        let original = try XCTUnwrap(accounts.account(for: .picacg))
        let session = try XCTUnwrap(original.session)
        var renewals = 0
        for _ in 0..<2 {
            do {
                _ = try await session.recover(original) {
                    renewals += 1
                    throw URLError(.notConnectedToInternet)
                }
                XCTFail("Expected temporary failure")
            } catch { XCTAssertFalse(ComicContentService.isSessionRejection(error)) }
        }
        XCTAssertEqual(renewals, 1)
        XCTAssertEqual(store.saves, 0)
        XCTAssertTrue(accounts.account(for: .picacg) == original)
        XCTAssertNil(accounts.reloginMessage(for: .picacg))
    }

    func testExpiredWebCookiesNeverUsePasswordAndPromptForNewWebLogin() async throws {
        for platform in [ComicPlatform.eHentai, .nhentai, .htManga] {
            var web = account(platform, token: nil)
            web.credential.source = .web
            web.credential.cookies = [StoredHTTPCookie(name: "sessionid", value: "fixture", domain: ".nhentai.net", expiresDate: .distantPast)]
            let store = SessionStore(nil)
            let accounts = store.service()
            try accounts.saveValidatedAccount(web)
            XCTAssertTrue(store.account?.credential.password == nil)
            await accounts.restoreSessionsIfNeeded(service: makeService())
            XCTAssertNotNil(accounts.reloginMessage(for: platform))
            XCTAssertEqual(store.saves, 1)
        }
    }

    func testWebLoginPageWithHTTP200OnlyRecoversForNativePasswordLogin() async throws {
        let service = makeService()
        let base = service.htMangaBaseURL
        let host = try XCTUnwrap(URL(string: base)?.host)
        for source in [PlatformCredentialSource.api, .web] {
            var ht = account(.htManga, token: nil)
            ht.credential.source = source
            ht.credential.baseURL = base
            ht.credential.cookies = [StoredHTTPCookie(name: "member", value: "expired", domain: host)]
            let store = SessionStore(ht)
            let accounts = store.service()
            await accounts.restoreSessionsIfNeeded(service: service)
            XCTAssertEqual(store.saves, source == .api ? 1 : 0)
            XCTAssertEqual(accounts.reloginMessage(for: .htManga) != nil, source == .web)
        }
    }

    func testEhentaiRejectsExpiredMemberCookieEvenWithOtherCookies() throws {
        var web = account(.eHentai, token: nil, password: nil)
        web.credential.cookies = [
            StoredHTTPCookie(name: "ipb_member_id", value: "1", domain: ".e-hentai.org"),
            StoredHTTPCookie(name: "ipb_pass_hash", value: "fixture", domain: ".e-hentai.org", expiresDate: .distantPast)
        ]
        XCTAssertThrowsError(try makeService().ehentaiAccountHeaders(account: web, referer: "https://e-hentai.org")) {
            XCTAssertTrue(ComicContentService.isSessionRejection($0))
        }
    }

    func testNhentaiRotatesTokensAndSupportsWebSessionCookieWithoutPassword() async throws {
        let service = makeService()
        var web = account(.nhentai, password: nil)
        web.credential.source = .web
        web.credential.refreshToken = "rotate"
        let store = SessionStore(web)
        let accounts = store.service()
        await accounts.restoreSessionsIfNeeded(service: service)
        XCTAssertEqual(store.saves, 1)
        XCTAssertTrue(store.account?.credential.refreshToken == "next")
        XCTAssertTrue(store.account?.credential.cookies.contains { $0.name == "access_token" && $0.value == "new" } == true)
        XCTAssertNil(accounts.reloginMessage(for: .nhentai))
        web.credential.token = nil
        web.credential.refreshToken = nil
        web.credential.cookies = [StoredHTTPCookie(name: "sessionid", value: "fixture", domain: ".nhentai.net")]
        let headers = try service.nhentaiAuthHeaders(account: web)
        XCTAssertNil(headers["Authorization"])
        XCTAssertTrue(headers["Cookie"] != nil)
    }
}

@MainActor
private final class SessionStore {
    var account: PlatformAccount?
    var saves = 0

    init(_ account: PlatformAccount?) { self.account = account }

    func service() -> PlatformAccountService {
        PlatformAccountService(store: .init(
            load: { self.account.map { [$0.platform: $0] } ?? [:] },
            save: { self.account = $0; self.saves += 1 },
            delete: { _ in self.account = nil }
        ))
    }
}

private nonisolated final class SessionStub: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let authorization = request.value(forHTTPHeaderField: "Authorization")
        var status = 200
        var headers = [String: String]()
        let text: String
        switch url.path {
        case "/auth/sign-in":
            text = #"{"data":{"token":"new"}}"#
        case "/users/profile" where authorization == "envelope":
            text = #"{"code":"401","message":"expired"}"#
        case "/users/profile" where authorization == "valid" || authorization == "new":
            text = #"{"data":{"user":{"_id":"1","name":"reader"}}}"#
        case "/api/v2/auth/refresh":
            text = #"{"access_token":"new","refresh_token":"next"}"#
        case "/api/v2/favorites" where authorization == "User new":
            text = #"{"result":[]}"#
        case "/users-users_fav.html":
            text = request.value(forHTTPHeaderField: "Cookie")?.contains("member=fixture") == true
                ? "favorites" : #"<input name="login_name"><input name="login_pass">"#
        case "/users-check_login.html":
            text = #"{"ret":1,"html":"ok"}"#
            headers["Set-Cookie"] = "member=fixture; Path=/; Secure"
        default:
            status = 401
            text = "{}"
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
