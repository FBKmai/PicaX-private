#if DEBUG && os(iOS)
import Foundation
import SwiftUI

struct DuoUITestFixture: View {
    static let isEnabled = ProcessInfo.processInfo.arguments.contains("-PicaXDuoUITests")
    private static let chapters = (1...200).map { number in
        ComicChapter(id: "fixture-\(number)", title: "第\(number)集", subtitle: nil)
    }

    @Environment(\.horizontalSizeClass) private var widthClass
    @State private var presentedTab: ReaderChapterSheetTab?
    @State private var selections: [Int] = []
    @State private var viewport: CGSize = .zero
    @StateObject private var accounts = PlatformAccountService(store: .init(
        load: { [:] }, save: { _ in }, delete: { _ in }
    ))

    private var viewportDescription: String {
        let orientation = viewport.height > viewport.width ? "portrait" : "landscape"
        let sizeClass = widthClass == .regular ? "regular" : "compact"
        return "\(orientation) \(Int(viewport.width))x\(Int(viewport.height)) \(sizeClass)"
    }

    var body: some View {
        PicaxNavigationContainer {
            VStack(spacing: 24) {
                Button("章节") { presentedTab = .chapters }
                    .accessibilityIdentifier("duo.openChapters")
                    .accessibilityValue(viewportDescription)

                if let index = selections.last {
                    Text(verbatim: "onSelect(\(index)) #\(selections.count)")
                        .accessibilityIdentifier("duo.selection")
                }

                NavigationLink("平台账号") {
                    PlatformAccountsSettingsView()
                        .environmentObject(accounts)
                }
                .accessibilityIdentifier("duo.openPlatforms")

                ForEach([ComicPlatform.picacg, .nhentai]) { platform in
                    NavigationLink(platform.title) {
                        PlatformLoginView(platform: platform)
                            .environmentObject(accounts)
                    }
                    .accessibilityIdentifier("duo.login.\(platform.id)")
                }
            }
            .sheet(item: $presentedTab) { tab in
                ReaderChapterPickerSheet(
                    chapters: Self.chapters,
                    selectedIndex: 62,
                    initialTab: tab,
                    listContext: nil,
                    onSelectReadingListEntry: { _ in }
                ) { index in
                    presentedTab = nil
                    selections.append(index)
                }
                .dynamicTypeSize(ProcessInfo.processInfo.arguments.contains("-PicaXLargeText") ? .accessibility3 : .large)
                .picaxPresentationDetents([.medium, .large])
            }
        }
        .background {
            GeometryReader { geometry in
                Color.clear
                    .onAppear { viewport = geometry.size }
                    .onChange(of: geometry.size) { viewport = $0 }
            }
        }
    }
}
#endif
