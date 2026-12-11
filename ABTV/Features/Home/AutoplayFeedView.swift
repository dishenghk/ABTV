import AVFoundation
import OSLog
import SwiftUI

enum BrowseFocus: Hashable {
    case search, account, frequent, membership, directory, seasonLink, chase, like, uploader, channelLink, channel(BiliChannel.Content), row(String)
}

struct AutoplayFeedView: View {
    private static let log = Logger(subsystem: "com.abtv.appletv", category: "FeedNavigation")
    let auth: AuthStore
    let active: Bool
    let refreshRevision: Int
    let focus: FocusState<BrowseFocus?>.Binding
    let play: (VideoCardItem) -> Void
    let openLogin: () -> Void
    @State private var items: [VideoCardItem] = []
    @State private var fallbackTags: [Int64: String] = [:]
    @State private var selectedID: String?
    @State private var nextPage: Int? = 1
    @State private var nextPageIndex = 0
    @State private var requestedPage = 1
    @State private var refreshing = false
    @State private var attempt = 0
    @State private var error: String?
    @State private var playingID: String?
    @State private var loading = false
    @State private var settings: BiliWebCatalog.AutoplaySettings?
    @State private var endedID: String?
    @State private var fullscreen = false
    @State private var fullscreenMuted = false
    @State private var remoteInput = 0
    @State private var fullscreenID: String?
    @State private var restoringID: String?
    @State private var seasonReturnRow: String?
    @State private var space: ContinuousSpaceSource?
    @State private var spaceReturnFocus: BrowseFocus?
    @State private var spaceReturnRow: String?
    @Environment(\.returnedVideoID) private var returnedVideoID
    @State private var previewPlayer: VideoPlaybackModel?
    @State private var transferred: VideoPlaybackModel?
    @State private var returnedPreview: VideoPlaybackModel?
    @State private var previewID: String?
    @State private var position: FeedPlaybackPosition?
    @State private var triple = TripleConnect()
    @State private var preloader = FeedPreviewPreloader()
    @AppStorage("player.quality") private var previewQuality = 64
    @Environment(\.scenePhase) private var scenePhase

    // Align the card midpoint 11 points below the midpoint of the list, as in the TV feed.
    private let rowAnchor = UnitPoint(x: 0.5, y: 0.5 + 11 / (889.0 - 171))
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var selected: VideoCardItem? { items.first { $0.id == selectedID } ?? items.first }

    private var previewsActive: Bool {
        active && space == nil && !fullscreen && !refreshing && settings?.previewsOnFocus != false
    }

    private struct PreloadWindow: Equatable {
        let current: VideoCardItem
        let following: [VideoCardItem]
        let quality: Int
        let player: AVPlayer?
    }

    private var preloadWindow: PreloadWindow? {
        guard previewsActive, scenePhase == .active, let selectedID,
              let index = items.firstIndex(where: { $0.id == selectedID }) else { return nil }
        let player = playingID == selectedID && previewID == selectedID ? previewPlayer?.player : nil
        return PreloadWindow(current: items[index], following: Array(items.dropFirst(index + 1).prefix(2)),
                             quality: previewQuality, player: player)
    }

    private struct IdleCountdown: Equatable {
        let videoID: String
        let focus: BrowseFocus
        let input: Int
    }

