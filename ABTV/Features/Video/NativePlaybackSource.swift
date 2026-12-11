import AVFoundation
import OSLog
import VideoToolbox

@MainActor
enum NativePlaybackSource {
    private static let log = Logger(subsystem: "com.abtv.appletv", category: "PlaybackSource")
    enum SourceError: LocalizedError {
        case unavailable, missingTracks, protectedContent

        var errorDescription: String? {
            switch self {
            case .unavailable: return "当前视频没有可在 Apple TV 上播放的视频源"
            case .missingTracks: return "当前视频缺少可播放的画面或音轨"
            case .protectedContent: return "此视频需要支持其版权保护方式的播放器"
            }
        }
    }

    static func item(for response: TVPlayURLResponse, quality: Int) async throws -> AVPlayerItem {
        guard !response.requiresDRM else { throw SourceError.protectedContent }
        var loaders: [CDNMediaLoader] = []
        func source(_ url: URL, mime: String, backups: [String] = []) -> AVURLAsset {
            guard let origin = response.sourceURL else { return mediaAsset(url, mime: mime) }
            let loader = CDNMediaLoader(url: url, backups: backups.compactMap(URL.init(string:)), source: origin, mime: mime)
            loaders.append(loader)
            return loader.asset()
        }
        func retainLoaders(_ item: AVPlayerItem) -> AVPlayerItem {
            if !loaders.isEmpty {
                objc_setAssociatedObject(item, &loaderKey, loaders, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            }
            return item
        }
        if let pair = tracks(response, quality: quality),
           let videoURL = pair.video.preferredURL.flatMap(URL.init(string:)),
           let audioURL = pair.audio.preferredURL.flatMap(URL.init(string:)) {
            Self.log.notice("selected DASH qn=\(pair.video.id) video=\(pair.video.codecs ?? "?") audio=\(pair.audio.codecs ?? "?") \(pair.video.width ?? 0)x\(pair.video.height ?? 0)")
            // Short tracks can use the native audio tap for gain above unity.
            let bytes = Double(response.dash?.duration ?? 0) * (Double(pair.video.bandwidth ?? 0) + Double(pair.audio.bandwidth ?? 0)) / 8
            let prefersMix = (response.volume?.linearGain ?? 1) > 1 && bytes > 0 && bytes < 8 * 1024 * 1024
            let isH264OnSimulator: Bool
            #if targetEnvironment(simulator)
            let family = pair.video.codecs?.split(separator: ".").first?.lowercased()
            isH264OnSimulator = (family == "avc1" || family == "avc3")
            #else
            isH264OnSimulator = false
            #endif
            if !prefersMix, !isH264OnSimulator, let origin = response.sourceURL,
               let indexed = try? await IndexedPlaybackSource.item(video: pair.video, audio: pair.audio, origin: origin) {
                return indexed
            }
            try Task.checkCancellation()
            let video = source(videoURL, mime: "video/mp4", backups: pair.video.backupUrl ?? [])
            let audio = source(audioURL, mime: "audio/mp4", backups: pair.audio.backupUrl ?? [])
            return try await retainLoaders(paired(video: video, audio: audio))
        }
        guard let segments = response.durl, !segments.isEmpty else {
            throw response.dash == nil ? SourceError.unavailable : SourceError.missingTracks
        }
        var ordered = segments
        if ordered.allSatisfy({ $0.order != nil }) { ordered.sort { ($0.order ?? 0) < ($1.order ?? 0) } }
        let assets = try ordered.map { segment in
            guard let url = URL(string: segment.url), url.scheme == "https", url.host != nil,
                  url.user == nil, url.password == nil else { throw SourceError.unavailable }
            return source(url, mime: "video/mp4", backups: segment.backupUrl ?? [])
        }
        return try await retainLoaders(progressive(assets))
    }

    private static var loaderKey: UInt8 = 0

    static func tracks(_ response: TVPlayURLResponse, quality: Int) -> (video: TVPlayURLResponse.DashStream, audio: TVPlayURLResponse.DashStream)? {
        response.dash?.selection(quality: quality, supportedVideoCodecs: supportedVideoCodecs,
                                 supportedAudioCodecs: ["mp4a", "ec-3", "ac-3"],
                                 allowVideoStream: isPlayableVideoStream)
    }

    static func isPlayableVideoStream(_ stream: TVPlayURLResponse.DashStream) -> Bool {
        guard let codecs = stream.codecs, !codecs.isEmpty else { return true }
        let lower = codecs.lowercased()
        #if targetEnvironment(simulator)
        // Simulator VideoToolbox/Metal pipeline renders 10-bit HEVC (profile 2) and Dolby Vision as green macroblocks.
        if lower.hasPrefix("hev1.2.") || lower.hasPrefix("hvc1.2.") || lower.hasPrefix("dvh") {
            return false
        }
        #endif
        return AVURLAsset.isPlayableExtendedMIMEType("video/mp4; codecs=\"\(codecs)\"")
    }

    private static func mediaAsset(_ url: URL, mime: String? = nil) -> AVURLAsset {
        var options: [String: Any] = [AVURLAssetHTTPUserAgentKey: BiliWebCatalog.userAgent]
        if let mime { options[AVURLAssetOverrideMIMETypeKey] = mime }
        return AVURLAsset(url: url, options: options)
    }

    private static var supportedVideoCodecs: [String] {
        #if targetEnvironment(simulator)
        if AVURLAsset.isPlayableExtendedMIMEType("video/mp4; codecs=\"hvc1.1.6.L120.90\"") {
            return ["hvc1", "hev1", "avc1", "avc3"]
        }
        return ["avc1", "avc3"]
        #else
        var codecs = ["avc1", "avc3"]
        if VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC) { codecs.append(contentsOf: ["hvc1", "hev1"]) }
        if VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1) { codecs.append("av01") }
        return codecs
        #endif
    }

    static func progressive(_ assets: [AVURLAsset]) async throws -> AVPlayerItem {
        guard let first = assets.first else { throw SourceError.unavailable }
        if assets.count == 1 { return AVPlayerItem(asset: first) }
        let composition = AVMutableComposition()
        var start = CMTime.zero
        for asset in assets {
            try Task.checkCancellation()
            guard try await !asset.load(.hasProtectedContent) else { throw SourceError.protectedContent }
            let duration = try await asset.load(.duration)
            guard duration.isNumeric, duration > .zero else { throw SourceError.unavailable }
            try await composition.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: asset, at: start)
            start = start + duration
        }
        return AVPlayerItem(asset: composition)
    }

    static func paired(video: AVURLAsset, audio: AVURLAsset) async throws -> AVPlayerItem {
        async let picture = track(in: video, type: .video)
        async let sound = track(in: audio, type: .audio)
        let (videoSource, audioSource) = try await (picture, sound)
        try Task.checkCancellation()
        let overlap = CMTimeRangeGetIntersection(videoSource.range, otherRange: audioSource.range)
        guard overlap.duration.isNumeric, overlap.duration > .zero else { throw SourceError.missingTracks }
        let origin = CMTimeMinimum(videoSource.range.start, audioSource.range.start)
        let composition = AVMutableComposition()
        guard let videoTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let audioTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw SourceError.missingTracks
        }
        try videoTrack.insertTimeRange(videoSource.range, of: videoSource.track, at: videoSource.range.start - origin)
        try audioTrack.insertTimeRange(audioSource.range, of: audioSource.track, at: audioSource.range.start - origin)
        videoTrack.preferredTransform = try await videoSource.track.load(.preferredTransform)
        return AVPlayerItem(asset: composition)
    }

    private static func track(in asset: AVURLAsset, type: AVMediaType) async throws -> (track: AVAssetTrack, range: CMTimeRange) {
        try await withTaskCancellationHandler {
            try await loadTrack(in: asset, type: type)
        } onCancel: {
            asset.cancelLoading()
        }
    }

    private static func loadTrack(in asset: AVURLAsset, type: AVMediaType) async throws -> (track: AVAssetTrack, range: CMTimeRange) {
        guard let track = try await asset.loadTracks(withMediaType: type).first else { throw SourceError.missingTracks }
        guard try await !asset.load(.hasProtectedContent) else { throw SourceError.protectedContent }
        guard try await track.load(.isPlayable) else { throw SourceError.missingTracks }
        let range = try await track.load(.timeRange)
        guard range.start.isNumeric, range.duration.isNumeric, range.duration > .zero else {
            throw SourceError.missingTracks
        }
        return (track, range)
    }
}


extension AVPlayerLayer {
    func attachVideo(_ newPlayer: AVPlayer) {
        guard player !== newPlayer else { return }
        #if targetEnvironment(simulator)
        pixelBufferAttributes = newPlayer.currentItem?.videoComposition == nil ? nil :
            [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        #endif
        player = newPlayer
    }
}
