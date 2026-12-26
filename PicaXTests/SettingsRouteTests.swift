import XCTest
@testable import PicaX

@MainActor
final class SettingsRouteTests: XCTestCase {
    func testRoutesHaveUniqueIdentifiers() {
        XCTAssertEqual(
            Set(SettingsRoute.allCases.map(\.id)).count,
            SettingsRoute.allCases.count
        )
    }

    func testKeywordSearchFindsDirectDestination() {
        let matches = SettingsRoute.allCases.filter { $0.matches("自动翻页") }

        XCTAssertEqual(matches, [.reader])
    }

    func testDuoSettingsAreDiscoverable() {
        XCTAssertTrue(SettingsRoute.platformAccounts.matches("哔咔 注册"))
        XCTAssertTrue(SettingsRoute.platformAccounts.matches("自动登录"))
        XCTAssertTrue(SettingsRoute.reader.matches("休息提醒"))
        XCTAssertTrue(SettingsRoute.about.matches("Duo 更新"))
    }

    func testSearchSupportsMultipleTerms() {
        let matches = SettingsRoute.allCases.filter { $0.matches("搜索 历史") }

        XCTAssertEqual(matches, [.search])
    }

    func testEmptySearchKeepsEveryDirectDestination() {
        let matches = SettingsRoute.allCases.filter { $0.matches("   ") }

        XCTAssertEqual(matches, SettingsRoute.allCases)
    }
}
