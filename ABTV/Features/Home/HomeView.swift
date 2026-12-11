import SwiftUI

@MainActor
struct HomeView: View {
    let load: () async throws -> [VideoCardItem]
    let openVideo: (VideoCardItem) -> Void
    let openHistory: () -> Void
    let isLoggedIn: Bool

    @State private var items: [VideoCardItem]?
    @State private var failed = false
    @State private var request = 0

    var body: some View {
        Group {
            if let items, !items.isEmpty {
                BiliVideoGrid(items: items, openVideo: openVideo, openHistory: openHistory, isLoggedIn: isLoggedIn)
            } else if failed || items != nil {
                VStack(spacing: 28) {
                    Text(failed ? "加载失败，请检查网络连接" : "暂无推荐内容")
                        .font(.system(size: 32))
                    Button("重新加载", action: reload)
                }
            } else {
                ProgressView().accessibilityLabel("正在加载推荐内容")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
        .task(id: request) {
            guard items == nil, !failed else { return }
            do {
                let result = try await load()
                try Task.checkCancellation()
                items = result
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }

    private func reload() {
        items = nil
        failed = false
        request += 1
    }
}
