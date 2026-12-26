import XCTest
@testable import PicaX

final class DuoUpdateTests: XCTestCase {
    private let installed = ["DuoRunNumber": "37", "BuildCommitFull": "installed"]
    private let run = #"{"workflow_runs":[{"run_number":38,"id":43004362142,"head_sha":"new","head_branch":"iphone-duo-ios27","event":"push","conclusion":"success"}]}"#
    private let artifact = #"{"artifacts":[{"name":"PicaX-iPhoneDuo-unsigned-38","expired":false}]}"#

    func testOnlyLinksToVerifiedDuoRun() async throws {
        let update = try await AppUpdateService.checkForUpdate(environment: installed) { url in
            XCTAssertEqual(url.host, "api.github.com")
            XCTAssertTrue(url.path.hasPrefix("/repos/FBKmai/PicaX-private/actions/"))
            if url.path.hasSuffix("/artifacts") { return Data(self.artifact.utf8) }
            XCTAssertTrue(url.path.hasSuffix("/workflows/build-iphone-duo.yml/runs"))
            return Data(self.run.utf8)
        }
        XCTAssertEqual(update?.number, 38)
        XCTAssertEqual(update?.url.absoluteString, "https://github.com/FBKmai/PicaX-private/actions/runs/43004362142")
    }

    func testDoesNotOfferOlderBuildSameCommitOtherBranchOrPR() async throws {
        for (match, replacement) in [("38", "37"), ("38", "35"), ("new", "installed"),
                                     ("iphone-duo-ios27", "main"), ("success", "failure"), ("push", "pull_request")] {
            let data = Data(run.replacingOccurrences(of: match, with: replacement).utf8)
            let update = try await AppUpdateService.checkForUpdate(environment: installed) { url in
                XCTAssertFalse(url.path.hasSuffix("/artifacts"))
                return data
            }
            XCTAssertNil(update)
        }
    }

    func testDoesNotOfferExpiredOrMissingIPA() async throws {
        for payload in [artifact.replacingOccurrences(of: "false", with: "true"),
                        artifact.replacingOccurrences(of: "unsigned", with: "diagnostics"), #"{"artifacts":[]}"#] {
            let update = try await AppUpdateService.checkForUpdate(environment: installed) { url in
                Data((url.path.hasSuffix("/artifacts") ? payload : self.run).utf8)
            }
            XCTAssertNil(update)
        }
    }
}

final class ReadingBreakClockTests: XCTestCase {
    func testDoesNotCountBackgroundTimeAndOnlyFiresOncePerInterval() {
        var clock = ReadingBreakClock()
        clock.update(minutes: 15, reading: true, now: 0)
        clock.update(minutes: 15, reading: false, now: 600)
        XCTAssertNil(clock.remaining(at: 6000))
        clock.update(minutes: 15, reading: true, now: 6000)
        XCTAssertEqual(clock.remaining(at: 6000), 300)
        XCTAssertFalse(clock.consumeReminder(at: 6299))
        XCTAssertTrue(clock.consumeReminder(at: 6300))
        XCTAssertFalse(clock.consumeReminder(at: 6300))
        XCTAssertTrue(clock.consumeReminder(at: 7200))
    }

    func testChangingIntervalStartsOverAndInvalidSettingsDisableReminder() {
        var clock = ReadingBreakClock()
        clock.update(minutes: 30, reading: true, now: 0)
        clock.update(minutes: 15, reading: true, now: 1000)
        XCTAssertEqual(clock.remaining(at: 1000), 900)
        for interval in [0, -15, Int.max] {
            clock.update(minutes: interval, reading: true, now: 1001)
            XCTAssertNil(clock.remaining(at: 3000))
        }
    }
}
