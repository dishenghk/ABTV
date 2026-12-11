import SwiftUI

private enum ReturnedVideoKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    var returnedVideoID: String? {
        get { self[ReturnedVideoKey.self] }
        set { self[ReturnedVideoKey.self] = newValue }
    }
}

struct BiliVideoGrid: View {
    let items: [VideoCardItem]
    let openVideo: (VideoCardItem) -> Void
    var openHistory: (() -> Void)?
    var isLoggedIn = false
    var groupBySection = false
    var cardStyle: CatalogVideoCard.Style = .standard
    var nearingEnd: (() -> Void)?

    @Environment(\.returnedVideoID) private var returnedVideoID
    @State private var lastOpened: String?
    @FocusState private var focused: String?
    @Namespace private var focusScope

    private let historyID = "home.recent-history"
    private let fourColumns = Array(repeating: GridItem(.fixed(426), spacing: 18, alignment: .top), count: 4)
    private let fiveColumns = Array(repeating: GridItem(.fixed(338), spacing: 17, alignment: .top), count: 5)

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let openHistory {
                        featured(openHistory: openHistory)
                        ForEach(sections, id: \.id) { section in
                            Text(section.title)
                                .font(.system(size: 36))
                                .foregroundStyle(.white.opacity(0.7))
                                .padding(.leading, 9)
                                .padding(.top, 33)
                                .padding(.bottom, 27)
                                .accessibilityAddTraits(.isHeader)
                            LazyVGrid(columns: fourColumns, spacing: 18) {
                                ForEach(section.items) { video in
                                    videoButton(video, style: .compact)
                                }
                            }
                        }
                    } else if groupBySection {
                        ForEach(sections, id: \.id) { section in
                            if !section.title.isEmpty {
                                Text(section.title).font(.system(size: 32, weight: .medium))
                                    .padding(.leading, 9).padding(.vertical, 16)
                                    .accessibilityAddTraits(.isHeader)
                            }
                            LazyVGrid(columns: fiveColumns, spacing: 24) {
                                ForEach(section.items) { video in
                                    videoButton(video, style: cardStyle)
                                }
                            }
                        }
                    } else {
                        LazyVGrid(columns: fiveColumns, spacing: 24) {
                            ForEach(items) { video in
                                videoButton(video, style: cardStyle)
                            }
                        }
                    }
                }
                .frame(width: 1758, alignment: .leading)
                .padding(.top, 16)
                .padding(.bottom, 100)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .focusScope(focusScope)
            .onChange(of: focused) { _, id in
                if let nearingEnd, let id, items.suffix(10).contains(where: { $0.id == id }) { nearingEnd() }
            }
            .task(id: returnedVideoID) {
                guard let lastOpened, returnedVideoID == nil || returnedVideoID == lastOpened,
                      items.contains(where: { $0.id == lastOpened }) || lastOpened == historyID else { return }
                scroll.scrollTo(lastOpened, anchor: .center)
                await Task.yield()
                if !Task.isCancelled { focused = lastOpened }
            }
        }
    }

    private var sections: [(id: String, title: String, items: [VideoCardItem])] {
        var groups: [(id: String, title: String, items: [VideoCardItem])] = []
        for item in items.dropFirst(openHistory == nil ? 0 : 5) {
            let title = item.sectionTitle ?? "更多推荐"
            if groups.last?.title == title {
                groups[groups.count - 1].items.append(item)
            } else {
                groups.append((item.id, title, [item]))
            }
        }
        return groups
    }

    @ViewBuilder
    private func featured(openHistory: @escaping () -> Void) -> some View {
        HStack(spacing: 18) {
            ForEach(items.prefix(2)) { video in
                videoButton(video, style: .featured)
            }
        }
        HStack(spacing: 18) {
            ForEach(items.dropFirst(2).prefix(3)) { video in
                videoButton(video, style: .compact)
            }
            Button {
                lastOpened = historyID
                openHistory()
            } label: {
                HomeHistoryCard(isLoggedIn: isLoggedIn, focused: focused == historyID)
            }
            .buttonStyle(BareTVButtonStyle())
            .focusEffectDisabled()
            .focused($focused, equals: historyID)
            .prefersDefaultFocus(lastOpened == historyID, in: focusScope)
            .accessibilityIdentifier(historyID)
            .id(historyID)
        }
        .padding(.top, 18)
    }

    private func videoButton(_ video: VideoCardItem, style: CatalogVideoCard.Style) -> some View {
        Button {
            lastOpened = video.id
            openVideo(video)
        } label: {
            CatalogVideoCard(item: video, style: style, focused: focused == video.id)
        }
        .buttonStyle(BareTVButtonStyle())
        .focusEffectDisabled()
        .focused($focused, equals: video.id)
        .prefersDefaultFocus(lastOpened == video.id, in: focusScope)
        .zIndex(focused == video.id ? 1 : 0)
        .accessibilityLabel(video.title(focused: focused == video.id))
        .accessibilityIdentifier("video.\(video.id)")
        .id(video.id)
    }
}
