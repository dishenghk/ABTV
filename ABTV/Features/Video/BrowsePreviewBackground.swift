import AVFoundation
import SwiftUI

struct BrowsePreviewBackground: View {
    let item: VideoCardItem
    var isActive = true
    var isMuted = false
    @Binding var position: FeedPlaybackPosition?
    var repeatsAtEnd: Bool
    var uploaderShade = false
    var adopted: VideoPlaybackModel? = nil
    var preloader: FeedPreviewPreloader? = nil
    var onPlayer: (VideoPlaybackModel?) -> Void = { _ in }
    var onPlayingChanged: (Bool) -> Void = { _ in }
    var onEnded: (VideoCardItem) -> Void = { _ in }

    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        GeometryReader { layout in
            ZStack {
                Color.black
                if isActive && scenePhase == .active && item.feedRow?.hasPreview != false {
                    ActivePreview(item: item, isMuted: isMuted,
                                  resume: position?.forItem(item), repeatsAtEnd: repeatsAtEnd,
                                  adopted: adopted?.currentSelection?.item.id == item.id ? adopted : nil,
                                  preloader: preloader,
                                  savePosition: { position = $0 },
                                  onPlayingChanged: onPlayingChanged, onEnded: onEnded, onPlayer: onPlayer)
                } else {
                    PreviewPoster(item: item)
                }
                if uploaderShade {
                    let gray = Color(white: 20 / 255)
                    LinearGradient(colors: [gray, gray.opacity(0.2)], startPoint: .leading, endPoint: .trailing)
                } else { PreviewShade() }
            }
            .frame(width: layout.size.width, height: layout.size.height)
            .clipped()
            .id(item.id)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

private struct PreviewShade: View {
    var body: some View {
        ZStack {
            LinearGradient(stops: [
                .init(color: .black, location: 0),
                .init(color: .black.opacity(0), location: 0.4),
                .init(color: .black.opacity(0), location: 0.6),
                .init(color: .black, location: 1)
            ], startPoint: .top, endPoint: .bottom)
            LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .leading, endPoint: .trailing)
        }
        .accessibilityHidden(true)
    }
}

private struct PreviewPoster: View {
    let item: VideoCardItem
    var detailCover: String?
    var resolveMissingCover = true
    @State private var resolvedCover: String?

    var body: some View {
        Group {
            if let frame = item.previewFrameURL, let url = URL(string: frame) {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(.black)
                    } else {
                        cardCover
                    }
                }
            } else {
                cardCover
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private var cardCover: some View {
        if !item.coverURL.isEmpty, item.coverURL != item.previewFrameURL, let url = URL(string: item.coverURL) {
            AsyncImage(url: url) { phase in
                if let image = phase.image { image.resizable() }
                else if case .failure = phase { detailImage }
            }
        } else {
            detailImage
        }
    }

    @ViewBuilder private var detailImage: some View {
        if let cover = resolvedCover ?? detailCover, !cover.isEmpty, cover != item.coverURL,
           cover != item.previewFrameURL, let url = URL(string: cover) {
            AsyncImage(url: url) { image in image.resizable().scaledToFit() } placeholder: { Color.clear }
        } else if resolveMissingCover {
            Color.clear.task(id: item.id) {
                guard let detail = try? await BiliWebCatalog.detail(for: item), !Task.isCancelled else { return }
                let page = detail.pages?.first { $0.cid == item.cid || (item.epId != nil && $0.epId == item.epId) }
                resolvedCover = [page?.cover, detail.pic].map { normalizeImageURL($0) }.first {
                    !$0.isEmpty && $0 != item.coverURL && $0 != item.previewFrameURL
                }
            }
        }
    }
}

private struct ActivePreview: View {
    @AppStorage("player.quality") private var requestedQuality = 64
    let item: VideoCardItem
    let isMuted: Bool
    let resume: FeedPlaybackPosition?
    let repeatsAtEnd: Bool
    let preloader: FeedPreviewPreloader?
    let savePosition: (FeedPlaybackPosition) -> Void
    let onPlayingChanged: (Bool) -> Void
    let onEnded: (VideoCardItem) -> Void
    let onPlayer: (VideoPlaybackModel?) -> Void

    init(item: VideoCardItem, isMuted: Bool, resume: FeedPlaybackPosition?, repeatsAtEnd: Bool,
         adopted: VideoPlaybackModel? = nil,
         preloader: FeedPreviewPreloader?,
         savePosition: @escaping (FeedPlaybackPosition) -> Void,
         onPlayingChanged: @escaping (Bool) -> Void,
         onEnded: @escaping (VideoCardItem) -> Void,
         onPlayer: @escaping (VideoPlaybackModel?) -> Void) {
        self.item = item
        self.isMuted = isMuted
        self.resume = resume
        self.repeatsAtEnd = repeatsAtEnd
        self.preloader = preloader
        self.savePosition = savePosition
        self.onPlayingChanged = onPlayingChanged
        self.onEnded = onEnded
        self.onPlayer = onPlayer
        _playback = State(initialValue: adopted ?? VideoPlaybackModel())
    }
    @State private var playback: VideoPlaybackModel
    @State private var nextClip: VideoPlaybackSelection?
    private var activeItem: VideoCardItem {
        nextClip?.contentItem ?? resume?.selection.contentItem ?? item
    }
    @State private var detailCover: String?

