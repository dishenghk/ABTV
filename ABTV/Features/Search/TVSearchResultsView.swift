import SwiftUI

struct TVSearchResultsView: View {
    let keyword: String
    let openVideo: (VideoCardItem) -> Void

    @State private var category = TVSearchCategory.all
    @State private var categories: [TVSearchCategory] = [.all]
    @State private var page = 1
    @State private var revision = 0
    @State private var response: TVSearchResults?
    @State private var errorMessage: String?
    @State private var videoOrder: TVVideoSearchOrder = .relevance
    @FocusState private var focusedOrder: TVVideoSearchOrder?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("搜索结果 · " + keyword).font(.system(size: 42, weight: .bold))
                .padding(.horizontal, 90).padding(.top, 60)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 24) {
                ForEach(categories, id: \.self) { tab in
                    Button {
                        if category != tab { show(tab, page: 1) }
                    } label: {
                        Text(tab.title).fontWeight(tab == category ? .bold : .regular)
                            .overlay(alignment: .bottom) {
                                if tab == category {
                                    Capsule().fill(Color(red: 1, green: 0.38, blue: 0.53))
                                        .frame(height: 4).offset(y: 6)
                                }
                            }
                    }
                    .accessibilityAddTraits(tab == category ? [.isSelected] : [])
                    .accessibilityIdentifier("results.tab." + tab.rawValue)
                }
                Spacer()
                if page > 1 {
                    Button("上一页") { show(category, page: page - 1) }
                    Text("第\(page)页").font(.system(size: 24))
                }
                if response?.hasNextPage(page, category: category) == true {
                    Button("下一页") { show(category, page: page + 1) }
                        .accessibilityIdentifier("results.next")
                }
            }
            .buttonStyle(BrowseBubbleStyle()).focusSection()
            .padding(.horizontal, 90).padding(.vertical, 28)

            if category == .videos {
                videoSortControls
            }

            if let errorMessage {
                VStack(spacing: 28) {
                    Text(errorMessage).font(.system(size: 30))
                    Button("重新加载") { show(category, page: page) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("catalog.error")
            } else if let response {
                let cards = response.cards
                if cards.isEmpty {
                    Text("什么都没有呢～换个词试试吧").font(.system(size: 32)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityIdentifier("catalog.empty")
                } else {
                    BiliVideoGrid(items: cards, openVideo: openVideo, groupBySection: category == .all)
                        .id(revision)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: revision) {
            guard response == nil, errorMessage == nil else { return }
            do {
                let result = try await TVSearchResults.load(keyword: keyword, category: category, page: page,
                                                            videoOrder: videoOrder)
                try Task.checkCancellation()
                if category == .all { categories = result.categories }
                response = result
            } catch {
                if !Task.isCancelled { errorMessage = error.localizedDescription }
            }
        }
    }

    private var videoSortControls: some View {
        HStack(spacing: 16) {
            ForEach(TVVideoSearchOrder.allCases, id: \.self) { order in
                Button {
                    applyVideoOrder(order)
                } label: {
                    Label {
                        Text(order.title)
                    } icon: {
                        if order == videoOrder { Image(systemName: "checkmark") }
                    }
                    .font(.system(size: 25, weight: .medium))
                }
                .focused($focusedOrder, equals: order)
                .accessibilityAddTraits(order == videoOrder ? [.isSelected] : [])
                .accessibilityIdentifier("results.order." + order.rawValue)
            }
        }
        .buttonStyle(BrowseBubbleStyle())
        .focusSection()
        .padding(.horizontal, 90)
        .padding(.bottom, 16)
        .task(id: focusedOrder) {
            guard let order = focusedOrder, order != videoOrder else { return }
            do {
                try await Task.sleep(for: .milliseconds(150))
                guard focusedOrder == order else { return }
                applyVideoOrder(order)
            } catch {}
        }
    }

    private func applyVideoOrder(_ order: TVVideoSearchOrder) {
        guard category == .videos, videoOrder != order else { return }
        videoOrder = order
        show(.videos, page: 1)
    }

    private func show(_ tab: TVSearchCategory, page: Int) {
        category = tab
        self.page = page
        response = nil
        errorMessage = nil
        revision += 1
    }
}
