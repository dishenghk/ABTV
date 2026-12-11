import AVKit
import Observation

struct VideoPlaybackSelection: Identifiable {
    let item: VideoCardItem
    let page: UGCVideoDetail.VideoPage
    let title: String
    var historyPosition: WatchHistory.Position = .beginning
    var followsParts = false
    var feedClipIndex: Int?

    var feedClip: VideoCardItem.FeedClip? {
        guard let feedClipIndex, item.feedClips.indices.contains(feedClipIndex) else { return nil }
        return item.feedClips[feedClipIndex]
    }

    var contentItem: VideoCardItem {
        guard item.feedClips.count > 1, let feedClip else { return item }
        return item.content(for: feedClip)
    }

    func adjacentFeedClip(_ offset: Int) -> Self? {
        guard !followsParts, offset == 1 || offset == -1, let feedClipIndex else { return nil }
        let index = feedClipIndex + offset
        guard item.feedClips.indices.contains(index) else { return nil }
        let target = item.feedClips[index].page
        return Self(item: item, page: target, title: target.part, feedClipIndex: index)
    }

    var id: String {
        if case let .episode(episodeID) = page.playbackID { return "\(item.id)-ep\(episodeID)" }
        return "\(item.id)-\(page.cid)"
    }

    var startTime: CMTime {
        guard case .resume(let seconds) = historyPosition else { return .zero }
        return CMTime(value: Int64(seconds), timescale: 1)
    }

    var fromBeginning: Self {
        var selection = self
        selection.historyPosition = .beginning
        return selection
    }

    func adjacentPart(_ offset: Int, in pages: [UGCVideoDetail.VideoPage], fromFeed: Bool) -> UGCVideoDetail.VideoPage? {
        guard !fromFeed || followsParts, offset == 1 || offset == -1,
              let index = pages.firstIndex(where: { $0.playbackID == page.playbackID }),
              pages.indices.contains(index + offset) else { return nil }
        return pages[index + offset]
    }

    static func initial(for item: VideoCardItem, detail: UGCVideoDetail, preferredCID: Int64? = nil) -> Self? {
        if item.watchHistory != nil, !item.isBangumi, detail.aid != item.aid { return nil }
        let pages = (detail.pages ?? []).filter { $0.cid > 0 }
        let preferred = preferredCID.flatMap { cid in pages.first { $0.cid == cid } }
        let initialPage: UGCVideoDetail.VideoPage?
        if item.watchHistory != nil {
            if let episode = item.epId { initialPage = pages.first { $0.epId == episode } }
            else { initialPage = pages.first { matchesRecordedPage($0, item: item, onlyPage: pages.count == 1) } }
        } else if let episode = item.epId, item.isBangumi {
            initialPage = pages.first { $0.epId == episode } ?? pages.first { $0.cid == item.cid } ?? pages.first
        } else {
            initialPage = pages.first { $0.cid == item.cid } ?? pages.first
        }
        if let page = preferred ?? initialPage {
            return forPage(page, item: item, title: pages.count > 1 ? page.part : detail.title,
                           onlyPage: pages.count == 1)
        }
        let cid = detail.cid ?? item.cid
        guard pages.isEmpty, cid > 0, !item.isBangumi else { return nil }
        let page = UGCVideoDetail.VideoPage(cid: cid, page: 1, part: detail.title, duration: detail.duration ?? 0)
        if item.watchHistory != nil, !matchesRecordedPage(page, item: item, onlyPage: true) { return nil }
        return forPage(page, item: item, title: detail.title, onlyPage: true)
    }

    static func forPage(_ page: UGCVideoDetail.VideoPage, item: VideoCardItem,
                        title: String, onlyPage: Bool = false) -> Self {
        var selection = Self(item: item, page: page, title: title)
        guard matchesRecordedPage(page, item: item, onlyPage: onlyPage), let record = item.watchHistory else {
            return selection
        }
        let durations = [page.duration, item.durationSeconds].filter { $0 > 0 }
        selection.historyPosition = record.position(duration: durations.min() ?? 0)
        return selection
    }

