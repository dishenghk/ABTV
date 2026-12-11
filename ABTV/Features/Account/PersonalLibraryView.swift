import SwiftUI

struct FollowingHomePage: View {
    let auth: AuthStore
    let open: (BrowseRoute) -> Void
    let openLogin: () -> Void
    let play: (VideoCardItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 24) {
                if auth.isLoggedIn {
                    Button("追番") { open(.personal(.followAnime)) }
                        .accessibilityIdentifier("following.anime")
                    Button("追剧") { open(.personal(.followDrama)) }
                    Button("历史") { open(.personal(.history)) }
                    Button("收藏") { open(.personal(.favorites)) }
                } else {
                    Button("登录查看我的在追", action: openLogin)
                        .accessibilityIdentifier("following.login")
                }
            }
            .buttonStyle(BrowseBubbleStyle())
            .focusSection()
            .padding(.horizontal, 90)
            CatalogPage(title: nil, emptyText: "暂无追更", groupBySection: true,
                        load: { _ in try await FollowingTabPage.load().cards }, openVideo: play)
        }
        .accessibilityIdentifier("following.home")
    }
}

struct PersonalLibraryView: View {
    let auth: AuthStore
    let open: (BrowseRoute) -> Void
    let play: (VideoCardItem) -> Void
    @State private var selection: LibraryShelf

    init(auth: AuthStore, shelf: LibraryShelf, open: @escaping (BrowseRoute) -> Void, play: @escaping (VideoCardItem) -> Void) {
        self.auth = auth
        self.open = open
        self.play = play
        _selection = State(initialValue: shelf)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { open(.account) } label: {
                HStack(spacing: 24) {
                    AsyncImage(url: URL(string: auth.userInfo?.face ?? "")) { phase in
                        if let image = phase.image { image.resizable() }
                        else {
                            ZStack {
                                Color(white: 0.24)
                                Image(systemName: "person.fill")
                                    .font(.system(size: 36))
                                    .foregroundStyle(.white.opacity(0.7))
                            }
                        }
                    }
                    .frame(width: 80, height: 80).clipShape(Circle())
                    VStack(alignment: .leading, spacing: 6) {
                        Text(auth.userInfo?.name ?? (auth.isLoggedIn ? "当前账号" : "点击登录"))
                            .font(.system(size: 36, weight: .bold))
                        Text("账号管理").font(.system(size: 24)).opacity(0.7)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("personal.manage")
            .padding(.top, 65)
            .padding(.leading, 90)
            HStack(spacing: 25) {
                ForEach(LibraryShelf.allCases, id: \.self) { shelf in
                    Button { selection = shelf } label: {
                        Text(shelf.rawValue).fontWeight(shelf == selection ? .bold : .regular)
                    }
                    .accessibilityAddTraits(shelf == selection ? [.isSelected] : [])
                    .accessibilityIdentifier("personal." + shelf.rawValue)
                }
                Button("播放实验室") { open(.playerLab) }
                Button("隐私设置") { open(.privacy) }
            }
            .buttonStyle(BrowseBubbleStyle())
            .padding(.horizontal, 90)
            .padding(.vertical, 35)
            if auth.isLoggedIn {
                switch selection {
                case .favorites:
                    FavoritesView(mid: auth.mid, open: open)
                case .followAnime, .followDrama:
                    FollowedSeasonsView(kind: selection == .followAnime ? .anime : .drama,
                                        mid: auth.mid, emptyText: selection.emptyText,
                                        openVideo: play)
                        .id(auth.mid)
                        .id(selection)
                case .history, .later:
                    CatalogPage(title: nil, emptyText: selection.emptyText) { _ in
                        if selection == .history { return try await BiliWebCatalog.history() }
                        return try await BiliWebCatalog.watchLater()
                    } openVideo: { play($0) }
                    .id(selection)
                }
            } else {
                Button("立即登录") { open(.account) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

enum LibraryShelf: String, CaseIterable {
    case history = "历史记录"
    case favorites = "我的收藏"
    case later = "稍后再看"
    case followAnime = "追番"
    case followDrama = "追剧"

    var emptyText: String {
        switch self {
        case .history: return "暂无观看记录"
        case .favorites: return "暂无收藏"
        case .later: return "稍后再看列表为空"
        case .followAnime: return "暂无追番"
        case .followDrama: return "暂无追剧"
        }
    }
}

private struct FollowedSeasonsView: View {
    let kind: FollowedSeasonKind
    let mid: Int64
    let emptyText: String
    let openVideo: (VideoCardItem) -> Void
    @State private var page = 1
    @State private var attempt = 0
    @State private var result: FollowedSeasonPage?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if page > 1 || result?.hasNext == true {
                HStack(spacing: 28) {
                    if page > 1 { Button("上一页") { go(to: page - 1) } }
                    Text("第\(page)页").font(.system(size: 24))
                    if result?.hasNext == true { Button("下一页") { go(to: page + 1) } }
                }
                .buttonStyle(BrowseBubbleStyle())
                .padding(.horizontal, 90).padding(.bottom, 22)
            }
            Group {
                if let error {
                    VStack(spacing: 32) {
                        Text(error).font(.system(size: 30))
                        Button("重新加载") { go(to: page) }
                    }
                    .accessibilityIdentifier("catalog.error")
                } else if let result {
                    let cards = result.list.compactMap(\.card)
                    if cards.isEmpty {
                        Text(emptyText).font(.system(size: 32)).foregroundStyle(.secondary)
                            .accessibilityIdentifier("catalog.empty")
                    } else {
                        BiliVideoGrid(items: cards, openVideo: openVideo)
                            .accessibilityIdentifier("catalog.results")
                    }
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: attempt) {
            guard result == nil, error == nil else { return }
            do {
                let response = try await FollowedSeasonPage.load(kind: kind, mid: mid, page: page)
                try Task.checkCancellation()
                result = response
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    private func go(to newPage: Int) {
        page = newPage
        result = nil
        error = nil
        attempt += 1
    }
}

private struct FavoritesView: View {
    let mid: Int64
    let open: (BrowseRoute) -> Void
    @State private var folders: [BiliFavoriteFolder]?
    @State private var error: String?
    @State private var attempt = 0

    var body: some View {
        Group {
            if let error {
                VStack(spacing: 20) {
                    Text(error)
                    Button("重新加载") { attempt += 1 }
                }
            } else if let folders {
                if folders.isEmpty {
                    Text("暂无收藏夹")
                } else {
                    ScrollView {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 28) {
                            ForEach(folders) { folder in
                                Button { open(.folder(folder)) } label: {
                                    VStack(alignment: .leading, spacing: 16) {
                                        Image(systemName: "folder")
                                        Text(folder.title).lineLimit(1)
                                        if let count = folder.mediaCount {
                                            Text("\(count)个内容").font(.system(size: 24))
                                        }
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 168, alignment: .leading)
                                }
                            }
                        }
                        .padding(.horizontal, 90).padding(.vertical, 20)
                    }
                }
            } else { ProgressView() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: attempt) {
            guard folders == nil, mid > 0 else { return }
            error = nil
            do {
                let loaded = try await BiliFavoriteFolder.all(mid: mid)
                try Task.checkCancellation()
                folders = loaded
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
        .id(mid)
    }
}
