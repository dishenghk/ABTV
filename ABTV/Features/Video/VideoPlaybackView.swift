import AVFoundation
import SwiftUI

struct VideoPlaybackView: View {
    let close: (() -> Void)?
    let owner: UGCVideoDetail.Owner?
    @Binding var pages: [UGCVideoDetail.VideoPage]
    let onContentChanged: (VideoCardItem) -> Void
    let onPageChanged: (Int64) -> Void
    let advance: ((Int) -> Void)?
    let muted: Bool
    let repeatsAtEnd: Bool
    let savePosition: (FeedPlaybackPosition) -> Void
    var onReturnPlayer: ((VideoPlaybackModel) -> Void)? = nil
    @State private var handedBackPlayer = false
    @State private var initialTime: CMTime?
    @State private var partPositions: [UGCVideoDetail.VideoPage.PlaybackID: CMTime] = [:]
    @State private var playAfterLoad = true
    @AppStorage("player.quality") private var requestedQuality = 64
    @AppStorage(PlayerLab.speedKey) private var labSpeed = -1
    @AppStorage("player.speed") private var speed = 1.0
    @AppStorage("player.loudness") private var loudness = true
    @AppStorage("player.loop") private var loop = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: VideoPlaybackModel
    @State private var adopting: Bool
    @State private var selection: VideoPlaybackSelection
    @State private var attempt = UUID()
    @State private var handoffCode: CGImage?
    @State private var trialEnded = false
    @State private var triple = TripleConnect()
    @State private var showLogin = false
    @AppStorage("danmaku_switch") private var danmakuEnabled = true

    init(selection: VideoPlaybackSelection, close: (() -> Void)? = nil, owner: UGCVideoDetail.Owner? = nil, pages: Binding<[UGCVideoDetail.VideoPage]> = .constant([]), startAt: CMTime? = nil,
         transferred: VideoPlaybackModel? = nil, advance: ((Int) -> Void)? = nil, repeatsAtEnd: Bool = false, muted: Bool = false, savePosition: @escaping (FeedPlaybackPosition) -> Void = { _ in },
         onReturnPlayer: ((VideoPlaybackModel) -> Void)? = nil,
         onContentChanged: @escaping (VideoCardItem) -> Void = { _ in },
         onPageChanged: @escaping (Int64) -> Void = { _ in }) {
        _initialTime = State(initialValue: startAt)
        _model = State(initialValue: transferred ?? VideoPlaybackModel())
        _adopting = State(initialValue: transferred != nil)
        self.close = close
        self.owner = owner
        self.advance = advance
        self.repeatsAtEnd = repeatsAtEnd
        self.muted = muted
        self.savePosition = savePosition
        self.onReturnPlayer = onReturnPlayer
        _selection = State(initialValue: selection)
        _pages = pages
        self.onContentChanged = onContentChanged
        self.onPageChanged = onPageChanged
    }

    private var currentCard: VideoCardItem {
        var card = selection.contentItem
        if let owner, owner.mid > 0 {
            card.uploaderID = owner.mid
            if !owner.name.isEmpty { card.authorName = owner.name }
        }
        return card
    }

    private var canSwitchWhileLoading: Bool {
        !showLogin && (advance != nil || pages.count > 1 || selection.item.feedClips.count > 1)
    }

