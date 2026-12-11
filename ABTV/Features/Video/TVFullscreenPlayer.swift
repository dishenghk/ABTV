import AVFoundation
import SwiftUI

struct TVFullscreenPlayer: View {
    private struct SeekTrackBounds: PreferenceKey {
        static var defaultValue: Anchor<CGRect>? { nil }
        static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
            value = nextValue() ?? value
        }
    }

    let player: AVPlayer
    var restorationShouldPlay: Bool? = nil
    let title: String
    let item: VideoCardItem
    let page: UGCVideoDetail.VideoPage
    private var cid: Int64 { page.cid }
    var publicURL: URL? = nil
    let fromFeed: Bool
    let moveVideo: (Int) -> Bool
    let toggle: () -> Void
    let login: () -> Void
    let triple: ((RemoteHoldPhase) -> Void)?
    let tripleAnimating: Bool
    let pages: [UGCVideoDetail.VideoPage]
    let select: (UGCVideoDetail.VideoPage) -> Void
    let restart: (() -> Void)?
    let dismiss: () -> Void
    var playbackInputCovered: Binding<Bool> = .constant(false)
    @AppStorage(PlayerLab.speedKey) private var labSpeed = -1
    @AppStorage(PlayerLab.interactionKey) private var interactionSetting = 0
    private struct CommandQuery: Equatable {
        let item: String
        let cid: Int64
        let enabled: Bool
    }
    private var commandQuery: CommandQuery {
        CommandQuery(item: item.id, cid: cid, enabled: interactionSetting == 0 && danmaku)
    }
    let quality: PlaybackQualityMenu
    let changeQuality: (Int) -> Void
    let speed: Float
    let changeSpeed: (Float) -> Void
    @Binding var danmaku: Bool
    @Binding var loop: Bool
    let hasLoudness: Bool
    @Binding var loudness: Bool
    @AppStorage("player.mirror") private var mirror = false
    @AppStorage("progress_display") private var showProgress = true
    private let pink = Color(red: 1, green: 97 / 255, blue: 134 / 255)
    @State private var seeking = PlayerSeekSession()
    @State private var seekArtwork = PlayerSeekArtwork()
    @State private var controls = false
    @State private var controlsInteraction = 0
    @State private var playing = false
    @State private var resumeAfterPanel = false
    @State private var command: TVCommandDanmaku?
    @State private var dismissedCommands: Set<String> = []
    @State private var shareFromCommand = false
    @State private var feedbackMessage: String?
    private struct FavoriteQuery: Equatable {
        let aid: Int64
        let mid: Int64
        let revision: Int
    }
    @State private var favoriteRevision = 0
    @State private var membership: (query: FavoriteQuery, saved: Bool)?
    @State private var removal: FavoriteQuery?

    private var favoriteQuery: FavoriteQuery? {
        guard controls, !item.isBangumi, item.aid > 0, AuthStore.shared.isLoggedIn else { return nil }
        return FavoriteQuery(aid: item.aid, mid: AuthStore.shared.mid, revision: favoriteRevision)
    }
    @Environment(\.scenePhase) private var scenePhase
    private enum Setting: String {
        case share = "分享", episodes = "选集", works = "更多作品", favorite = "收藏", feedback = "不感兴趣", help = "问题反馈", root = "设置", info = "视频信息", quality = "清晰度", speed = "倍速", mode = "播放方式", more = "更多"
        var menuID: Int {
            switch self {
            case .episodes, .works: return 1
            case .favorite: return 28
            case .feedback: return 34
            case .share: return 44
            case .help: return 903
            case .root: return 29
            case .info: return 902
            case .speed: return 7
            case .quality: return 8
            case .mode: return 25
            case .more: return 9
            }
        }
    }
    @State private var pendingFocus: Int?
    private enum Control: Hashable {
        case surface, uploader, follow, detail, play, previous, next, restart, coin, danmaku, timeline
        case drawer(String, String), drawerOrder(String), drawerOrderChoice(Int), setting(Setting), option(Int)
    }
    @State private var setting: Setting?
    @FocusState private var focused: Control?
    @State private var returnToAction: Setting?
    @State private var authorFaceURL: String?
    @State private var notificationTarget: Int64?
    @State private var authorFollowing: Bool?
    @State private var modules: [PlayerContentModule] = []
    @State private var lastShortcut: Setting = .quality
    @State private var openedShortcut: Setting?
    @State private var rowPositions: [String: String] = [:]
    @State private var drawerOrders: [String: Int] = [:]
    @State private var choosingDrawerOrder = false
    @State private var moduleReturnFocus: Control?
    @State private var initialCollection: Int64 = 0
    @State private var headerTitle: String?
    @State private var headerCount: String?
    @State private var onlineText: String?

    @State private var selectedModuleID: String?
    @State private var awaitingFirstModule = false
    private var selectedModule: PlayerContentModule? {
        modules.first { $0.id == selectedModuleID }
    }
    private var nextModule: PlayerContentModule? {
        guard let index = modules.firstIndex(where: { $0.id == selectedModuleID }),
              modules.indices.contains(index + 1) else { return nil }
        return modules[index + 1]
    }
    private struct DrawerQuery: Equatable {
        let video: String
        let aid: Int64
        let author: Int64?
        let account: Int64
    }
    private var drawerQuery: DrawerQuery? {
        guard controls, uploaderSpaceLink == nil else { return nil }
        return DrawerQuery(video: item.id, aid: item.aid, author: item.uploaderID, account: AuthStore.shared.mid)
    }
    @State private var loadedDrawer: DrawerQuery?
    @State private var drawerPlaying: VideoCardItem?
    @State private var drawerSerial: PlayerContentModule.Serial?
    private var drawerIsOpen: Bool { drawerPlaying != nil || drawerSerial != nil }
    @State private var resumeAfterChild = false
    @State private var followOperation: UUID?
    @State private var relationRevision = 0
    @State private var uploaderSpaceLink: FeedRowInfo.UploaderLink?
    @State private var menuPages: [TVPlaybackMenuPage] = []
    @State private var detailsPresented = false
    @State private var coined = false
    @Namespace private var hudScope
    @Namespace private var settingsScope
    private var acceptsPlaybackInput: Bool { !playbackInputCovered.wrappedValue }
    private var surfaceAvailable: Bool {
        acceptsPlaybackInput && !controls && setting == nil && command == nil && !drawerIsOpen &&
            uploaderSpaceLink == nil && !detailsPresented
    }
    private var canTogglePlayback: Bool {
        acceptsPlaybackInput && !tripleAnimating && !seeking.holding && scenePhase == .active && setting == nil &&
            command == nil && !drawerIsOpen && uploaderSpaceLink == nil && !detailsPresented
    }
    private var canSeekUsingRemote: Bool {
        guard acceptsPlaybackInput, restorationShouldPlay == nil, scenePhase == .active, !tripleAnimating, !detailsPresented,
              command == nil, setting == nil, !drawerIsOpen, uploaderSpaceLink == nil, removal == nil else { return false }
        return focused == .surface && surfaceAvailable || focused == .timeline && controls && selectedModuleID == nil
    }
    private var playbackRequested: Bool { restorationShouldPlay ?? (player.timeControlStatus != .paused) }
    private var showingPlaying: Bool { restorationShouldPlay ?? playing }
    private var defaultTransportFocus: Control {
        let duration = player.currentItem?.duration.seconds ?? 0
        return !item.isBangumi && duration.isFinite && duration > 0 ? .timeline : .play
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if setting != .help && !drawerIsOpen {
                Surface(player: player, title: title, itemID: item.id, backdropURL: cid == item.cid ? item.portraitBackdropURL : nil, mirror: mirror, enabled: surfaceAvailable, triple: surfaceAvailable ? triple : nil,
                        showControls: activateSurface, toggle: pressPlayPause)
                    .focused($focused, equals: .surface)
                    .accessibilityHidden(!surfaceAvailable)
                    .ignoresSafeArea()
                    .onPlaybackDirectionButtons(enabled: surfaceAvailable && scenePhase == .active,
                                                perform: switchFromSurface)
                    .overlay {
                        if danmaku {
                            VideoDanmakuView(player: player, cid: cid)
                                .id(cid)
                                .opacity(setting == .episodes ? 0 : 1)
                        }
                    }
                    .overlay {
                        if !showingPlaying && !controls && setting == nil {
                            Image(systemName: "pause.fill")
                                .font(.system(size: 54))
                                .foregroundStyle(.white)
                                .frame(width: 120, height: 120)
                                .background(.black.opacity(0.55), in: Circle())
                                .allowsHitTesting(false)
                        }
                    }
            }
            if surfaceAvailable && (showProgress || seeking.target != nil) {
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    let position = seeking.target.map(Double.init) ?? player.currentTime().seconds
                    let duration = player.currentItem?.duration.seconds ?? 0
                    if position.isFinite, duration.isFinite, duration > 0, position > 0 || seeking.target != nil {
                        GeometryReader { geometry in
                            Color.white.opacity(0.18)
                                .overlay(alignment: .leading) {
                                    Color.teal.frame(width: geometry.size.width * min(1, max(0, position / duration)))
                                }
                                .overlay(alignment: .topLeading) {
                                    seekPreview(width: geometry.size.width, duration: duration)
                                }
                        }
                        .frame(height: 4)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(seeking.target == nil)
            }
            if acceptsPlaybackInput, let command, setting == nil && !controls {
                PlayerCommandCard(command: command, item: item, cid: cid, followed: { mid in
                    if mid == item.uploaderID { relationRevision += 1; authorFollowing = true }
                }, dismiss: dismissCommand, moveVideo: { offset in
                    dismissCommand()
                    switchFromSurface(offset)
                }, share: {
                    dismissCommand()
                    shareFromCommand = true
                    open(.share)
                }, notify: { feedbackMessage = $0 })
                .id(command.id)
            }
            if controls && setting == nil && !drawerIsOpen {
                if let module = selectedModule {
                    contentDrawer(module).id(module.id)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        topHeaderBar
                        Spacer(minLength: 0)
                        transportControls
                    }
                }
            }
            if let drawerSerial {
                PlayerSerialPlayback(serial: drawerSerial) {
                    self.drawerSerial = nil
                    returnFromChild(to: moduleReturnFocus ?? .timeline)
                }
                .id(drawerSerial.id)
            } else if let drawerPlaying {
                VideoPlayerEntry(item: drawerPlaying) {
                    self.drawerPlaying = nil
                    returnFromChild(to: moduleReturnFocus ?? .timeline)
                }
                .id(drawerPlaying.id)
            }
            if setting == .episodes {
                PlayerEpisodePanel(pages: pages, cid: cid, currentEpisodeID: page.epId, compact: item.isBangumi) { chosenPage in
                    controls = false
                    setting = nil
                    if chosenPage.playbackID != page.playbackID { select(chosenPage) }
                }
            } else if setting == .works, let mid = item.uploaderID {
                UploaderWorksView(mid: mid, author: item.authorName, currentAid: item.aid) { close(.works) }
            } else if setting == .favorite {
                PlayerFavoritesPanel(aid: item.aid, auth: .shared) {
                    favoriteRevision += 1
                    if let query = favoriteQuery { membership = (query, true) }
                    close(.favorite)
                }
                .id("\(AuthStore.shared.mid)-\(item.aid)")
            } else if setting == .share {
                PlayerSharePanel(item: item, publicURL: publicURL) { feedbackMessage = $0 }
                    .id(item.id)
            } else if setting == .help {
                PlaybackHelpView { close(.help) }
            } else if setting == .feedback {
                PlayerFeedbackPanel(item: item, cid: cid, login: login) { message in
                    close(.feedback)
                    feedbackMessage = message
                }
            } else if setting == .info { videoInfoPanel }
            else if let setting { settingsPanel(setting).id(setting) }
        }
        .overlay(alignment: .bottom) {
            if let feedbackMessage {
                Text(feedbackMessage).padding().background(.black.opacity(0.8), in: Capsule())
                    .padding(.bottom, 60).allowsHitTesting(false)
            }
        }
        .task(id: commandQuery) {
            command = nil
            dismissedCommands.removeAll()
            guard commandQuery.enabled else { return }
            let commands = (try? await TVCommandDanmaku.load(item: item, cid: cid)) ?? []
            let ids = Set(commands.map(\.id))
            while !Task.isCancelled && !ids.isSubset(of: dismissedCommands) {
                if acceptsPlaybackInput, scenePhase == .active, danmaku, !controls, setting == nil, command == nil,
                   !drawerIsOpen, uploaderSpaceLink == nil, player.rate > 0 {
                    let position = player.currentTime().seconds * 1000
                    command = commands.first { !dismissedCommands.contains($0.id) && $0.canAppear(at: position) }
                }
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            }
        }
        .task {
            menuPages = (try? await BiliWebCatalog.get("/x/tv/playurl/menu", ["build": BiliChannel.layoutBuild])) ?? []
        }
        .fullScreenCover(isPresented: $detailsPresented, onDismiss: {
            returnFromChild(to: .detail)
        }) {
            VideoDetailView(item: item)
        }
        .task(id: drawerQuery) {
            guard let query = drawerQuery, loadedDrawer != query else { return }
            if await loadDrawerContent(), !Task.isCancelled { loadedDrawer = query }
        }
        .task(id: "\(item.aid)-\(cid)") {
            onlineText = nil
            guard item.aid > 0, cid > 0, !item.isBangumi else { return }
            let value = try? await BiliWebCatalog.playerOnlineText(aid: item.aid, cid: cid)
            if !Task.isCancelled { onlineText = value }
        }
        .task(id: page.playbackID) {
            seeking.configuration = nil
            let aid = page.aid ?? item.aid
            let episode = page.epId ?? item.epId
            guard cid > 0, aid > 0 || (episode ?? 0) > 0 else { return }
            let configuration = try? await TVSeekConfiguration.load(aid: aid, cid: cid, episode: episode, season: item.seasonId)
            if !Task.isCancelled { seeking.configuration = configuration }
        }
        .onChange(of: modules.map(\.id)) { _, ids in
            if let selectedModuleID, !ids.contains(selectedModuleID) { leaveModules() }
            if awaitingFirstModule, let first = modules.first, focused == .setting(lastShortcut) {
                awaitingFirstModule = false
                selectModule(first)
            }
        }
        .onChange(of: focused) { _, target in
            if target != .setting(lastShortcut) { awaitingFirstModule = false }
        }
        .task(id: favoriteQuery) {
            guard let query = favoriteQuery else { membership = nil; return }
            do {
                let folders = try await BiliFavoriteFolder.all(mid: query.mid, videoID: query.aid)
                try Task.checkCancellation()
                guard favoriteQuery == query else { return }
                membership = BiliFavoriteFolder.containsVideo(in: folders).map { (query, $0) }
            } catch {
                guard !Task.isCancelled, favoriteQuery == query else { return }
                if membership?.query != query { membership = nil }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: BiliArchiveLike.InteractionChange.notification)) { event in
            guard let change = event.object as? BiliArchiveLike.InteractionChange,
                  case .triple(let result) = change.action, change.aid == item.aid,
                  AuthStore.shared.isLoggedIn, change.mid == AuthStore.shared.mid else { return }
            if result?.coin == true { coined = true }
            favoriteRevision += 1
        }
        .onChange(of: "\(item.id)-\(item.aid)") { _, _ in
            coined = false
            selectedModuleID = nil
            awaitingFirstModule = false
            modules = []
            rowPositions = [:]
            drawerOrders = [:]
            choosingDrawerOrder = false
            moduleReturnFocus = nil
            headerCount = nil
            headerTitle = nil
            loadedDrawer = nil
            followOperation = nil
            notificationTarget = nil
            authorFaceURL = nil
            authorFollowing = nil
        }
        .onChange(of: AuthStore.shared.mid) { _, _ in
            authorFollowing = nil
            notificationTarget = nil
            followOperation = nil
        }
        .task(id: removal) {
            if let query = removal { await removeFavorite(query) }
        }
        .task(id: feedbackMessage) {
            guard feedbackMessage != nil else { return }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            feedbackMessage = nil
        }
        .onReceive(player.publisher(for: \.timeControlStatus).receive(on: RunLoop.main)) { status in
            playing = status != .paused
        }
        .background {
            if canSeekUsingRemote {
                ForEach([-1, 1], id: \.self) { direction in
                    RemoteButtonHold(pressType: direction < 0 ? .leftArrow : .rightArrow,
                                     tap: { if canSeekUsingRemote { seek(direction) } },
                                     swipeDirection: direction < 0 ? .left : .right) { phase in
                        switch phase {
                        case .began: seeking.hold(direction, player: player)
                        case .ended: seeking.finishHold(direction, player: player)
                        case .cancelled: seeking.cancelHold(direction)
                        }
                    }
                }
            }
        }
        .onDisappear { seeking.reset() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { seeking.reset() } }
        .onChange(of: danmaku) { _, enabled in if !enabled && command != nil { dismissCommand() } }
        .onChange(of: player.currentItem) { _, _ in seeking.reset() }
        .onChange(of: setting) { _, panel in
            if seeking.holding { seeking.reset() }
            else if panel != nil { _ = seeking.closePreview() }
        }
        .onPlayPauseCommand(perform: controls && canTogglePlayback ? pressPlayPause : nil)
        .task(id: surfaceAvailable) {
            if surfaceAvailable { focused = .surface }
        }
        .onExitCommand(perform: !acceptsPlaybackInput || drawerIsOpen || setting == .works || setting == .help ? nil : exitPlayer)
        .disabled(uploaderSpaceLink != nil)
        .accessibilityHidden(uploaderSpaceLink != nil)
        .overlay {
            if let link = uploaderSpaceLink {
                UploaderSpaceView(source: .uploader(link), initialCollection: initialCollection) {
                    uploaderSpaceLink = nil
                    let target = initialCollection > 0 ? moduleReturnFocus : .uploader
                    initialCollection = 0
                    returnFromChild(to: target ?? .timeline)
                }
            }
        }
    }

    @ViewBuilder private var topHeaderBar: some View {
        if item.isBangumi {
            legacyHeader
        } else {
            VStack(alignment: .leading, spacing: 16) {
                Text(headerTitle ?? title).font(.system(size: 40, weight: .regular)).lineSpacing(10)
                    .lineLimit(2).frame(width: 870, alignment: .leading)
                    .accessibilityIdentifier("player.header.title")
                HStack(spacing: 36) {
                    if let count = headerCount ?? (item.watchHistory == nil ? item.viewCountText.nilIfBlankForWorkCard : nil) {
                        Text(count.hasSuffix("播放") ? count : count + "播放")
                            .accessibilityIdentifier("player.header.views")
                    }
                    if let onlineText { Text(onlineText) }
                }
                .font(.system(size: 28)).foregroundStyle(.white.opacity(0.8))
            }
            .padding(.leading, 90).padding(.top, 54)
            .frame(maxWidth: .infinity, maxHeight: 300, alignment: .topLeading)
            .background(LinearGradient(colors: [.black.opacity(0.75), .clear], startPoint: .top, endPoint: .bottom))
        }
    }

    private var legacyHeader: some View {
        HStack(alignment: .top, spacing: 40) {
            VStack(alignment: .leading, spacing: 16) {
                Text(title).font(.system(size: 40, weight: .bold)).lineLimit(2)
                HStack(spacing: 16) {
                    if !item.authorName.isEmpty {
                        if let mid = item.uploaderID, mid > 0 {
                            let isUploaderFocused = focused == .uploader
                            let face = authorFaceURL ?? item.authorFace
                            Button {
                                pauseForChild()
                                uploaderSpaceLink = .init(id: mid, text: item.authorName, iconURL: face, startAid: item.aid)
                            } label: {
                                HStack(spacing: 12) {
                                    Circle().fill(.white.opacity(0.16)).frame(width: 44, height: 44)
                                        .overlay {
                                            if !face.isEmpty, let url = URL(string: face) {
                                                AsyncImage(url: url) { image in image.resizable().scaledToFill() } placeholder: { Color.clear }
                                            }
                                        }
                                        .clipShape(Circle())
                                    Text(item.authorName).font(.system(size: 26, weight: .medium)).lineLimit(1)
                                    Image(systemName: "chevron.right").font(.system(size: 18, weight: .semibold)).opacity(0.65)
                                }
                                .padding(.leading, 8).padding(.trailing, 18).padding(.vertical, 6)
                                .foregroundStyle(isUploaderFocused ? Color(white: 33 / 255) : .white)
                                .background(isUploaderFocused ? Color(white: 238 / 255) : .white.opacity(0.14), in: Capsule())
                            }
                            .buttonStyle(BareTVButtonStyle())
                            .focused($focused, equals: .uploader)
                            .accessibilityIdentifier("player.uploader")
                            .onMoveCommand { direction in
                                if direction == .down { focused = .play }
                                else if direction == .right { focused = .follow }
                            }

                            let isFollowing = authorFollowing ?? false
                            let isFollowFocused = focused == .follow
                            Button { toggleFollow(mid: mid) } label: {
                                Text(isFollowing ? "已关注" : "+ 关注")
                                    .font(.system(size: 24, weight: .semibold))
                                    .padding(.horizontal, 20).padding(.vertical, 10)
                                    .foregroundStyle(isFollowFocused ? Color(white: 33 / 255) : (isFollowing ? .white.opacity(0.8) : .white))
                                    .background(isFollowFocused ? Color(white: 238 / 255) : (isFollowing ? .white.opacity(0.14) : pink.opacity(0.85)), in: Capsule())
                            }
                            .buttonStyle(BareTVButtonStyle())
                            .focused($focused, equals: .follow)
                            .accessibilityIdentifier("player.follow")
                            .onMoveCommand { direction in
                                if direction == .down { focused = .play }
                                else if direction == .left { focused = .uploader }
                            }
                        } else {
                            Text(item.authorName).font(.system(size: 28)).foregroundStyle(.white.opacity(0.75))
                        }
                    }
                    if let qLabel = quality.choices.first(where: { $0.id == quality.current })?.title {
                        Text(qLabel).font(.system(size: 22, weight: .medium))
                            .padding(.horizontal, 14).padding(.vertical, 6)
                            .background(.white.opacity(0.14), in: Capsule())
                    }
                    if speed != 1.0 {
                        Text(TVPlaybackSpeed.title(speed)).font(.system(size: 22, weight: .medium))
                            .padding(.horizontal, 14).padding(.vertical, 6)
                            .background(pink.opacity(0.8), in: Capsule())
                    }
                }
            }
            Spacer(minLength: 24)
            VStack(alignment: .trailing, spacing: 12) {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(context.date, format: .dateTime.hour().minute())
                        .font(.system(size: 32, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.85))
                }
                if !item.isBangumi && item.aid > 0 {
                    Text("长按确认键一键三连")
                        .font(.system(size: 22))
                        .foregroundStyle(.white.opacity(0.7))
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .background(.white.opacity(0.12), in: Capsule())
                }
            }
        }
        .padding(.horizontal, 90).padding(.top, 90)
        .frame(maxWidth: .infinity, minHeight: 320, alignment: .topLeading)
        .background(LinearGradient(colors: [.black.opacity(0.82), .clear], startPoint: .top, endPoint: .bottom))
    }

    private var legacyTransportActions: some View {
        HStack(spacing: 18) {
            playbackButton(.play, title: showingPlaying ? "暂停" : "播放", icon: .symbol(showingPlaying ? "pause.fill" : "play.fill"),
                           action: pressPlayPause)
            if fromFeed {
                playbackButton(.previous, title: "上一条", icon: .symbol("backward.end.fill")) { _ = moveVideo(-1) }
                playbackButton(.next, title: "下一条", icon: .symbol("forward.end.fill")) { _ = moveVideo(1) }
            }
            if let restart {
                playbackButton(.restart, title: "从头播放", icon: .symbol("arrow.counterclockwise"), action: restart)
            }
            if fromFeed { settingButton(.feedback) }
            if publicURL != nil { settingButton(.share) }
            danmakuButton
            settingButton(.root)
            if pages.count > 1 { settingButton(.episodes) }
        }
    }

    private var transportControls: some View {
        VStack(alignment: .leading, spacing: 20) {
            if !item.isBangumi {
                HStack(spacing: 30) {
                    ForEach(TVPlaybackMenuPage.topActions(pages: menuPages, fromFeed: fromFeed), id: \.self) { type in
                        switch type {
                        case 48:
                            if let mid = notificationTarget, mid != AuthStore.shared.mid {
                                Button { toggleFollow(mid: mid) } label: {
                                    TransportActionLabel(title: authorFollowing == true ? "已追更" : "追更",
                                                         icon: .symbol(authorFollowing == true ? "bell.fill" : "bell", active: authorFollowing == true),
                                                         focused: focused == .follow)
                                }
                                .buttonStyle(BareTVButtonStyle()).focused($focused, equals: .follow)
                                .accessibilityIdentifier("player.control.notify")
                            }
                        case 50:
                            if let link = item.feedRow?.chaseLink {
                                FeedChaseControl(link: link, auth: .shared, openLogin: login)
                            }
                        case 26 where item.aid > 0:
                            FeedLikeControl(aid: item.aid, auth: .shared, openLogin: login, inPlayer: true, triple: triple, onActivate: { controlsInteraction += 1 })
                                .id("\(AuthStore.shared.mid)-\(item.aid)")
                        case 34 where fromFeed: settingButton(.feedback)
                        case 27 where item.aid > 0: coinButton
                        case 28 where item.aid > 0: settingButton(.favorite)
                        case 44 where publicURL != nil: settingButton(.share)
                        case 35: danmakuButton
                        case 56:
                            Button {
                                pauseForChild()
                                detailsPresented = true
                            } label: {
                                TransportActionLabel(title: "视频详情", icon: .symbol("info.circle"), focused: focused == .detail)
                            }
                            .buttonStyle(BareTVButtonStyle()).focused($focused, equals: .detail)
                            .accessibilityIdentifier("player.control.detail")
                        default: EmptyView()
                        }
                    }
                }
            } else {
                legacyTransportActions
            }
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                let position = seeking.target.map(Double.init) ?? player.currentTime().seconds
                let duration = player.currentItem?.duration.seconds ?? 0
                HStack(spacing: 14) {
                    if !item.isBangumi {
                        Button(action: pressPlayPause) {
                            Image(systemName: showingPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 28, weight: .bold))
                                .frame(width: 36, height: 32)
                                .foregroundStyle(focused == .play ? .white : .white.opacity(0.72))
                        }
                        .buttonStyle(BareTVButtonStyle()).focused($focused, equals: .play)
                        .background {
                            if focused == .play, let triple, scenePhase == .active {
                                RemoteButtonHold(action: triple)
                            }
                        }
                        .accessibilityLabel(showingPlaying ? "暂停" : "播放")
                        .accessibilityIdentifier("player.control.play")
                    }
                    if position.isFinite, position >= 0, duration.isFinite, duration > 0,
                       duration < Double(Int.max) {
                        let current = min(position, duration)
                        Button(action: activateTimeline) {
                            HStack(spacing: 18) {
                                GeometryReader { geometry in
                                    let fraction = current / duration
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(.white.opacity(0.2))
                                        bufferedProgress(width: geometry.size.width, duration: duration)
                                        Capsule().fill(.teal).frame(width: geometry.size.width * fraction)
                                        if focused == .timeline {
                                            RoundedRectangle(cornerRadius: 4)
                                                .fill(.white)
                                                .frame(width: 10, height: 20)
                                                .offset(x: max(0, (geometry.size.width - 10) * fraction))
                                        }
                                    }
                                }.frame(height: focused == .timeline ? 10 : 6)
                                    .anchorPreference(key: SeekTrackBounds.self, value: .bounds) { $0 }
                                HStack(spacing: 7) {
                                    Text(timestamp(current)).fontWeight(.semibold)
                                    Text("·").foregroundStyle(.secondary)
                                    Text(timestamp(duration)).foregroundStyle(.secondary)
                                }
                                .fixedSize()
                            }
                            .font(.system(size: 24).monospacedDigit())
                            .frame(height: 60)
                        }
                        .buttonStyle(BareTVButtonStyle())
                        .focused($focused, equals: .timeline)
                        .accessibilityLabel("播放进度")
                        .accessibilityValue(timestamp(current))
                        .accessibilityAdjustableAction { adjustment in
                            switch adjustment {
                            case .increment: seek(1)
                            case .decrement: seek(-1)
                            @unknown default: break
                            }
                        }
                        .accessibilityIdentifier("player.timeline")
                        .onMoveCommand(perform: moveFromTimeline)
                        .onPlaybackDirectionButtons(enabled: canSeekUsingRemote && focused == .timeline) { direction in
                            moveFromTimeline(direction > 0 ? .down : .up)
                        }
                        .background {
                            if focused == .timeline, let triple, scenePhase == .active {
                                RemoteButtonHold(action: triple)
                            }
                        }
                    }
                }
                .overlayPreferenceValue(SeekTrackBounds.self) { anchor in
                    GeometryReader { geometry in
                        if let anchor {
                            let track = geometry[anchor]
                            seekPreview(width: track.width, duration: duration)
                                .offset(x: track.minX, y: track.minY)
                        }
                    }
                    .allowsHitTesting(false)
                }
            }
            if !item.isBangumi { shortcutRow }
            if let first = modules.first {
                moduleCards(first)
                    .padding(.horizontal, -9).padding(.top, 10)
                    .frame(height: 44, alignment: .top)
                    .clipped().disabled(true).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 90).padding(.bottom, modules.isEmpty ? 44 : 0).padding(.top, 36)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.9)], startPoint: .top, endPoint: .bottom))
        .onMoveCommand(perform: tripleAnimating ? { _ in } : nil)
        .focusScope(hudScope)
        .onChange(of: focused) { _, _ in controlsInteraction += 1 }
        .onChange(of: playing) { _, _ in controlsInteraction += 1 }
        .onChange(of: tripleAnimating) { _, _ in controlsInteraction += 1 }
        .onChange(of: seeking.holding) { _, _ in controlsInteraction += 1 }
        .onChange(of: scenePhase) { _, _ in controlsInteraction += 1 }
        .task(id: controlsInteraction) {
            guard selectedModuleID == nil, uploaderSpaceLink == nil, !drawerIsOpen, removal == nil, playing, scenePhase == .active, !tripleAnimating, !seeking.holding else { return }
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            if playbackRequested { controls = false }
        }
        .task {
            let target = returnToAction.map(Control.setting) ?? moduleReturnFocus ?? defaultTransportFocus
            focused = target
            do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
            if returnToAction != nil || focused == nil || focused == .surface { focused = target }
            returnToAction = nil
            if focused == target { moduleReturnFocus = nil }
        }
    }

    private var shortcuts: [Setting] {
        var items: [Setting] = []
        if pages.count > 1 { items.append(.episodes) }
        if !quality.choices.isEmpty { items.append(.quality) }
        if labSpeed != 0 { items.append(.speed) }
        items.append(.root)
        return items
    }

    private var shortcutRow: some View {
        HStack(spacing: 30) {
            ForEach(shortcuts, id: \.self) { shortcut in
                let label = switch shortcut {
                case .quality: quality.choices.first { $0.id == quality.current }?.title ?? "清晰度"
                case .speed: "倍速 " + TVPlaybackSpeed.title(speed)
                default: shortcut.rawValue
                }
                Button {
                    openedShortcut = shortcut
                    open(shortcut)
                } label: {
                    HStack(spacing: 10) {
                        if shortcut == .root { Image(systemName: "gearshape.fill") }
                        Text(label)
                    }
                    .font(.system(size: 28)).padding(.horizontal, 36).frame(height: 72)
                    .foregroundStyle(focused == .setting(shortcut) ? Color(white: 0.13) : .white)
                    .background(focused == .setting(shortcut) ? .white : Color(white: 0.13), in: Capsule())
                }
                .buttonStyle(BareTVButtonStyle()).focused($focused, equals: .setting(shortcut))
                .background {
                    if focused == .setting(shortcut), let triple, scenePhase == .active {
                        RemoteButtonHold(action: triple)
                    }
                }
                .accessibilityIdentifier("player.setting." + String(describing: shortcut))
                .onMoveCommand { direction in
                    guard let index = shortcuts.firstIndex(of: shortcut) else { return }
                    switch direction {
                    case .up: focused = index == 0 ? .play : defaultTransportFocus
                    case .down:
                        lastShortcut = shortcut
                        if let first = modules.first { selectModule(first) }
                        else { awaitingFirstModule = true }
                    case .left, .right:
                        let next = index + (direction == .right ? 1 : -1)
                        if shortcuts.indices.contains(next) { focused = .setting(shortcuts[next]) }
                    default: break
                    }
                }
            }
        }
        .padding(.bottom, modules.isEmpty ? 0 : 26)
    }

    private func selectModule(_ module: PlayerContentModule) {
        guard !module.entries.isEmpty else { return }
        selectedModuleID = module.id
    }

    private func leaveModules() {
        moduleReturnFocus = nil
        returnToAction = lastShortcut
        choosingDrawerOrder = false
        selectedModuleID = nil
    }

    private func moveBetweenRows(from id: String, direction: MoveCommandDirection) {
        guard let current = modules.firstIndex(where: { $0.id == id }) else { return }
        let next = current + (direction == .down ? 1 : -1)
        if modules.indices.contains(next) { selectModule(modules[next]) }
        else if next < 0 { leaveModules() }
    }

    private func contentDrawer(_ module: PlayerContentModule) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 20) {
                if !module.orders.isEmpty { drawerOrderButton(module) }
                Text(module.title)
                    .font(.system(size: 34, weight: .semibold))
                    .accessibilityIdentifier("player.module." + module.title)
            }
            .frame(height: 52, alignment: .leading)
            moduleCards(module).padding(.horizontal, -8)
            Spacer(minLength: 0)
            Group {
                if let nextModule {
                    Text(nextModule.title)
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.65))
                        .fixedSize()
                        .accessibilityIdentifier("player.nextModule." + nextModule.title)
                } else {
                    Color.clear
                }
            }
            .frame(height: 24, alignment: .topLeading)
            .clipped()
            .allowsHitTesting(false)
        }
        .padding(.horizontal, 90).padding(.top, 28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 508, alignment: .topLeading)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.92)], startPoint: .top, endPoint: .bottom))
        .disabled(choosingDrawerOrder)
        .overlay(alignment: .topLeading) {
            if choosingDrawerOrder { drawerOrderChoices(module).padding(.leading, 90).padding(.top, 28) }
        }
    }

    private func drawerOrderButton(_ module: PlayerContentModule) -> some View {
        let control = Control.drawerOrder(module.id)
        let label = module.order(drawerOrders[module.id])?.title ?? "排序"
        return Button { choosingDrawerOrder = true } label: {
            HStack(spacing: 10) {
                Text(label)
                Image(systemName: "chevron.down")
                    .font(.system(size: 17, weight: .medium))
                    .accessibilityHidden(true)
            }
            .font(.system(size: 24, weight: .semibold))
            .padding(.horizontal, 18).frame(height: 46)
            .foregroundStyle(focused == control ? .black : .white)
            .background(focused == control ? Color.white : .black.opacity(0.65), in: .capsule)
        }
        .buttonStyle(BareTVButtonStyle()).focused($focused, equals: control)
        .accessibilityIdentifier("player.drawerOrder")
        .onMoveCommand { direction in
            if direction == .up {
                moveBetweenRows(from: module.id, direction: .up)
            } else if direction == .down,
                      let id = module.focusID(playing: item, remembered: rowPositions[module.id], order: drawerOrders[module.id]) {
                focused = .drawer(module.id, id)
            }
        }
    }

    private func drawerOrderChoices(_ module: PlayerContentModule) -> some View {
        let selected = module.order(drawerOrders[module.id])?.id
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(module.orders) { order in
                let control = Control.drawerOrderChoice(order.id)
                Button {
                    choosingDrawerOrder = false
                    guard order.id != selected, let first = order.entryIDs.first else {
                        focused = .drawerOrder(module.id)
                        return
                    }
                    drawerOrders[module.id] = order.id
                    rowPositions[module.id] = first
                    focused = .drawer(module.id, first)
                } label: {
                    HStack {
                        Text(order.title)
                        Spacer()
                        if order.id == selected { Image(systemName: "checkmark").accessibilityHidden(true) }
                    }
                    .font(.system(size: 24))
                    .padding(.horizontal, 18).frame(height: 48)
                    .foregroundStyle(focused == control ? .black : .white)
                    .background(focused == control ? Color.white : .clear, in: .rect(cornerRadius: 8))
                }
                .buttonStyle(BareTVButtonStyle()).focused($focused, equals: control)
                .accessibilityIdentifier("player.drawerOrderChoice.\(order.id)")
            }
        }
        .padding(8).frame(width: 205)
        .background(Color(white: 0.11), in: .rect(cornerRadius: 12))
        .task {
            await Task.yield()
            if let id = selected ?? module.orders.first?.id { focused = .drawerOrderChoice(id) }
        }
    }

    private struct DrawerRowSelection: Equatable {
        let module: String?
        let order: Int?
    }

    private func moduleCards(_ module: PlayerContentModule) -> some View {
        let choice = drawerOrders[module.id]
        let entries = module.entries(orderedBy: choice)
        return ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 19) {
                    ForEach(entries) { entry in
                        let control = Control.drawer(module.id, entry.id)
                        Button {
                            rowPositions[module.id] = entry.id
                            moduleReturnFocus = control
                            switch entry {
                            case .video(let video):
                                pauseForChild()
                                drawerPlaying = video
                            case .serial(let serial):
                                pauseForChild()
                                drawerSerial = serial
                            case .collection(let album):
                                if let mid = item.uploaderID {
                                    pauseForChild()
                                    initialCollection = album.id
                                    uploaderSpaceLink = .init(id: mid, text: item.authorName, iconURL: item.authorFace)
                                }
                            }
                        } label: {
                            drawerCard(entry, focused: focused == control)
                        }
                        .id(entry.id)
                        .buttonStyle(BareTVButtonStyle()).focused($focused, equals: control)
                        .accessibilityIdentifier("player.drawer." + module.id + "." + entry.id)
                        .accessibilityLabel(entry.title)
                        .accessibilityValue([entry.collectionBadge, entry.subtitle].compactMap { $0 }.joined(separator: "，"))
                        .onMoveCommand { direction in
                            if direction == .up && !module.orders.isEmpty {
                                focused = .drawerOrder(module.id)
                            } else if direction == .up || direction == .down {
                                moveBetweenRows(from: module.id, direction: direction)
                            }
                            else if let index = entries.firstIndex(where: { $0.id == entry.id }) {
                                let next = index + (direction == .right ? 1 : -1)
                                if entries.indices.contains(next) {
                                    let id = entries[next].id
                                    proxy.scrollTo(id, anchor: .center)
                                    focused = .drawer(module.id, id)
                                }
                            }
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
            .task(id: DrawerRowSelection(module: selectedModuleID, order: choice)) {
                guard selectedModuleID == module.id,
                      let id = module.focusID(playing: item, remembered: rowPositions[module.id], order: choice) else { return }
                let target = Control.drawer(module.id, id)
                proxy.scrollTo(id, anchor: .center)
                for _ in 0..<5 {
                    if focused == target { return }
                    focused = target
                    do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
                }
            }
            .onChange(of: focused) { _, target in
                if case let .drawer(section, id) = target, section == module.id { rowPositions[section] = id }
            }
        }
        .frame(height: 328, alignment: .top)
    }

    private func drawerCard(_ entry: PlayerContentModule.Entry, focused: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                switch entry {
                case .video(let card): drawerCover(card.coverURL)
                case .serial(let serial): drawerCover(serial.cover)
                case .collection(let album): PlayerCollectionArtwork(album: album, mid: item.uploaderID)
                }
            }
            .frame(width: 320, height: 180)
            .clipShape(.rect(cornerRadius: 10))
            .overlay(alignment: .bottomTrailing) {
                if let badge = entry.collectionBadge {
                    Label(badge, systemImage: "rectangle.stack")
                        .font(.system(size: 18, weight: .medium))
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(.black.opacity(0.8), in: .capsule)
                        .padding(8)
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(entry.title)
                    .font(.system(size: 28, weight: focused ? .semibold : .regular))
                    .lineLimit(2)
                    .foregroundStyle(entry.represents(item) ? pink : .white)
                if let subtitle = entry.subtitle {
                    Text(subtitle)
                        .font(.system(size: 22))
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                }
            }
            .padding(.top, 16).padding(.bottom, 8)
        }
        .frame(width: 320, alignment: .leading)
        .padding(8)
        .overlay {
            if focused { RoundedRectangle(cornerRadius: 12).strokeBorder(.white, lineWidth: 4) }
        }
    }

    private func drawerCover(_ url: String) -> some View {
        AsyncImage(url: URL(string: url)) { phase in
            if let image = phase.image { image.resizable().scaledToFill() }
            else { Color(white: 0.18) }
        }
        .accessibilityHidden(true)
    }

    private func timestamp(_ time: Double) -> String { time >= 1 ? formatDuration(Int(time)) : "00:00" }

    private var coinButton: some View {
        Button {
            guard AuthStore.shared.isLoggedIn else { login(); return }
            guard !coined else { feedbackMessage = "已经投过币了"; return }
            Task { @MainActor in
                do {
                    try await BiliArchiveLike.addCoin(aid: item.aid, auth: .shared)
                    coined = true
                    feedbackMessage = "投币成功"
                } catch {
                    feedbackMessage = error.localizedDescription
                }
            }
        } label: {
            TransportActionLabel(title: coined ? "已投币" : "投币", icon: .symbol(coined ? "centsign.circle.fill" : "centsign.circle", active: coined), focused: focused == .coin)
        }
        .buttonStyle(BareTVButtonStyle())
        .focused($focused, equals: .coin)
        .background {
            if focused == .coin, let triple, scenePhase == .active { RemoteButtonHold(action: triple) }
        }
        .accessibilityIdentifier("player.control.coin")
    }

    private var danmakuButton: some View {
        Button {
            danmaku.toggle()
            controlsInteraction += 1
        } label: {
            TransportActionLabel(title: danmaku ? "弹幕开" : "弹幕关", icon: .symbol(danmaku ? "text.bubble.fill" : "text.bubble", active: danmaku), focused: focused == .danmaku)
        }
        .buttonStyle(BareTVButtonStyle())
        .focused($focused, equals: .danmaku)
        .background {
            if focused == .danmaku, let triple, scenePhase == .active { RemoteButtonHold(action: triple) }
        }
        .accessibilityIdentifier("player.control.danmaku")
    }

    private func pauseForChild() {
        resumeAfterChild = player.timeControlStatus != .paused
        player.pause()
        controlsInteraction += 1
    }

    private func returnFromChild(to target: Control) {
        if resumeAfterChild && scenePhase == .active { player.play() }
        resumeAfterChild = false
        focused = target
        controlsInteraction += 1
    }

    private func toggleFollow(mid: Int64) {
        guard AuthStore.shared.isLoggedIn else { login(); return }
        guard followOperation == nil else { return }
        let account = AuthStore.shared.mid
        let operation = UUID()
        followOperation = operation
        let desired = !(authorFollowing ?? false)
        Task { @MainActor in
            defer { if followOperation == operation { followOperation = nil } }
            do {
                try await BiliArchiveLike.setFollowing(mid: mid, follow: desired, auth: .shared)
                guard account == AuthStore.shared.mid, followOperation == operation else { return }
                relationRevision += 1
                authorFollowing = desired
                feedbackMessage = desired ? "已关注 UP 主" : "已取消关注"
            } catch {
                if account == AuthStore.shared.mid, followOperation == operation { feedbackMessage = error.localizedDescription }
            }
        }
    }

    private func loadDrawerContent() async -> Bool {
        guard !item.isBangumi, item.aid > 0 else { return false }
        let aid = item.aid
        let mid = item.uploaderID
        let revision = relationRevision
        async let tv = try? BiliWebCatalog.playerCard(aid: aid)
        async let author: BiliWebCatalog.UploaderPage? = {
            guard let mid, mid > 0 else { return nil }
            return try? await BiliWebCatalog.uploaderPage(mid: mid, number: 1)
        }()
        let (response, profile) = await (tv, author)
        guard !Task.isCancelled else { return false }
        headerTitle = response?.title?.nilIfBlankForWorkCard
        headerCount = response?.ugcExt?.archiveView?.nilIfBlankForWorkCard
        notificationTarget = response?.uploader?.notificationTarget
        if let profile { authorFaceURL = normalizeImageURL(profile.face) }
        if relationRevision == revision { authorFollowing = response?.uploader?.hasFollow ?? profile?.isFollowing }
        var sections = response?.modules ?? []
        if !sections.contains(where: { $0.title.contains("作品") }), let profile {
            let cards = (profile.result ?? []).compactMap(\.card)
            if !cards.isEmpty { sections.insert(.init(id: "works", title: "Ta的作品", entries: cards.map { .video($0) }, listType: 11), at: 0) }
        }
        if !sections.contains(where: { $0.title.contains("合集") }), let profile {
            let albums = profile.collections.filter { $0.id > 0 }
            if !albums.isEmpty {
                let index = sections.firstIndex { $0.title.contains("推荐") } ?? sections.endIndex
                sections.insert(.init(id: "collections", title: "Ta的合集", entries: albums.map { .collection($0) }), at: index)
            }
        }
        modules = sections
        if !sections.contains(where: { $0.title.contains("推荐") }) {
            let cards = try? await BiliWebCatalog.relatedPlayerCards(aid: aid)
            guard !Task.isCancelled else { return false }
            if let cards, !cards.isEmpty { sections.append(.init(id: "related", title: "相关推荐", entries: cards.map { .video($0) })) }
            modules = sections
        }
        if headerCount == nil, let detail = try? await BiliWebCatalog.detail(aid: aid), !Task.isCancelled {
            headerCount = formatCount(detail.stat?.view).nilIfBlankForWorkCard
        }
        return !Task.isCancelled && !sections.isEmpty
    }

    private func playbackButton(_ control: Control, title: String, icon: TransportActionLabel.Icon, action: @escaping () -> Void) -> some View {
        Button {
            if control != .play { controls = false }
            action()
        } label: {
            TransportActionLabel(title: title, icon: icon, focused: focused == control)
        }
        .buttonStyle(BareTVButtonStyle())
        .focused($focused, equals: control)
        .prefersDefaultFocus(control == .play && returnToAction == nil, in: hudScope)
        .background {
            if uploaderSpaceLink == nil, focused == control, let triple, scenePhase == .active {
                RemoteButtonHold(action: triple)
            }
        }
        .accessibilityIdentifier("player.control." + String(describing: control))
    }

    private func dismissCommand() {
        if let command { dismissedCommands.insert(command.id) }
        command = nil
        focused = .surface
    }

    private func exitPlayer() {
        if choosingDrawerOrder, let selectedModule {
            choosingDrawerOrder = false
            focused = .drawerOrder(selectedModule.id)
            return
        }
        if command != nil { dismissCommand(); return }
        if seeking.holding { seeking.reset(); return }
        _ = seeking.closePreview()
        if let setting { close(setting) }
        else if selectedModuleID != nil { leaveModules() }
        else if controls { moduleReturnFocus = nil; controls = false }
        else { dismiss() }
    }

    private func settingButton(_ value: Setting) -> some View {
        let status = value == .favorite && membership?.query == favoriteQuery ? membership?.saved : nil
        let saved = status == true
        let symbol: String
        switch value {
        case .episodes, .works: symbol = "rectangle.stack"
        case .feedback: symbol = "hand.thumbsdown"
        case .favorite: symbol = saved ? "star.fill" : "star"
        case .share: symbol = "square.and.arrow.up"
        default: symbol = "gearshape"
        }
        return Button { open(value) } label: {
            TransportActionLabel(title: saved ? "已收藏" : value.rawValue, icon: .symbol(symbol, active: saved), focused: focused == .setting(value))
        }
            .buttonStyle(BareTVButtonStyle())
            .focused($focused, equals: .setting(value))
            .prefersDefaultFocus(returnToAction == value, in: hudScope)
            .background {
                if uploaderSpaceLink == nil, focused == .setting(value), let triple, scenePhase == .active {
                    RemoteButtonHold(action: triple)
                }
            }
            .accessibilityAddTraits(saved ? .isSelected : [])
            .accessibilityValue(status.map { $0 ? "已收藏" : "未收藏" } ?? "")
            .accessibilityIdentifier("player.setting." + String(describing: value))
    }

    private func open(_ value: Setting) {
        pendingFocus = nil
        if value == .favorite {
            guard AuthStore.shared.isLoggedIn else { login(); return }
            guard removal == nil else { return }
            if let query = favoriteQuery, membership?.query == query, membership?.saved == true {
                removal = query
                controlsInteraction += 1
                return
            }
        }
        if value == .share || value == .help || value == .feedback || value == .favorite || value == .works {
            resumeAfterPanel = player.timeControlStatus != .paused
            player.pause()
        }
        setting = value
    }

    @MainActor private func removeFavorite(_ query: FavoriteQuery) async {
        defer {
            if removal == query {
                removal = nil
                controlsInteraction += 1
            }
        }
        let auth = AuthStore.shared
        do {
            let folders = try await BiliFavoriteFolder.all(mid: query.mid, videoID: query.aid)
            try Task.checkCancellation()
            guard favoriteQuery == query else { return }
            if BiliFavoriteFolder.containsVideo(in: folders) != false {
                guard let fields = BiliFavoriteFolder.removalFields(videoID: query.aid, folders: folders) else {
                    feedbackMessage = "暂时无法读取收藏状态"
                    return
                }
                _ = try await BiliAccountAction.post("/x/v3/fav/resource/deal", fields: fields, auth: auth)
                try Task.checkCancellation()
                guard favoriteQuery == query else { return }
                let updated = try await BiliFavoriteFolder.all(mid: query.mid, videoID: query.aid)
                try Task.checkCancellation()
                guard favoriteQuery == query else { return }
                guard BiliFavoriteFolder.containsVideo(in: updated) == false else {
                    feedbackMessage = "收藏状态尚未更新"
                    return
                }
            }
            membership = (query, false)
            feedbackMessage = "哼！竟然真的抛弃了人家"
        } catch {
            if !Task.isCancelled, favoriteQuery == query { feedbackMessage = error.localizedDescription }
        }
    }

    private func close(_ value: Setting) {
        if value == .share || value == .help || value == .feedback || value == .favorite || value == .works {
            if resumeAfterPanel && scenePhase == .active { player.play() }
            resumeAfterPanel = false
        }
        if value == .share && shareFromCommand {
            shareFromCommand = false
            setting = nil
            focused = .surface
            return
        }
        let direct = value == openedShortcut
        if direct { openedShortcut = nil }
        if direct || value == .share || value == .episodes || value == .root || value == .feedback || value == .favorite || value == .works {
            returnToAction = value
            setting = nil
            focused = .setting(value)
        } else {
            let parent: Setting = value == .info || value == .help ? .more : .root
            pendingFocus = value.menuID
            setting = parent
        }
    }

    private func settingsPanel(_ value: Setting) -> some View {
        let options: [PlaybackQualityMenu.Choice]
        let selected: Int?
        let categories: [Setting] = (labSpeed == 0 ? [] : [.speed]) + (quality.choices.isEmpty ? [] : [.quality]) + [.mode, .more]
        switch value {
        case .root:
            options = categories.map { .init(id: $0.menuID, title: $0.rawValue) }
            selected = nil
        case .share, .episodes, .info, .help, .feedback, .favorite, .works:
            options = []
            selected = nil
        case .quality:
            options = quality.choices
            selected = quality.current
        case .speed:
            options = TVPlaybackSpeed.values.map { .init(id: Int($0 * 100), title: TVPlaybackSpeed.title($0)) }
            selected = Int(speed * 100)
        case .mode:
            options = [.init(id: 2501, title: "自动连播"), .init(id: 2503, title: "单集循环")]
            selected = loop ? 2503 : 2501
        case .more:
            options = [.init(id: 906, title: "进度显示"), .init(id: 901, title: danmaku ? "弹幕已开" : "弹幕开关"),
                       .init(id: 902, title: "视频信息"), .init(id: 903, title: "问题反馈"), .init(id: 908, title: "镜像播放")] + (hasLoudness ? [.init(id: 910, title: "音量均衡")] : [])
            selected = nil
        }
        return GeometryReader { geometry in
            let scale = min(geometry.size.width / 1920, geometry.size.height / 1080)
            ZStack(alignment: .topTrailing) {
                LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                    .frame(width: geometry.size.width - 586 * scale)
                VStack(alignment: .leading, spacing: 4 * scale) {
                    Text(value.rawValue).font(.system(size: 28 * scale)).frame(height: 34 * scale)
                    ScrollView {
                        VStack(spacing: 12 * scale) {
                            ForEach(options) { option in
                                let checked = option.id == selected || (value == .more && ((option.id == 901 && danmaku) || (option.id == 906 && showProgress) || (option.id == 908 && mirror) || (option.id == 910 && loudness)))
                                let highlighted = focused == .option(option.id)
                                Button {
                                    switch value {
                                    case .root:
                                        if let next = categories.first(where: { $0.menuID == option.id }) { open(next) }
                                    case .share, .episodes, .info, .feedback, .help, .favorite, .works: break
                                    case .quality: close(value); changeQuality(option.id)
                                    case .speed: close(value); changeSpeed(Float(option.id) / 100)
                                    case .mode: close(value); loop = option.id == 2503
                                    case .more:
                                        if option.id == 906 { showProgress.toggle() }
                                        else if option.id == 901 { danmaku.toggle() }
                                        else if option.id == 902 { open(.info) }
                                        else if option.id == 903 { open(.help) }
                                        else if option.id == 908 { mirror.toggle() }
                                        else if option.id == 910 { loudness.toggle() }
                                    }
                                } label: {
                                    HStack {
                                        Text(option.title)
                                        Spacer()
                                        if checked {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 22 * scale, weight: .bold))
                                                .frame(width: 30 * scale, height: 30 * scale)
                                                .accessibilityHidden(true)
                                        }
                                    }
                                    .fontWeight(highlighted || checked ? .bold : .regular)
                                    .padding(.horizontal, 30 * scale).frame(height: 80 * scale)
                                    .foregroundStyle(highlighted ? Color(white: 33 / 255) : (checked ? pink : Color(white: 238 / 255)))
                                    .background(highlighted ? Color(white: 238 / 255) : Color(white: 33 / 255),
                                                in: RoundedRectangle(cornerRadius: 8 * scale))
                                }
                                .buttonStyle(BareTVButtonStyle())
                                .focused($focused, equals: .option(option.id))
                                .prefersDefaultFocus(option.id == (pendingFocus ?? selected ?? options.first?.id), in: settingsScope)
                                .accessibilityAddTraits(checked ? .isSelected : [])
                                .accessibilityIdentifier("player.option." + String(option.id))
                            }
                        }
                    }
                }
                .font(.system(size: 28 * scale))
                .frame(width: 502 * scale).padding(.trailing, 90 * scale).padding(.top, 90 * scale)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        }
        .focusScope(settingsScope)
        .task {
            let target = (pendingFocus ?? selected ?? options.first?.id).map(Control.option)
            focused = target
            do { try await Task.sleep(for: .milliseconds(110)) } catch { return }
            if focused != target { focused = target }
        }
    }

    private var videoInfoPanel: some View {
        GeometryReader { geometry in
            let scale = min(geometry.size.width / 1920, geometry.size.height / 1080)
            ZStack(alignment: .topTrailing) {
                LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                    .frame(width: geometry.size.width - 586 * scale)
                VStack(alignment: .leading, spacing: 24 * scale) {
                    Text("视频信息").font(.system(size: 28 * scale))
                    Text(title).lineLimit(3)
                    if let label = quality.choices.first(where: { $0.id == quality.current })?.title {
                        LabeledContent("清晰度", value: label)
                    }
                    let dimensions = player.currentItem?.presentationSize ?? .zero
                    if dimensions.width > 0, dimensions.height > 0 {
                        LabeledContent("分辨率", value: "\(Int(dimensions.width)) × \(Int(dimensions.height))")
                    }
                    LabeledContent("倍速", value: TVPlaybackSpeed.title(speed))
                    Button("返回") { close(.info) }
                        .accessibilityIdentifier("player.info.back")
                }
                .font(.system(size: 26 * scale))
                .frame(width: 502 * scale).padding(.trailing, 90 * scale).padding(.top, 90 * scale)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        }
    }

    private func moveFromTimeline(_ direction: MoveCommandDirection) {
        guard canSeekUsingRemote, !seeking.holding else { return }
        switch direction {
        case .up: focused = item.isBangumi ? .play : .setting(.favorite)
        case .down:
            focused = item.isBangumi ? .play : .setting(shortcuts.first ?? .root)
        default: break
        }
    }

    private func switchFromSurface(_ offset: Int) {
        guard acceptsPlaybackInput, !tripleAnimating, !seeking.holding else { return }
        if !moveVideo(offset) { controls = true }
    }

    private func activateTimeline() {
        guard canTogglePlayback else { return }
        controlsInteraction += 1
        if !confirmSeekPreview() { toggle() }
    }

    private func activateSurface() {
        guard surfaceAvailable, canTogglePlayback else { return }
        if !confirmSeekPreview(), !playbackRequested, player.currentItem?.status == .readyToPlay {
            toggle()
            return
        }
        revealControls()
    }

    private func pressPlayPause() {
        guard canTogglePlayback else { return }
        controlsInteraction += 1
        if !confirmSeekPreview() {
            let pausing = playbackRequested
            toggle()
            if pausing && !controls { revealControls() }
        }
    }

    private func confirmSeekPreview() -> Bool {
        guard seeking.closePreview() else { return false }
        if !playbackRequested { toggle() }
        return true
    }

    private func revealControls() {
        withAnimation(.easeOut(duration: 0.2)) { controls = true }
    }

    private func bufferedProgress(width: CGFloat, duration: Double) -> some View {
        let ranges = player.currentItem?.loadedTimeRanges ?? []
        return ForEach(ranges.indices, id: \.self) { index in
            let range = ranges[index].timeRangeValue
            let start = range.start.seconds
            let end = range.end.seconds
            if start.isFinite, end.isFinite {
                let left = min(1, max(0, start / duration))
                let right = min(1, max(left, end / duration))
                Capsule().fill(.white.opacity(0.34))
                    .frame(width: width * (right - left))
                    .offset(x: width * left)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func seekPreview(width: CGFloat, duration: Double) -> some View {
        if let seconds = seeking.target {
            let partCover = normalizeImageURL(page.cover)
            PlayerSeekPreview(aid: page.aid ?? item.aid, cid: cid, seconds: seconds, duration: duration,
                              width: width, cover: partCover.isEmpty ? item.coverURL : partCover, artwork: seekArtwork)
        }
    }

    private func seek(_ direction: Int) {
        guard restorationShouldPlay == nil else { return }
        if controls { controlsInteraction += 1 }
        seeking.step(direction, player: player)
    }

    private struct Surface: UIViewRepresentable {
        let player: AVPlayer
        let title: String
        let itemID: String
        let backdropURL: URL?
        let mirror: Bool
        let enabled: Bool
        let triple: ((RemoteHoldPhase) -> Void)?
        let showControls: () -> Void
        let toggle: () -> Void

        func makeUIView(context: Context) -> Screen { Screen() }
        func updateUIView(_ view: Screen, context: Context) {
            if (view.available && !enabled) || (view.actions?.triple != nil && triple == nil) {
                view.finishPress(.cancelled)
            }
            view.actions = self
            view.isAccessibilityElement = enabled
            view.accessibilityLabel = title
            view.accessibilityIdentifier = "player.video." + itemID
            let transform = CGAffineTransform(scaleX: mirror ? -1 : 1, y: 1)
            if view.video.affineTransform() != transform { view.video.setAffineTransform(transform) }
            view.attachPicture(player, backdropURL: backdropURL, landscapeGravity: .resizeAspect)
            if view.available != enabled {
                view.available = enabled
                view.setNeedsFocusUpdate()
            }
        }
        static func dismantleUIView(_ view: Screen, coordinator: Void) {
            view.finishPress(.cancelled)
            view.detachPicture()
            view.actions = nil
        }
        final class Screen: VideoPictureView {
            var actions: Surface?
            var available = true
            override var canBecomeFocused: Bool { available }
            private var timer: Task<Void, Never>?
            private var held = false
            private var selectDown = false

            override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
                super.didUpdateFocus(in: context, with: coordinator)
                if context.previouslyFocusedView === self && context.nextFocusedView !== self { finishPress(.cancelled) }
            }

            override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
                var remaining = presses
                for press in presses {
                    switch press.type {
                    case .select:
                        selectDown = true
                        if timer == nil, actions?.triple != nil {
                            timer = Task { @MainActor [weak self] in
                                do { try await Task.sleep(for: .seconds(RemoteButtonHold.recognitionDelay)) } catch { return }
                                self?.held = true
                                self?.actions?.triple?(.began)
                            }
                        }
                    case .playPause: actions?.toggle()
                    default: continue
                    }
                    remaining.remove(press)
                }
                if !remaining.isEmpty { super.pressesBegan(remaining, with: event) }
            }
            override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
                if presses.contains(where: { $0.type == .select }) {
                    let tap = selectDown && !held
                    finishPress(.ended)
                    if tap { actions?.showControls() }
                }
                let other = presses.filter { ![.select, .playPause].contains($0.type) }
                if !other.isEmpty { super.pressesEnded(other, with: event) }
            }
            override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
                if presses.contains(where: { $0.type == .select }) { finishPress(.cancelled) }
                super.pressesCancelled(presses, with: event)
            }
            func finishPress(_ phase: RemoteHoldPhase) {
                selectDown = false
                timer?.cancel()
                timer = nil
                if held { actions?.triple?(phase) }
                held = false
            }
        }
    }
}