    private static func matchesRecordedPage(_ page: UGCVideoDetail.VideoPage, item: VideoCardItem,
                                            onlyPage: Bool) -> Bool {
        guard let record = item.watchHistory else { return false }
        if let episode = item.epId {
            return page.epId == episode && (item.cid <= 0 || item.cid == page.cid)
        }
        if item.cid > 0 { return page.cid == item.cid }
        if let number = record.pageNumber, number > 0 { return page.page == number }
        return onlyPage
    }

    var webURL: URL? {
        if let episode = page.epId ?? contentItem.epId, episode > 0 {
            return URL(string: "https://www.bilibili.com/bangumi/play/ep\(episode)")
        }
        if let season = contentItem.seasonId, season > 0 {
            return URL(string: "https://www.bilibili.com/bangumi/play/ss\(season)")
        }
        guard contentItem.aid > 0 else { return nil }
        return URL(string: "https://www.bilibili.com/video/av\(contentItem.aid)/?p=\(page.page)")
    }
}

struct FeedPlaybackPosition {
    let selection: VideoPlaybackSelection
    let time: CMTime

    func forItem(_ item: VideoCardItem) -> Self? {
        selection.item.id == item.id ? self : nil
    }
}

@MainActor
@Observable
final class VideoPlaybackModel {
    @ObservationIgnored var transferredToFullscreen = false
    @ObservationIgnored var didEnd: (@MainActor () -> Void)?
    private(set) var player: AVPlayer?
    private(set) var currentSelection: VideoPlaybackSelection?
    var feedPosition: FeedPlaybackPosition? {
        guard let currentSelection, let player, player.currentItem?.status == .readyToPlay else { return nil }
        let time = player.currentTime()
        guard time.isNumeric else { return nil }
        return FeedPlaybackPosition(selection: currentSelection, time: deliveredEnd ? .zero : time)
    }
    private var deliveredEnd = false
    private(set) var errorMessage: String?
    private(set) var isPreview = false
    private(set) var quality = PlaybackQualityMenu()
    private var loudnessMix: AVAudioMix?
    private var volumeGain: Float?
    var hasLoudness: Bool { loudnessMix != nil || volumeGain != nil }

    func applyLoudness(_ enabled: Bool) {
        player?.currentItem?.audioMix = enabled ? loudnessMix : nil
        player?.volume = enabled ? volumeGain ?? 1 : 1
    }

    struct Prepared {
        let loudnessMix: AVAudioMix?
        let volumeGain: Float?
        let item: AVPlayerItem
        let preview: Bool
        let quality: PlaybackQualityMenu
    }
    var loopsCurrentItem = false
    var isMuted = false {
        didSet { player?.isMuted = isMuted }
    }

    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var failureObserver: NSObjectProtocol?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var seekObserver: NSObjectProtocol?
    @ObservationIgnored private var active = true
    @ObservationIgnored private var resumeOnActivation = false
    private struct PendingStart {
        let position: CMTime
        var shouldPlay: Bool
        var seeking = false
    }
    private var pendingStart: PendingStart?
    var restorationPosition: CMTime? { pendingStart?.position }
    var restorationShouldPlay: Bool? { pendingStart?.shouldPlay }
    @ObservationIgnored private var generation: UInt = 0
    @ObservationIgnored private var preparation: Task<Prepared, Error>?
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    private let timeout: Duration
    private let checkInterval: Duration

    init(timeout: Duration = .seconds(20), checkInterval: Duration = .seconds(1)) {
        self.timeout = timeout
        self.checkInterval = checkInterval
    }

