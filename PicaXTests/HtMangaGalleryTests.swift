import XCTest
@testable import PicaX

final class HtMangaGalleryTests: XCTestCase {
    func testSignedGalleryKeepsQueryAndOrderWithoutPageDecorations() {
        let html = #"""
        <img src="//t4.qy0.ru/data/t/cover.jpg">
        document.writeln("var imglist = [{url: fast_img_host+\"//img5.qy0.ru/data/001.jpg?verify=123-a%2Bb&amp;v=1\",caption:\"[001]\"},
          {url: 'https:\/\/img5.qy0.ru\/data\/002.webp?verify=456'}, {url: '//img5.qy0.ru/data/002.webp?verify=456'}];");
        """#
        XCTAssertEqual(HtMangaGallery.imageURLs(in: html), [
            "https://img5.qy0.ru/data/001.jpg?verify=123-a%2Bb&v=1",
            "https://img5.qy0.ru/data/002.webp?verify=456"
        ])
    }
}