    var body: some View {
        ZStack {
            Color.black
            if let player = model.player {
                let page = pages.first { $0.playbackID == selection.page.playbackID } ?? selection.page
                TVFullscreenPlayer(player: player, restorationShouldPlay: model.restorationShouldPlay,
                                   title: selection.title, item: currentCard, page: page,
                                   publicURL: selection.webURL, fromFeed: advance != nil, moveVideo: moveVideo, toggle: model.togglePlayback, login: { showLogin = true },
                                   triple: scenePhase == .active && !showLogin && !selection.contentItem.isBangumi && selection.contentItem.aid > 0 ? handleTriple : nil,
                                   tripleAnimating: triple.progress != nil, pages: pages, select: switchPage, restart: restartAction,
                                   dismiss: leavePlayer, playbackInputCovered: $showLogin,
                                   quality: model.quality, changeQuality: switchQuality,
                                   speed: labSpeed == 0 ? 1 : Float(speed), changeSpeed: { speed = Double($0) }, danmaku: $danmakuEnabled,
                                   loop: $loop, hasLoudness: model.hasLoudness, loudness: $loudness)
                    .onChange(of: labSpeed == 0 ? 1 : speed, initial: true) { _, rate in TVPlaybackSpeed.apply(Float(rate), to: player) }
                    .overlay(alignment: .bottom) {
                        TripleConnectFeedback(interaction: triple).allowsHitTesting(false)
                    }
                    .overlay(alignment: .topTrailing) {
                        if model.isPreview {
                            Text("试看")
                                .font(.system(size: 25, weight: .medium))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 6)
                                .background(.black.opacity(0.65), in: .capsule)
                                .padding(50)
                                .allowsHitTesting(false)
                        }
                    }
            } else if let message = trialEnded ? "本集试看已结束" : model.errorMessage {
                VStack(spacing: 30) {
                    Text(selection.title)
                        .font(.system(size: 36, weight: .semibold))
                        .lineLimit(2)
                    Text(message).font(.system(size: 28)).foregroundStyle(.white.opacity(0.72))
                    if let handoffCode {
                        Image(decorative: handoffCode, scale: 1)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 320, height: 320)
                            .accessibilityLabel("官方视频页面二维码")
                        Text("使用手机相机扫码观看").font(.system(size: 26))
                    }
                    HStack(spacing: 32) {
                        if selection.feedClip?.requiresLogin == true && !AuthStore.shared.isLoggedIn {
                            Button("登录") { showLogin = true }
                        }
                        Button("重新播放") {
                            selection = selection.fromBeginning
                            handoffCode = nil
                            trialEnded = false
                            attempt = UUID()
                        }
                        if handoffCode == nil, let url = selection.webURL {
                            Button("手机观看") { handoffCode = LoginQRCode.render(url.absoluteString) }
                        }
                        Button("返回", action: leavePlayer)
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: 1300)
                .foregroundStyle(.white)
                .onPlaybackDirectionButtons(enabled: canSwitchWhileLoading, perform: moveDuringLoad)
                .onExitCommand(perform: leavePlayer)
            } else {
                ProgressView().tint(.white).accessibilityLabel("正在准备播放")
                    .focusable()
                    .onPlaybackDirectionButtons(enabled: canSwitchWhileLoading, perform: moveDuringLoad)
                    .onExitCommand(perform: leavePlayer)
            }
        }
        .ignoresSafeArea()
        .task(id: attempt) {
            let current = selection
            let position = initialTime ?? current.startTime
            let play = playAfterLoad
            playAfterLoad = true
            initialTime = nil
            let ended: @MainActor () -> Void = {
                guard selection.id == current.id else { return }
                if model.isPreview {
                    trialEnded = true
                    model.stop()
                } else if moveToPart(1) {
                    return
                } else if repeatsAtEnd {
                    model.replay()
                } else { advance?(1) }
            }
            model.isMuted = muted
            if adopting, model.player != nil {
                adopting = false
                model.didEnd = ended
            } else {
                await model.start(selection: current, at: position, quality: requestedQuality, play: play, onEnded: ended)
            }
        }
        .onChange(of: loudness) { _, enabled in model.applyLoudness(enabled) }
        .onChange(of: loop, initial: true) { _, enabled in model.loopsCurrentItem = enabled }
        .onChange(of: scenePhase, initial: true) { _, phase in model.setActive(phase == .active) }
        .onDisappear {
            if let position = model.feedPosition { savePosition(position) }
            if !handedBackPlayer { model.stop() }
            triple.reset()
        }
        .onChange(of: AuthStore.shared.mid) { _, _ in triple.reset() }
        .onChange(of: selection.id) { _, _ in triple.reset() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { triple.reset() } }
        .fullScreenCover(isPresented: $showLogin) {
            ZStack(alignment: .trailing) {
                Color.black
                LoginPanel(auth: .shared) { showLogin = false }
            }
            .ignoresSafeArea()
            .onChange(of: AuthStore.shared.isLoggedIn) { _, signedIn in
                guard signedIn else { return }
                showLogin = false
                if selection.feedClip?.requiresLogin == true && model.player == nil { attempt = UUID() }
            }
        }
    }

    private func leavePlayer() {
        if let position = model.feedPosition { savePosition(position) }
        if let onReturnPlayer, model.player?.currentItem?.status == .readyToPlay {
            handedBackPlayer = true
            onReturnPlayer(model)
        }
        if let close { close() } else { dismiss() }
    }

    private func switchQuality(_ level: Int) {
        guard let player = model.player, model.quality.current != level else { return }
        playAfterLoad = model.restorationShouldPlay ?? (player.timeControlStatus != .paused)
        initialTime = model.restorationPosition ?? player.currentTime()
        requestedQuality = level
        attempt = UUID()
    }

    private func handleTriple(_ phase: RemoteHoldPhase) {
        triple.handlePress(phase, aid: selection.contentItem.aid, auth: .shared) { showLogin = true }
    }

    private func moveDuringLoad(_ offset: Int) { _ = moveVideo(offset) }

    private func moveToPart(_ offset: Int) -> Bool {
        if let next = selection.adjacentFeedClip(offset) {
            switchSelection(next)
            return true
        }
        guard let target = selection.adjacentPart(offset, in: pages, fromFeed: advance != nil) else { return false }
        switchPage(target)
        return true
    }

    private func moveVideo(_ offset: Int) -> Bool {
        guard !showLogin else { return false }
        // Directional presses follow the recommendation list until the viewer explicitly selects a part.
        if (advance == nil || selection.followsParts) && moveToPart(offset) { return true }
        guard let advance else { return false }
        advance(offset)
        return true
    }

    private func switchPage(_ page: UGCVideoDetail.VideoPage) {
        guard selection.page.playbackID != page.playbackID else { return }
        switchSelection(VideoPlaybackSelection(item: selection.item, page: page, title: page.part,
                                               followsParts: true, feedClipIndex: selection.feedClipIndex))
    }

    private func switchSelection(_ next: VideoPlaybackSelection) {
        if let player = model.player, let item = player.currentItem, item.status == .readyToPlay {
            let elapsed = player.currentTime().seconds
            let duration = item.duration.seconds
            if elapsed.isFinite, duration.isFinite, elapsed >= 10, elapsed <= duration - 10 {
                partPositions[selection.page.playbackID] = CMTime(seconds: elapsed.rounded(.down), preferredTimescale: 1)
            } else if duration.isFinite, duration > 0 {
                partPositions.removeValue(forKey: selection.page.playbackID)
            }
        }
        initialTime = partPositions[next.page.playbackID]
        playAfterLoad = true
        model.stop()
        selection = next
        onContentChanged(next.contentItem)
        trialEnded = false
        handoffCode = nil
        onPageChanged(next.page.cid)
        attempt = UUID()
    }

    private var restartAction: (() -> Void)? {
        guard case .resume = selection.historyPosition else { return nil }
        return { model.replay() }
    }
}