    private var idleCountdown: IdleCountdown? {
        guard active, scenePhase == .active, !fullscreen, fullscreenID == nil, restoringID == nil, seasonReturnRow == nil, spaceReturnRow == nil,
              triple.progress == nil, let id = playingID, id == selectedID, id == previewID,
              let target = focus.wrappedValue else { return nil }
        switch target {
        case .row(id), .seasonLink, .chase, .like, .uploader, .channelLink, .channel(.recommended):
            return IdleCountdown(videoID: id, focus: target, input: remoteInput)
        default: return nil
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if refreshing {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let selected {
                BrowsePreviewBackground(item: selected, isActive: previewsActive,
                                        isMuted: settings?.muted == true, position: $position,
                                        repeatsAtEnd: settings?.advancesAtEnd == false,
                                        adopted: returnedPreview,
                                        preloader: preloader,
                                        onPlayer: { player in
                    if player != nil || previewID == selected.id {
                        previewPlayer = player
                        previewID = player == nil ? nil : selected.id
                    }
                }, onPlayingChanged: { playing in
                    if playing, selected.id == selectedID { playingID = selected.id }
                    else if playingID == selected.id { playingID = nil }
                }, onEnded: advanceAfterPlayback)
                .accessibilityIdentifier("feed.preview." + selected.id)
                .allowsHitTesting(false)
                ScrollViewReader { scroll in
                    videoList
                        .onChange(of: focus.wrappedValue) { _, target in
                            guard case let .row(id) = target, !fullscreen, restoringID == nil else { return }
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                                scroll.scrollTo(id, anchor: rowAnchor)
                            }
                        }
                        .onChange(of: selectedID) { _, id in
                            if focus.wrappedValue == .channel(.recommended), let id {
                                scroll.scrollTo(id, anchor: rowAnchor)
                            }
                        }
                        .task(id: restoringID) {
                            guard let target = restoringID else { return }
                            scroll.scrollTo(target, anchor: rowAnchor)
                            // tvOS restores the presenting button after the cover's dismissal animation.
                            let destination: BrowseFocus = spaceReturnRow == target ? (spaceReturnFocus ?? .row(target)) : seasonReturnRow == target ? .seasonLink : .row(target)
                            for _ in 0..<6 {
                                do { try await Task.sleep(for: .milliseconds(75)) } catch { return }
                                if focus.wrappedValue == destination { break }
                                focus.wrappedValue = destination
                            }
                            spaceReturnFocus = nil
                            spaceReturnRow = nil
                            seasonReturnRow = nil
                            restoringID = nil
                        }
                }
                let content = activeContent(for: selected)
                FeedActionBar(row: selected, content: content, auth: auth, focus: focus,
                              openSeason: {
                                  guard let destination = selected.linkedSeason else { return }
                                  seasonReturnRow = selected.id
                                  play(destination)
                              }, openUploader: {
                                  guard let link = selected.feedRow?.uploaderLink else { return }
                                  spaceReturnFocus = .uploader
                                  spaceReturnRow = selected.id
                                  space = .uploader(link)
                              }, openChannel: { link in
                                  spaceReturnFocus = .channelLink
                                  spaceReturnRow = selected.id
                                  space = .channel(link)
                              }, openLogin: openLogin, triple: active && space == nil && !fullscreen && scenePhase == .active ? { phase in
                                  triple.handlePress(phase, aid: content.aid, auth: auth, login: openLogin)
                              } : nil, holding: triple.progress != nil)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            } else if let error {
                VStack(spacing: 28) {
                    Text(error).font(.system(size: 30))
                    Button("重新加载") { requestPage(1) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background {
            if idleCountdown != nil {
                FeedRemoteActivity { remoteInput += 1 }.allowsHitTesting(false)
            }
        }
        .task(id: idleCountdown) {
            guard let countdown = idleCountdown else { return }
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            guard idleCountdown == countdown, let item = selected, item.id == countdown.videoID,
                  let player = previewPlayer?.player, player.timeControlStatus == .playing,
                  player.currentItem?.status == .readyToPlay else { return }
            openFullscreen(item, automatically: true)
        }
        .onMoveCommand(perform: triple.progress != nil ? { _ in } : nil)
        .frame(width: 1920, height: 1080)
        .overlay(alignment: .bottom) {
            TripleConnectFeedback(interaction: triple).allowsHitTesting(false)
        }
        .onChange(of: selected.map { activeContent(for: $0).aid }) { _, _ in triple.reset() }
        .onChange(of: auth.mid) { _, _ in triple.reset() }
        .task(id: preloadWindow) {
            guard let window = preloadWindow else { preloader.stop(); return }
            let following = window.following.compactMap { item -> VideoPlaybackSelection? in
                guard item.feedRow?.hasPreview != false, let selection = VideoPlaybackSelection.fromCard(item),
                      auth.isLoggedIn || selection.feedClip?.requiresLogin != true else { return nil }
                return selection
            }
            await preloader.update(current: VideoPlaybackSelection.fromCard(window.current), following: following,
                                   quality: window.quality, player: window.player)
        }
        .onChange(of: selectedID) { _, id in
            triple.reset()
            if returnedPreview?.currentSelection?.item.id != id { returnedPreview = nil }
            guard let selected else { return }
            if let current = focus.wrappedValue, [.seasonLink, .like, .chase, .uploader, .channelLink].contains(current),
               !FeedActionBar.actions(for: selected, content: activeContent(for: selected)).contains(current) {
                focus.wrappedValue = .row(selected.id)
            }
        }
        .onChange(of: returnedVideoID) { _, destination in
            guard let seasonReturnRow, let row = items.first(where: { $0.id == seasonReturnRow }),
                  destination == row.linkedSeason?.id, destination != nil else { return }
            selectedID = seasonReturnRow
            restoringID = seasonReturnRow
        }
        .onChange(of: scenePhase) { _, phase in if phase != .active { triple.reset() } }
        .onDisappear {
            triple.reset()
            preloader.stop()
        }
        .fullScreenCover(item: $space, onDismiss: {
            if let spaceReturnRow { restoringID = spaceReturnRow }
        }) { source in
            UploaderSpaceView(source: source)
        }
        .fullScreenCover(isPresented: $fullscreen, onDismiss: {
            if let fullscreenID {
                Self.log.info("returnToFeed index=\(items.firstIndex { $0.id == fullscreenID } ?? -1)")
                selectedID = fullscreenID
                endedID = nil
                restoringID = fullscreenID
                self.fullscreenID = nil
                transferred = nil
            }
        }) {
            if let selected {
                VideoPlayerEntry(item: selected, transferred: transferred, advance: moveFullscreen,
                                 resume: position, repeatsAtEnd: settings?.advancesAtEnd == false, muted: fullscreenMuted,
                                 savePosition: { saved in
                    if saved.selection.item.id == selectedID { position = saved }
                }, onReturnPlayer: { model in
                    returnedPreview = model
                })
                .id(selected.id)
            }
        }
        .task(id: attempt) {
            if refreshing || nextPage == requestedPage {
                await load(requestedPage, replacing: refreshing, revision: attempt)
            }
        }
        .onChange(of: refreshRevision) { _, _ in
            guard active, !fullscreen, space == nil, !loading else { return }
            requestPage(1, replacing: true)
        }
        .onChange(of: focus.wrappedValue) { previous, newFocus in
            guard active, !fullscreen, fullscreenID == nil, seasonReturnRow == nil, spaceReturnRow == nil, case let .row(id) = newFocus,
                  restoringID == nil || restoringID == id,
                  let index = items.firstIndex(where: { $0.id == id }) else { return }
            if previous == .channel(.recommended), let selectedID, selectedID != id {
                focus.wrappedValue = .row(selectedID)
                return
            }
            if selectedID != id { endedID = nil }
            selectedID = id
            loadNextPageIfNeeded(at: index)
        }
    }

    private func openFullscreen(_ item: VideoCardItem, automatically: Bool) {
        guard !fullscreen else { return }
        returnedPreview = nil
        let source = previewID == item.id ? previewPlayer : nil
        fullscreenMuted = automatically && source?.player?.isMuted == true
        if source?.player?.currentItem?.status == .readyToPlay {
            if let saved = source?.feedPosition { position = saved }
            transferred = source
            source?.transferredToFullscreen = true
        }
        selectedID = item.id
        fullscreenID = item.id
        var transaction = Transaction()
        transaction.disablesAnimations = automatically
        withTransaction(transaction) { fullscreen = true }
    }

    private func activeContent(for row: VideoCardItem) -> VideoCardItem {
        if previewID == row.id, let selection = previewPlayer?.currentSelection {
            return selection.contentItem
        }
        return position?.forItem(row)?.selection.contentItem ?? row
    }

    private var videoList: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(items) { item in
                    let row = FeedRow(item: item, selected: selectedID == item.id,
                                      focused: focus.wrappedValue == .row(item.id),
                                      playing: playingID == item.id,
                                      fallbackTag: fallbackTags[item.aid])
                    Button {
                        openFullscreen(item, automatically: false)
                    } label: {
                        row
                    }
                    .focused(focus, equals: .row(item.id))
                    .buttonStyle(BareTVButtonStyle())
                    .onMoveCommand { move($0, from: item) }
                    .background {
                        if active, space == nil, !fullscreen, scenePhase == .active, focus.wrappedValue == .row(item.id),
                           !activeContent(for: item).isBangumi, activeContent(for: item).aid > 0 {
                            let aid = activeContent(for: item).aid
                            RemoteButtonHold { phase in
                                triple.handlePress(phase, aid: aid, auth: auth, login: openLogin)
                            }
                        }
                    }
                    .accessibilityLabel(item.title)
                    .accessibilityValue(row.accessibilityValue)
                    .accessibilityAddTraits(selectedID == item.id ? [.isSelected] : [])
                    .accessibilityIdentifier("feed.row." + item.id)
                    .id(item.id)
                    .task(id: active && space == nil && !fullscreen ? item.aid : nil) {
                        guard active, space == nil, !fullscreen else { return }
                        await loadMissingTag(for: item)
                    }
                }
                if error != nil && !items.isEmpty, let nextPage {
                    Button("重新加载") { requestPage(nextPage) }
                }
            }
            .padding(.top, 16)
            .padding(.horizontal, 30)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .frame(width: 708, height: 889)
        .offset(x: 49, y: 191)
        .focusSection()
    }

    private func loadMissingTag(for item: VideoCardItem) async {
        guard item.aid > 0, !item.isBangumi, fallbackTags[item.aid] == nil,
              item.feedRow?.tag == nil, item.feedRow?.caption.isEmpty != false else { return }
        do {
            try await Task.sleep(for: .milliseconds(180))
            guard fallbackTags[item.aid] == nil else { return }
            let tag = try await BiliWebCatalog.recommendationTag(aid: item.aid)
            try Task.checkCancellation()
            fallbackTags[item.aid] = tag
        } catch {}
    }

    private func move(_ direction: MoveCommandDirection, from item: VideoCardItem) {
        guard triple.progress == nil, let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        switch direction {
        case .up:
            focus.wrappedValue = index == 0 ? .channel(.recommended) : .row(items[index - 1].id)
        case .down:
            if items.indices.contains(index + 1) { focus.wrappedValue = .row(items[index + 1].id) }
            else if let nextPage, !loading { requestPage(nextPage) }
        case .right:
            if let action = FeedActionBar.actions(for: item, content: activeContent(for: item)).first {
                focus.wrappedValue = action
            }
        default: break
        }
    }

    private func requestPage(_ number: Int, replacing: Bool = false) {
        requestedPage = number
        refreshing = replacing
        error = nil
        attempt += 1
    }

    private func loadNextPageIfNeeded(at index: Int) {
        if index >= nextPageIndex, let nextPage, !loading, error == nil { requestPage(nextPage) }
    }

    private func moveFullscreen(_ offset: Int) {
        guard let index = items.firstIndex(where: { $0.id == selectedID }) else { return }
        let next = index + offset
        Self.log.info("moveFullscreen from=\(index) to=\(next)")
        if items.indices.contains(next) {
            transferred = nil
            endedID = nil
            position = nil
            selectedID = items[next].id
            fullscreenID = items[next].id
            loadNextPageIfNeeded(at: next)
        } else if offset > 0, let nextPage {
            endedID = selectedID
            if !loading { requestPage(nextPage) }
        }
    }

    private func advanceAfterPlayback(_ item: VideoCardItem) {
        guard active, seasonReturnRow == nil, spaceReturnRow == nil, settings?.advancesAtEnd != false, selectedID == item.id,
              let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        if index + 1 < items.count {
            endedID = nil
            let nextID = items[index + 1].id
            selectedID = nextID
            if focus.wrappedValue == .row(item.id) { focus.wrappedValue = .row(nextID) }
            else { loadNextPageIfNeeded(at: index + 1) }
        } else if let nextPage {
            endedID = item.id
            if !loading && error == nil { requestPage(nextPage) }
        }
    }

    @MainActor private func load(_ page: Int, replacing: Bool, revision: Int) async {
        loading = true
        defer { if attempt == revision { loading = false; refreshing = false } }
        do {
            let batch = try await BiliWebCatalog.autoplayFeed(page: page, fresh: replacing)
            try Task.checkCancellation()
            guard attempt == revision else { return }
            if replacing && !items.isEmpty && batch.items.isEmpty { return }
            if replacing {
                preloader.stop()
                items = []
                fallbackTags = [:]
                position = nil
                returnedPreview = nil
                endedID = nil
            }
            var known = Set(items.map(\.id))
            let new = batch.items.filter { known.insert($0.id).inserted }.prefix(max(0, 200 - items.count))
            let firstLoad = items.isEmpty
            if let configuration = batch.settings { settings = configuration }
            nextPageIndex = items.count + batch.nextPageOffset
            items.append(contentsOf: new)
            nextPage = new.isEmpty || items.count == 200 ? nil : page + 1
            if firstLoad, let first = items.first {
                selectedID = first.id
                if active, focus.wrappedValue != .channel(.recommended) { focus.wrappedValue = .row(first.id) }
            } else if items.isEmpty {
                nextPage = 1
                error = "暂无推荐视频"
            } else if let selected, endedID == selected.id, !new.isEmpty {
                if fullscreen { endedID = nil; moveFullscreen(1) }
                else { advanceAfterPlayback(selected) }
            }
        } catch {
            if !Task.isCancelled, attempt == revision, !replacing || items.isEmpty {
                self.error = error.localizedDescription
            }
        }
    }
}

// Observe presses at the window so even an arrow at the edge of the list restarts the idle timer.
struct FeedRemoteActivity: UIViewRepresentable {
    let pressed: () -> Void

    func makeUIView(context: Context) -> Observer { Observer() }
    func updateUIView(_ view: Observer, context: Context) { view.pressed = pressed }
    static func dismantleUIView(_ view: Observer, coordinator: ()) { view.detach() }

    final class Observer: UIView, UIGestureRecognizerDelegate {
        var pressed: (() -> Void)?
        private lazy var observer: UITapGestureRecognizer = {
            let gesture = UITapGestureRecognizer()
            gesture.allowedPressTypes = [UIPress.PressType.select, .upArrow, .downArrow, .leftArrow,
                                         .rightArrow, .menu, .playPause].map { NSNumber(value: $0.rawValue) }
            gesture.allowedTouchTypes = []
            gesture.delegate = self
            return gesture
        }()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            window?.addGestureRecognizer(observer)
        }

        func detach() { observer.view?.removeGestureRecognizer(observer) }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive press: UIPress) -> Bool {
            pressed?()
            return false
        }
    }
}
