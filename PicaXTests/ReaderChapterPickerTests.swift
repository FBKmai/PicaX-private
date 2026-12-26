import XCTest
#if os(iOS)
import SwiftUI
import UIKit
#endif
@testable import PicaX

@MainActor
final class ReaderChapterPickerTests: XCTestCase {
    func testEpisode64UsesOriginalIndexAndDoesNotMatch164Or640() {
        let chapters = (1...640).map { ComicChapter(id: "\($0)", title: "第\($0)集", subtitle: nil) }
        for query in ["64", " 第 ６４ 集 ", "第064话", "64章"] {
            let results = ReaderChapterPickerResults(chapters: chapters, selectedIndex: 62, query: query)
            XCTAssertEqual(results.indices, [63], query)
            XCTAssertEqual(results.scrollTarget, 63, query)
            XCTAssertEqual(results.currentIndex, 62, query)
        }
    }

    func testNumberFindsPositionAndNonContiguousTitleButNotPlatformID() {
        let chapters = [
            ComicChapter(id: "2", title: "序章", subtitle: "2"),
            ComicChapter(id: "a", title: "启程", subtitle: nil),
            ComicChapter(id: "b", title: "第 ２ 话", subtitle: nil),
            ComicChapter(id: "c", title: "第64集 完结", subtitle: nil)
        ]
        let byPosition = ReaderChapterPickerResults(chapters: chapters, selectedIndex: 0, query: "2")
        XCTAssertEqual(byPosition.indices, [1, 2])
        let byTitle = ReaderChapterPickerResults(chapters: chapters, selectedIndex: 0, query: "64")
        XCTAssertEqual(byTitle.indices, [3])
        XCTAssertEqual(byTitle.scrollTarget, 3)
    }

    func testTitleSearchPreservesOrderAndDistinctRowsEvenForDuplicateIDs() {
        let chapters = ["开篇", "番外 Part A", "终章", "番外 PART B"].map {
            ComicChapter(id: "duplicate", title: $0, subtitle: nil)
        }
        let results = ReaderChapterPickerResults(chapters: chapters, selectedIndex: 3, query: "  part\n")
        XCTAssertEqual(results.indices, [1, 3])
        XCTAssertEqual(results.scrollTarget, 1)
        XCTAssertEqual(results.currentIndex, 3)
    }

    func testClearingEmptyResultsRestoresAllRowsAndCurrentChapter() {
        let chapters = (1...120).map { ComicChapter(id: "\($0)", title: "第\($0)集", subtitle: nil) }
        for query in ["不存在", "0", String(repeating: "9", count: 50)] {
            let filtered = ReaderChapterPickerResults(chapters: chapters, selectedIndex: 63, query: query)
            XCTAssertTrue(filtered.indices.isEmpty)
            XCTAssertNil(filtered.scrollTarget)
            XCTAssertEqual(filtered.currentIndex, 63)
        }
        for query in ["", " \n\t"] {
            let restored = ReaderChapterPickerResults(chapters: chapters, selectedIndex: 63, query: query)
            XCTAssertFalse(restored.isFiltering)
            XCTAssertEqual(restored.indices, Array(chapters.indices))
            XCTAssertEqual(restored.scrollTarget, 63)
        }
    }

    func testEmptyBookOrStaleSelectionNeverScrollsToInvalidIndex() {
        let empty = ReaderChapterPickerResults(chapters: [], selectedIndex: 0, query: "")
        XCTAssertNil(empty.currentIndex)
        XCTAssertNil(empty.scrollTarget)
        let chapters = [ComicChapter(id: "a", title: "序章", subtitle: nil)]
        for index in [-1, chapters.count] {
            let results = ReaderChapterPickerResults(chapters: chapters, selectedIndex: index, query: "")
            XCTAssertEqual(results.indices, [0])
            XCTAssertNil(results.currentIndex)
            XCTAssertNil(results.scrollTarget)
        }
    }

    #if os(iOS)
    func testChapterButtonFillsProposedWidthAndKeepsMinimumHeight() throws {
        guard #available(iOS 16.0, *) else { throw XCTSkip("Requires UIHostingController.sizeThatFits") }
        let chapter = ComicChapter(id: "64", title: "第64集", subtitle: nil)
        for isCurrent in [false, true] {
            for typeSize in [DynamicTypeSize.large, .accessibility3] {
                let button = ComicChapterButton(chapter: chapter, isCurrent: isCurrent) {}
                    .dynamicTypeSize(typeSize)
                let host = UIHostingController(rootView: button)
                for width in [CGFloat(280), 390, 760] {
                    let size = host.sizeThatFits(in: CGSize(width: width, height: 1000))
                    XCTAssertEqual(size.width, width, accuracy: 1)
                    XCTAssertGreaterThanOrEqual(size.height, 44)
                }
            }
        }
    }
    #endif
}
