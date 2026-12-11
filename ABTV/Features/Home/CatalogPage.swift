import SwiftUI

struct CatalogPage: View {
    let title: String?
    let emptyText: String
    var groupBySection = false
    var pageSize: Int?
    let load: (Int) async throws -> [VideoCardItem]
    let openVideo: (VideoCardItem) -> Void
    @State private var page = 1
    @State private var reload = 0
    @State private var items: [VideoCardItem]?
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                HStack {
                    Text(title).font(.system(size: 42, weight: .bold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if let pageSize {
                        if page > 1 {
                            Button("上一页") { go(to: page - 1) }
                            Text("第\(page)页").font(.system(size: 24))
                        }
                        if (items?.count ?? 0) >= pageSize {
                            Button("下一页") { go(to: page + 1) }
                        }
                    }
                }
                .buttonStyle(BrowseBubbleStyle())
                .padding(.horizontal, 90)
                .padding(.top, 60)
                .frame(height: 150)
            }
            if let errorMessage {
                VStack(spacing: 32) {
                    Text(errorMessage).font(.system(size: 30))
                    Button("重新加载") { go(to: page) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("catalog.error")
            } else if let items {
                if items.isEmpty {
                    Text(emptyText).font(.system(size: 32)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityIdentifier("catalog.empty")
                } else {
                    BiliVideoGrid(items: items, openVideo: openVideo,
                                  groupBySection: groupBySection && items.contains { $0.sectionTitle != nil })
                        .accessibilityIdentifier("catalog.results")
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: reload) {
            guard items == nil, errorMessage == nil else { return }
            do {
                let batch = try await load(page)
                try Task.checkCancellation()
                items = batch
            } catch {
                if !Task.isCancelled { errorMessage = error.localizedDescription }
            }
        }
    }

    private func go(to newPage: Int) {
        page = newPage
        items = nil
        errorMessage = nil
        reload += 1
    }
}
