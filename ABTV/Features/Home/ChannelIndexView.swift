import SwiftUI

struct ChannelIndexView: View {
    let channel: BiliChannel
    let index: BiliChannelIndex
    let play: (VideoCardItem) -> Void

    @State private var groups: [ChannelFilter]?
    @State private var selected: [String: String] = [:]
    @State private var page = 1
    @State private var loadedPage = 0
    @State private var refresh = 0
    @State private var batch: BiliChannelIndex.Page?
    @State private var error: String?
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("全部" + channel.title).font(.system(size: 42, weight: .bold))
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 60).padding(.horizontal, 90)
            if let groups {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(expanded ? groups[...] : groups.prefix(4)) { group in
                            ScrollView(.horizontal) {
                                HStack(spacing: 12) {
                                    ForEach(group.options, id: \.keyword) { option in
                                        let active = selected[group.id] == option.keyword
                                        Button(option.name) {
                                            if !active {
                                                selected[group.id] = option.keyword
                                                reloadFilters()
                                            }
                                        }
                                        .buttonStyle(IndexOptionStyle(selected: active))
                                        .accessibilityLabel(group.title + "，" + option.name)
                                        .accessibilityAddTraits(active ? .isSelected : [])
                                        .accessibilityIdentifier("index.option." + group.id + "." + option.keyword)
                                    }
                                }.padding(.horizontal, 90)
                            }.scrollIndicators(.hidden)
                        }
                        if groups.count > 4 && !expanded {
                            Button { expanded = true } label: {
                                Label("展开更多", systemImage: "chevron.down")
                            }
                            .buttonStyle(IndexOptionStyle(selected: false))
                            .padding(.leading, 90)
                            .accessibilityIdentifier("index.more")
                        }
                    }
                }
                .frame(height: CGFloat(min(groups.count, expanded ? 6 : 4) * 58 + (!expanded && groups.count > 4 ? 58 : 0)))
                .padding(.vertical, 8)
                .scrollIndicators(.hidden)
            }
            if let batch {
                if batch.cards.isEmpty {
                    Text("暂无内容").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    BiliVideoGrid(items: batch.cards, openVideo: play, cardStyle: cardStyle, nearingEnd: {
                        if batch.hasNext && page == loadedPage && error == nil {
                            page += 1
                            refresh += 1
                        }
                    })
                }
            }
            if let error {
                VStack(spacing: 16) {
                    Text(error)
                    Button("重新加载") { self.error = nil; refresh += 1 }
                }
                .frame(maxWidth: .infinity, maxHeight: batch == nil ? .infinity : 120)
            } else if batch == nil {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .buttonStyle(BrowseBubbleStyle())
        .task(id: refresh) {
            guard loadedPage != page else { return }
            do {
                if groups == nil {
                    let filters = try await index.filters()
                    try Task.checkCancellation()
                    for group in filters { selected[group.id] = group.options.first?.keyword }
                    groups = filters
                }
                let result = try await index.page(page, selected: selected)
                try Task.checkCancellation()
                let existing = batch?.cards ?? []
                var ids = Set(existing.map(\.id))
                let next = result.cards.filter { ids.insert($0.id).inserted }
                batch = .init(cards: existing + next, hasNext: result.hasNext && !next.isEmpty)
                loadedPage = page
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    private var cardStyle: CatalogVideoCard.Style {
        if case .series = index { return .seriesIndex }
        return .standard
    }

    private func reloadFilters() {
        page = 1
        loadedPage = 0
        batch = nil
        error = nil
        refresh += 1
    }
}

private struct IndexOptionStyle: ButtonStyle {
    let selected: Bool
    @Environment(\.isFocused) private var focused

    func makeBody(configuration: Configuration) -> some View {
        let pink = Color(red: 1, green: 97 / 255, blue: 134 / 255)
        let restingText = selected ? pink : .white.opacity(0.7)
        return configuration.label
            .font(.system(size: 26, weight: focused || selected ? .semibold : .regular))
            .foregroundStyle(focused ? Color(white: 33 / 255) : restingText)
            .padding(.horizontal, 22)
            .frame(height: 52)
            .background(focused ? Color.white : .clear, in: Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}
