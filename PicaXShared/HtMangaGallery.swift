import Foundation

nonisolated enum HtMangaGallery {
    static let defaultBaseURL = "https://www.wnacg.com"

    static func imageURLs(in html: String) -> [String] {
        // The gallery can be embedded in document.writeln with escaped quotes.
        let source = html.replacingOccurrences(of: #"\/"#, with: "/")
            .replacingOccurrences(of: #"\""#, with: "\"")
            .replacingOccurrences(of: "&amp;", with: "&")
        let gallery = source.range(of: #"\bimglist\s*=\s*\[[\s\S]*?\]\s*;"#, options: .regularExpression)
        let range = NSRange(gallery ?? source.startIndex..<source.endIndex, in: source)
        var seen = Set<String>()
        return imagePattern.matches(in: source, range: range).compactMap { match in
            guard let range = Range(match.range, in: source) else { return nil }
            let raw = source[range]
            let url = raw.hasPrefix("//") ? "https:" + raw : String(raw)
            return seen.insert(url).inserted ? url : nil
        }
    }

    // Keep the entire signed query, including its original percent encoding.
    private static let imagePattern = try! NSRegularExpression(
        pattern: #"(?:https?:)?//[^"'\\\s,}?#]+\.(?:jpe?g|png|webp|gif|avif)(?:\?[^"'\\\s]*)?"#,
        options: [.caseInsensitive]
    )

    static func isImageHost(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host.hasSuffix(".qy0.ru") || host.hasSuffix(".wnimg2.cfd") || host.hasSuffix(".wnacg.com")
    }
}
