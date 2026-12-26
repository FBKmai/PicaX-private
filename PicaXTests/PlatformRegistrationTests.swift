import Foundation
import XCTest
@testable import PicaX

final class PlatformRegistrationTests: XCTestCase {
    @MainActor
    func testFirstPartyRegistrationEntries() {
        XCTAssertEqual(ComicPlatform.picacg.registrationURL?.host, "www.picacomic.com")
        XCTAssertEqual(ComicPlatform.jmComic.registrationURL?.host, "18comic.vip")
        XCTAssertEqual(ComicPlatform.nhentai.registrationURL?.absoluteString, "https://nhentai.net/register")
        XCTAssertEqual(ComicPlatform.eHentai.registrationURL?.host, "forums.e-hentai.org")
        XCTAssertEqual(ComicPlatform.htManga.registrationURL?.absoluteString, "https://www.wnacg.com/users-reg.html")
        XCTAssertNil(ComicPlatform.hitomi.registrationURL)
        XCTAssertNil(ComicPlatform.local.registrationURL)
        XCTAssertNil(ComicPlatform.picacg.registrationLoginURL)
        XCTAssertNil(ComicPlatform.jmComic.registrationLoginURL)
    }

    @MainActor
    func testRegistrationAndLoginStayOnTrustedOrigins() throws {
        for platform in [ComicPlatform.nhentai, .eHentai, .htManga] {
            XCTAssertTrue(platform.allowsRegistrationNavigation(try XCTUnwrap(platform.registrationURL)))
            XCTAssertTrue(platform.allowsRegistrationNavigation(try XCTUnwrap(platform.registrationLoginURL)))
            for text in ["http://nhentai.net/", "https://nhentai.net.example.org/", "https://example.org@nhentai.net/",
                         "https://nhentai.net:8443/", "https://forums.e-hentai.org.example.org/", "https://evil.wnacg.com/"] {
                XCTAssertFalse(platform.allowsRegistrationNavigation(try XCTUnwrap(URL(string: text))))
            }
        }
    }

    @MainActor
    func testGuestCookiesAreNotLoginEvidence() {
        let guest = StoredHTTPCookie(name: "XSRF-TOKEN", value: "test", domain: "nhentai.net")
        var session = StoredHTTPCookie(name: "sessionid", value: "test", domain: "nhentai.net")
        XCTAssertFalse(ComicPlatform.nhentai.hasWebSessionCandidate([guest]))
        XCTAssertTrue(ComicPlatform.nhentai.hasWebSessionCandidate([session]))
        session.expiresDate = .distantPast
        XCTAssertFalse(ComicPlatform.nhentai.hasWebSessionCandidate([guest, session]))
        let member = StoredHTTPCookie(name: "ipb_member_id", value: "42", domain: ".e-hentai.org")
        let hash = StoredHTTPCookie(name: "ipb_pass_hash", value: "test", domain: ".e-hentai.org")
        XCTAssertFalse(ComicPlatform.eHentai.hasWebSessionCandidate([member]))
        XCTAssertFalse(ComicPlatform.eHentai.hasWebSessionCandidate([hash]))
        XCTAssertTrue(ComicPlatform.eHentai.hasWebSessionCandidate([member, hash]))
        XCTAssertFalse(ComicPlatform.htManga.hasWebSessionCandidate([]))
    }
}