    func start(selection: VideoPlaybackSelection, at position: CMTime = .zero, quality requested: Int = 64, play: Bool = true,
               preloaded: Task<Prepared, Error>? = nil,
               onEnded: @escaping @MainActor () -> Void = {}) async {
        stop()
        let request = generation
        errorMessage = nil
        if selection.feedClip?.requiresLogin == true && !AuthStore.shared.isLoggedIn {
            preloaded?.cancel()
            errorMessage = "请先登录后播放"
            return
        }
        isPreview = false
        monitorProgress()
        let loading = Task {
            if let preloaded {
                do {
                    return try await withTaskCancellationHandler { try await preloaded.value } onCancel: { preloaded.cancel() }
                } catch {
                    try Task.checkCancellation()
                }
            }
            return try await Self.prepare(selection: selection, quality: requested)
        }
        preparation = loading
        do {
            let result = try await withTaskCancellationHandler {
                try await loading.value
            } onCancel: {
                loading.cancel()
            }
            try Task.checkCancellation()
            guard request == generation else { return }
            preparation = nil
            isPreview = result.preview
            quality = result.quality
            loudnessMix = result.loudnessMix
            volumeGain = result.volumeGain
            currentSelection = selection
            attach(result.item, title: isPreview ? "\(selection.title)（试看）" : selection.title,
                   at: position, play: play, onEnded: onEnded)
        } catch {
            guard request == generation else { return }
            if !Task.isCancelled { errorMessage = Self.readableError(error) }
            stop()
        }
    }

    static func prepare(selection: VideoPlaybackSelection, quality: Int) async throws -> Prepared {
        let requested = PlayerLab.requestedQuality(quality, fourKState: PlayerLab.fourKState)
        let response = try await BiliWebCatalog.playback(for: selection.contentItem, page: selection.page,
                                                         quality: requested, format: .dash)
        try Task.checkCancellation()
        return try await prepare(response: response, selection: selection, requested: requested)
    }

    private static func prepared(_ response: TVPlayURLResponse, requested: Int) async throws -> Prepared {
        let item = try await NativePlaybackSource.item(for: response, quality: requested)
        #if targetEnvironment(simulator)
        if !IndexedPlaybackSource.isIndexed(item), let track = try await item.asset.loadTracks(withMediaType: .video).first,
           let format = try await track.load(.formatDescriptions).first,
           CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_H264 {
            item.videoComposition = try await AVVideoComposition.videoComposition(with: item.asset, applyingCIFiltersWithHandler: { request in
                request.finish(with: request.sourceImage, context: nil)
            })
        }
        #endif
        let current = NativePlaybackSource.tracks(response, quality: requested)?.video.id ?? response.quality
        var mix: AVAudioMix?
        var volumeGain: Float?
        if let gain = response.volume?.linearGain {
            if IndexedPlaybackSource.isIndexed(item) {
                if gain <= 1 { volumeGain = gain }
            } else if let track = try? await item.asset.loadTracks(withMediaType: .audio).first {
                mix = PlaybackLoudness.mix(gain: gain, track: track)
            }
        }
        return Prepared(loudnessMix: mix, volumeGain: volumeGain, item: item, preview: response.isPreview == 1,
                        quality: PlaybackQualityMenu(response: response, current: current))
    }

    private static func prepare(response: TVPlayURLResponse, selection: VideoPlaybackSelection, requested: Int) async throws -> Prepared {
        guard response.dash != nil && !response.requiresDRM else {
            return try await prepared(response, requested: requested)
        }
        #if targetEnvironment(simulator)
        // Keep a supported HEVC rendition ahead of the simulator's intermittent green AVC output.
        let codec = NativePlaybackSource.tracks(response, quality: requested)?.video.codecs?.components(separatedBy: ".").first
        if codec == "hvc1" || codec == "hev1" {
            do { return try await prepared(response, requested: requested) }
            catch {
                try Task.checkCancellation()
                return try await progressiveFallback(selection: selection, requested: requested, preview: response.isPreview == 1)
            }
        }
        #endif
        return try await withThrowingTaskGroup(of: Prepared.self) { group in
            group.addTask {
                try await prepared(response, requested: requested)
            }
            group.addTask {
                try await Task.sleep(for: .seconds(4))
                return try await progressiveFallback(selection: selection, requested: requested, preview: response.isPreview == 1)
            }
            defer { group.cancelAll() }
            var failure: Error = NativePlaybackSource.SourceError.unavailable
            while let result = await group.nextResult() {
                try Task.checkCancellation()
                switch result {
                case .success(let track): return track
                case .failure(let error): failure = error
                }
            }
            throw failure
        }
    }

