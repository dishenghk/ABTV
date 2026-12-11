import SwiftUI

enum BrowseRoute: Hashable {
    case search, results(String), personal(LibraryShelf), account
    case topic(BiliWebCatalog.EditorialModule.Topic)
    case playerLab, privacy
    case folder(BiliFavoriteFolder), channelIndex(BiliChannel, BiliChannelIndex)
}

struct ABTVRootView: View {
    let auth: AuthStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var loginPresented: Bool
    @State private var directoryPresented = false
    @State private var lastChannelAccount: ChannelAccount?
    @State private var loginReturnFocus: BrowseFocus?
    @State private var path: [BrowseRoute] = []
    @State private var returnedVideoID: String?
    @State private var openedVideoID: String?
    @State private var editorialAnchor: EditorialChannelPage.Anchor?
    @State private var playingItem: VideoCardItem?
    @State private var channels: [BiliChannel] = [.recommended, .popular]
    @State private var managementTitle: String?
    @State private var selected = BiliChannel.recommended
    @State private var recommendationRefresh = 0
    @FocusState private var browseFocus: BrowseFocus?

    init(auth: AuthStore) {
        self.auth = auth
        _loginPresented = State(initialValue: !auth.isLoggedIn)
    }

    var body: some View {
        GeometryReader { geometry in
            let scale = min(geometry.size.width / 1920, geometry.size.height / 1080)
            ZStack(alignment: .trailing) {
                NavigationStack(path: $path) {
                    ZStack(alignment: .top) {
                        let showingRecommendations = selected.content == .recommended
                        AutoplayFeedView(auth: auth,
                                         active: showingRecommendations && path.isEmpty && playingItem == nil && !loginPresented && !directoryPresented,
                                         refreshRevision: recommendationRefresh, focus: $browseFocus, play: play,
                                         openLogin: {
                                             loginReturnFocus = browseFocus
                                             loginPresented = true
                                         })
                            .id(channelAccount)
                            .opacity(showingRecommendations ? 1 : 0)
                            .disabled(!showingRecommendations)
                            .accessibilityHidden(!showingRecommendations)
                        if selected.content == .following {
                            FollowingHomePage(auth: auth, open: open, openLogin: {
                                loginReturnFocus = browseFocus
                                loginPresented = true
                            }, play: play)
                            .id(channelAccount.cacheKey)
                            .padding(.top, 210)
                        } else if selected.pageType == 19 {
                            EditorialChannelPage(channel: selected, active: path.isEmpty && playingItem == nil, returnAnchor: $editorialAnchor,
                                                 play: play, openTopic: { open(.topic($0)) })
                                .id(selected.id)
                        } else if !showingRecommendations {
                            CatalogPage(title: nil, emptyText: "暂无内容", groupBySection: true,
                                        load: { _ in try await selected.videos() },
                                        openVideo: play)
                                .id(selected)
                                .padding(.top, 210)
                        }
                        BrowseHeader(channels: channels, selected: $selected, auth: auth, focus: $browseFocus,
                                     managementTitle: managementTitle,
                                     openSearch: { open(.search) },
                                     openAccount: {
                                         if auth.isLoggedIn { open(.personal(.history)) }
                                         else { loginPresented = true }
                                     },
                                     openFrequent: { open(.personal(.history)) },
                                     refreshRecommendations: { recommendationRefresh += 1 },
                                     openIndex: { open(.channelIndex($0, $1)) }, directoryPresented: $directoryPresented)
                    }
                    .frame(width: 1920, height: 1080)
                    .ignoresSafeArea()
                    .background(.black)
                    .toolbar(.hidden, for: .navigationBar)
                    .navigationDestination(for: BrowseRoute.self) { route in
                        destination(route)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .ignoresSafeArea()
                            .background(.black)
                            .toolbar(.hidden, for: .navigationBar)
                    }
                    .task(id: ChannelRefresh(account: channelAccount, active: scenePhase == .active, directory: directoryPresented)) {
                        await refreshChannels(for: channelAccount)
                    }
                }
                .disabled(loginPresented)
                .accessibilityHidden(loginPresented)
                if loginPresented && !auth.isLoggedIn {
                    Color.black.opacity(0.4)
                    LoginPanel(auth: auth) {
                        loginPresented = false
                        if path.isEmpty { browseFocus = loginReturnFocus ?? .account }
                        loginReturnFocus = nil
                    }
                }
            }
            .frame(width: 1920, height: 1080)
            .scaleEffect(scale)
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .preferredColorScheme(.dark)
        .ignoresSafeArea()
        .background(.black)
        .onExitCommand(perform: shouldAnchorOnExit ? handleRootExit : nil)
        .environment(\.returnedVideoID, returnedVideoID)
        .fullScreenCover(item: $playingItem, onDismiss: { returnedVideoID = openedVideoID }) { item in
            VideoPlayerEntry(item: item)
        }
        .task(id: scenePhase == .active && auth.isLoggedIn) {
            if auth.isLoggedIn && scenePhase == .active { try? await auth.fetchUserProfile() }
        }
        .onChange(of: auth.isLoggedIn) { _, signedIn in
            loginPresented = !signedIn
            path.removeAll()
            if signedIn, let loginReturnFocus { browseFocus = loginReturnFocus }
            loginReturnFocus = nil
        }
    }

    private struct ChannelAccount: Hashable {
        let id: Int64
        let signedIn: Bool
        var cacheKey: Int64? { signedIn && id == 0 ? nil : id }
    }
    private struct ChannelRefresh: Equatable { let account: ChannelAccount; let active: Bool; let directory: Bool }
    private var channelAccount: ChannelAccount { ChannelAccount(id: auth.mid, signedIn: auth.isLoggedIn) }

    private func refreshChannels(for account: ChannelAccount) async {
        if lastChannelAccount != account {
            lastChannelAccount = account
            selected = .recommended
            applyDirectory(account.cacheKey.flatMap { BiliChannel.cachedHomeDirectory(account: $0) })
        }
        guard scenePhase == .active, !directoryPresented,
              let directory = try? await BiliChannel.homeDirectory(),
              !Task.isCancelled, account == channelAccount else { return }
        if let key = account.cacheKey { BiliChannel.cacheHomeDirectory(directory, account: key) }
        applyDirectory(directory)
    }

    private func applyDirectory(_ directory: BiliChannel.HomeDirectory?) {
        channels = directory.map { BiliChannel.channels(from: $0.regions) } ?? [.recommended, .popular]
        managementTitle = directory?.settings.managementTitle
        selected = channels.first(where: { $0.id == selected.id }) ?? .recommended
        switch browseFocus {
        case .directory where managementTitle == nil:
            browseFocus = .channel(selected.id)
        case .channel(let id) where !channels.contains(where: { $0.id == id }):
            browseFocus = .channel(selected.id)
        default: break
        }
    }

    private var shouldAnchorOnExit: Bool {
        guard path.isEmpty, playingItem == nil, !loginPresented, !directoryPresented else { return false }
        return browseFocus != .channel(selected.id)
    }

    private func handleRootExit() {
        browseFocus = .channel(selected.id)
    }

    private func open(_ route: BrowseRoute) { path.append(route) }
    private func play(_ item: VideoCardItem) {
        returnedVideoID = nil
        openedVideoID = item.id
        playingItem = item
    }

    @ViewBuilder private func destination(_ route: BrowseRoute) -> some View {
        switch route {
        case .search:
            BiliSearchView(mid: auth.mid) { open(.results($0)) }
        case .results(let query):
            TVSearchResultsView(keyword: query, openVideo: play)
        case .personal(let shelf):
            PersonalLibraryView(auth: auth, shelf: shelf, open: open, play: play)
        case .topic(let topic):
            CatalogPage(title: topic.name, emptyText: "暂无内容", groupBySection: true,
                        load: { _ in try await topic.videos() }, openVideo: play)
        case .playerLab: TVTemplateSettings(lab: true)
        case .privacy: TVTemplateSettings(lab: false)
        case .account:
            AccountView(auth: auth) { loginPresented = true }
        case let .channelIndex(channel, index):
            ChannelIndexView(channel: channel, index: index, play: play)
        case .folder(let folder):
            CatalogPage(title: folder.title, emptyText: "收藏夹里还没有可观看的视频",
                        pageSize: 20, load: folder.videos, openVideo: play)
        }
    }
}