    var body: some View {
        ZStack {
            PreviewPoster(item: activeItem, detailCover: detailCover, resolveMissingCover: VideoPlaybackSelection.fromCard(item) != nil)
                .id(activeItem.cid)
            if let player = playback.player {
                PreviewVideoSurface(player: player, backdropURL: activeItem.portraitBackdropURL, onPlayingChanged: onPlayingChanged)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: nextClip?.feedClipIndex) { await load() }
        .onChange(of: playback.player) { _, player in onPlayer(player == nil ? nil : playback) }
        .onChange(of: isMuted, initial: true) { _, value in playback.isMuted = value }
        .onDisappear {
            onPlayer(nil)
            if !playback.transferredToFullscreen {
                if let position = playback.feedPosition { savePosition(position) }
                playback.stop()
            }
            onPlayingChanged(false)
        }
    }

    @MainActor private func load() async {
        if nextClip == nil, playback.player != nil, let selection = playback.currentSelection, selection.item.id == item.id {
            playback.transferredToFullscreen = false
            playback.isMuted = isMuted
            playback.loopsCurrentItem = false
            playback.didEnd = { finish(selection) }
            onPlayer(playback)
            if playback.player?.timeControlStatus != .playing { playback.player?.play() }
            return
        }
        if nextClip == nil {
            // A quick pass over a recommendation should not claim its preloaded item.
            do { try await Task.sleep(for: .milliseconds(preloader == nil ? 250 : 200)) }
            catch { return }
        }
        guard !Task.isCancelled else { return }
        let initial = resume?.selection ?? VideoPlaybackSelection.fromCard(item)
        let preloaded: Task<VideoPlaybackModel.Prepared, Error>? = if nextClip == nil, let initial, (resume?.time ?? .zero) == .zero {
            preloader?.take(initial, quality: requestedQuality)
        } else {
            nil
        }
        let selection: VideoPlaybackSelection
        if let nextClip {
            selection = nextClip
        } else if let initial {
            selection = initial
        } else {
            guard let detail = try? await BiliWebCatalog.detail(for: item), !Task.isCancelled else { return }
            detailCover = normalizeImageURL(detail.pic)
            guard let resolved = VideoPlaybackSelection.initial(for: item, detail: detail),
                  item.cid == 0 || resolved.page.cid == item.cid else { return }
            selection = resolved
            if let cover = resolved.page.cover, !cover.isEmpty { detailCover = normalizeImageURL(cover) }
        }
        await playback.start(selection: selection, at: nextClip == nil ? resume?.time ?? .zero : .zero,
                             quality: requestedQuality, preloaded: preloaded) {
            finish(selection)
        }
    }

    @MainActor private func finish(_ selection: VideoPlaybackSelection) {
        if !playback.isPreview, let next = selection.adjacentFeedClip(1) {
            playback.stop()
            nextClip = next
            detailCover = nil
            savePosition(FeedPlaybackPosition(selection: next, time: .zero))
            return
        }
        if repeatsAtEnd && !playback.isPreview { playback.replay() }
        else { onEnded(item) }
    }
}

private struct PreviewVideoSurface: UIViewRepresentable {
    let player: AVPlayer
    let backdropURL: URL?
    let onPlayingChanged: (Bool) -> Void

    func makeUIView(context: Context) -> Surface { Surface() }

    func updateUIView(_ view: Surface, context: Context) {
        view.onPlayingChanged = onPlayingChanged
        view.attach(player, backdropURL: backdropURL)
    }

    static func dismantleUIView(_ view: Surface, coordinator: Void) { view.detach() }

    final class Surface: VideoPictureView {
        private var displayObservation: NSKeyValueObservation?
        private var transportObservation: NSKeyValueObservation?
        private var isPlaying = false
        var onPlayingChanged: ((Bool) -> Void)?

        func attach(_ player: AVPlayer, backdropURL: URL?) {
            if video.player === player {
                attachPicture(player, backdropURL: backdropURL, landscapeGravity: .resizeAspectFill)
                return
            }
            detach()
            isUserInteractionEnabled = false
            isOpaque = false
            layer.opacity = 0
            attachPicture(player, backdropURL: backdropURL, landscapeGravity: .resizeAspectFill)
            displayObservation = video.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.updateDisplay() }
            }
            transportObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.updateDisplay() }
            }
        }

        func detach() {
            displayObservation?.invalidate()
            transportObservation?.invalidate()
            detachPicture()
            updateDisplay()
        }

        private func updateDisplay() {
            // Once the first frame is visible, buffering should leave that frame on screen.
            if video.isReadyForDisplay || video.player == nil {
                let opacity: Float = video.player == nil ? 0 : 1
                if layer.opacity != opacity {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    layer.opacity = opacity
                    CATransaction.commit()
                }
            }
            let playing = video.isReadyForDisplay && video.player?.timeControlStatus == .playing
            guard isPlaying != playing else { return }
            isPlaying = playing
            onPlayingChanged?(playing)
        }
    }
}