    private static func progressiveFallback(selection: VideoPlaybackSelection, requested: Int, preview: Bool) async throws -> Prepared {
        let mp4 = try await BiliWebCatalog.playback(for: selection.contentItem, page: selection.page, quality: requested, format: .progressive)
        guard mp4.durl?.isEmpty == false, (mp4.isPreview == 1) == preview else { throw NativePlaybackSource.SourceError.unavailable }
        return try await prepared(mp4, requested: requested)
    }

    func replaceItem(_ item: AVPlayerItem, title: String, at position: CMTime = .zero, play: Bool = true,
                     onEnded: @escaping @MainActor () -> Void) {
        stop()
        monitorProgress()
        attach(item, title: title, at: position, play: play, onEnded: onEnded)
    }

    private func attach(_ item: AVPlayerItem, title: String, at position: CMTime, play: Bool = true,
                        onEnded: @escaping @MainActor () -> Void) {
        let metadata = AVMutableMetadataItem()
        metadata.identifier = .commonIdentifierTitle
        metadata.value = title as NSString
        metadata.extendedLanguageTag = "und"
        item.externalMetadata = [metadata]
        let loudnessEnabled = UserDefaults.standard.object(forKey: "player.loudness") as? Bool ?? true
        let player = AVPlayer(playerItem: item)
        player.isMuted = isMuted
        self.player = player
        applyLoudness(loudnessEnabled)
        pendingStart = position.isNumeric && position > .zero ? PendingStart(position: position, shouldPlay: play) : nil
        statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, self.player?.currentItem === item else { return }
                switch item.status {
                case .readyToPlay: self.restorePosition(in: player, item: item)
                case .failed: self.handleFailure(of: item, error: item.error)
                default: break
                }
            }
        }
        failureObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] notification in
            let error = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            Task { @MainActor in self?.handleFailure(of: item, error: error) }
        }
        didEnd = onEnded
        seekObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.timeJumpedNotification, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.player?.currentItem === item, self.deliveredEnd,
                      item.duration.isNumeric, item.currentTime() < item.duration else { return }
                self.deliveredEnd = false
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.player?.currentItem === item, !self.deliveredEnd else { return }
                self.deliveredEnd = true
                if self.loopsCurrentItem && !self.isPreview {
                    self.replay()
                    return
                }
                self.didEnd?()
            }
        }
        if play && pendingStart == nil {
            if active { player.play() } else { resumeOnActivation = true }
        }
    }

    private func restorePosition(in player: AVPlayer, item: AVPlayerItem) {
        guard let start = pendingStart, !start.seeking else { return }
        if item.duration.isNumeric, start.position >= item.duration {
            finishRestore(in: player)
            return
        }
        pendingStart?.seeking = true
        player.seek(to: start.position, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak player] finished in
            Task { @MainActor in
                guard let self, let player, self.player === player, self.pendingStart?.seeking == true else { return }
                if finished {
                    self.finishRestore(in: player)
                } else {
                    self.pendingStart?.seeking = false
                    if let item = player.currentItem, item.status == .readyToPlay {
                        self.restorePosition(in: player, item: item)
                    }
                }
            }
        }
    }

    private func finishRestore(in player: AVPlayer) {
        guard let start = pendingStart else { return }
        pendingStart = nil
        if start.shouldPlay {
            if active { player.play() } else { resumeOnActivation = true }
        }
    }

    func togglePlayback() {
        guard let player else { return }
        if pendingStart != nil {
            pendingStart?.shouldPlay.toggle()
        } else if !active {
            resumeOnActivation.toggle()
        } else if player.timeControlStatus != .paused {
            player.pause()
        } else if isAtEnd(of: player) {
            replay()
        } else {
            player.play()
        }
    }

    private func isAtEnd(of player: AVPlayer) -> Bool {
        let position = player.currentTime()
        guard position.isNumeric, let duration = player.currentItem?.duration, duration.isNumeric, duration > .zero else {
            return deliveredEnd
        }
        return position >= duration || (deliveredEnd && duration.seconds - position.seconds <= 0.05)
    }

    func replay() {
        guard let player else { return }
        deliveredEnd = false
        pendingStart = nil
        player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        if active { player.play() } else { resumeOnActivation = true }
    }

    func setActive(_ value: Bool) {
        guard active != value else { return }
        active = value
        guard pendingStart == nil else { return }
        if value {
            if resumeOnActivation { player?.play() }
            resumeOnActivation = false
        } else if let player {
            resumeOnActivation = player.rate > 0 || player.timeControlStatus == .waitingToPlayAtSpecifiedRate
            player.pause()
        }
    }

    func stop() {
        currentSelection = nil
        deliveredEnd = false
        didEnd = nil
        generation &+= 1
        preparation?.cancel()
        preparation = nil
        watchdog?.cancel()
        watchdog = nil
        statusObservation?.invalidate()
        statusObservation = nil
        if let failureObserver {
            NotificationCenter.default.removeObserver(failureObserver)
            self.failureObserver = nil
        }
        if let seekObserver {
            NotificationCenter.default.removeObserver(seekObserver)
            self.seekObserver = nil
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        resumeOnActivation = false
        pendingStart = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        loudnessMix = nil
        volumeGain = nil
    }

    private func handleFailure(of item: AVPlayerItem, error: Error?) {
        guard player?.currentItem === item else { return }
        let status = item.errorLog()?.events.last { (400...599).contains($0.errorStatusCode) }?.errorStatusCode
        errorMessage = Self.readableError(error, httpStatus: status)
        stop()
    }

    private func monitorProgress() {
        let request = generation
        watchdog = Task { @MainActor [weak self, checkInterval] in
            var lastProgress = ContinuousClock.now
            var lastTime: Double?
            while !Task.isCancelled {
                do { try await Task.sleep(for: checkInterval) } catch { return }
                guard let self, self.generation == request else { return }
                let now = ContinuousClock.now
                let player = self.player
                let paused = player?.timeControlStatus == .paused && player?.currentItem?.status == .readyToPlay
                if !self.active || (paused && self.pendingStart == nil) {
                    lastProgress = now
                } else if let player, player.timeControlStatus == .playing {
                    let time = player.currentTime().seconds
                    if let lastTime, time.isFinite, abs(time - lastTime) > 0.01 { lastProgress = now }
                    lastTime = time
                }
                if now - lastProgress >= self.timeout {
                    self.errorMessage = "视频加载超时，请检查网络后重试"
                    self.stop()
                    return
                }
            }
        }
    }

    static func readableError(_ error: Error?, httpStatus: Int? = nil) -> String {
        if let httpStatus { return "视频地址请求失败（HTTP \(httpStatus)），请重新加载" }
        if let error = error as? URLError {
            switch error.code {
            case .noPermissionsToReadFile: return "无法读取视频地址，请重新加载"
            case .userAuthenticationRequired: return "视频服务器要求身份验证"
            case .timedOut: return "视频加载超时，请检查网络后重试"
            default: return "无法连接视频服务器，请检查网络后重试"
            }
        }
        if let error = error as? AVError {
            if error.code == .contentIsNotAuthorized { return "播放服务未授权此内容" }
            return "无法播放当前视频源"
        }
        return (error as? LocalizedError)?.errorDescription ?? "无法播放当前视频源"
    }

}
