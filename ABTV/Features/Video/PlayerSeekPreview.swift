import AVFoundation
import Darwin
import ImageIO
import SwiftUI

struct VideoShotIndex: Decodable {
    let imgXLen: Int
    let imgYLen: Int
    let imgXSize: Int
    let imgYSize: Int
    let image: [String]
    var index: [Int]?
    let pvdata: String?

    struct Tile {
        let url: URL
        let rect: CGRect
    }

    static func timestamps(in data: Data) -> [Int] {
        guard data.count >= 4, data.count.isMultiple(of: 2) else { return [] }
        // The first UInt16 in pvdata is a header, regardless of its value.
        return stride(from: 2, to: data.count, by: 2).map { offset in
            let i = data.startIndex + offset
            return Int(data[i]) << 8 | Int(data[i + 1])
        }
    }

    func tile(at seconds: Int) -> Tile? {
        guard (1...100).contains(imgXLen), (1...100).contains(imgYLen),
              (1...4096).contains(imgXSize), (1...4096).contains(imgYSize),
              let index, !index.isEmpty else { return nil }
        var low = 0, high = index.count
        while low < high {
            let mid = low + (high - low) / 2
            if index[mid] <= seconds { low = mid + 1 } else { high = mid }
        }
        let frame = max(0, low - 1)
        let capacity = imgXLen * imgYLen
        let sheet = frame / capacity
        guard image.indices.contains(sheet), let url = URL(string: normalizeImageURL(image[sheet])),
              url.scheme == "https", url.host != nil, url.user == nil, url.password == nil else { return nil }
        let cell = frame % capacity
        return Tile(url: url, rect: CGRect(x: (cell % imgXLen) * imgXSize, y: (cell / imgXLen) * imgYSize,
                                          width: imgXSize, height: imgYSize))
    }
}

extension VideoShotIndex {
    private enum CodingKeys: CodingKey {
        case imgXLen, imgYLen, imgXSize, imgYSize, image, index, pvdata
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        imgXLen = try fields.decode(Int.self, forKey: .imgXLen)
        imgYLen = try fields.decode(Int.self, forKey: .imgYLen)
        imgXSize = try fields.decode(Int.self, forKey: .imgXSize)
        imgYSize = try fields.decode(Int.self, forKey: .imgYSize)
        image = try fields.decodeIfPresent([String].self, forKey: .image) ?? []
        pvdata = try fields.decodeIfPresent(String.self, forKey: .pvdata)
        var times = try fields.decodeIfPresent([Int].self, forKey: .index)
        // The web endpoint may return the binary header inline before the zero-time frame.
        if let values = times, values.count > 1, values[1] == 0 { times = Array(values.dropFirst()) }
        index = times
    }
}

struct TVSeekConfiguration: Decodable {
    private struct Option: Decodable {
        let durationFrom: Int?
        let durationTo: Int?
        let interval: Int?
    }

    private let delayMs: Int?
    private let options: [Option]?

    var commitDelay: Duration {
        let milliseconds = delayMs.flatMap { (0...Int(Int32.max)).contains($0) ? $0 : nil } ?? 500
        return .milliseconds(milliseconds)
    }

    func step(for duration: Int) -> Int {
        for option in options ?? [] {
            guard let from = option.durationFrom, let to = option.durationTo, let step = option.interval,
                  from >= 0, (1...Int(Int32.max)).contains(step),
                  from <= duration, to == -1 || duration < to else { continue }
            return step
        }
        return 10
    }

    static func load(aid: Int64, cid: Int64, episode: Int64?, season: Int64?) async throws -> Self? {
        struct Extra: Decodable { let seekIntervalCfg: TVSeekConfiguration? }
        let extra: Extra = try await BiliWebCatalog.get("/x/tv/playurl/extra", [
            "aid": String(aid), "cid": String(cid), "epid": String(episode ?? 0), "season_id": String(season ?? 0),
            "type": (episode ?? 0) > 0 || (season ?? 0) > 0 ? "pgc" : "ugc", "build": BiliChannel.layoutBuild
        ])
        return extra.seekIntervalCfg
    }
}

@MainActor @Observable
final class PlayerSeekSession {
    private(set) var target: Int?
    private(set) var pendingTarget: Int?
    var holding: Bool { holdDirection != nil }
    var configuration: TVSeekConfiguration?

    private var holdDirection: Int?
    private var seekInFlight = false
    private var revision = 0
    private var staged: (seconds: Int, player: AVPlayer, item: AVPlayerItem)?
    private var autoCommit: Task<Void, Never>?
    private var repeating: Task<Void, Never>?

    func step(_ direction: Int, player: AVPlayer) {
        guard direction == -1 || direction == 1, !holding, let bounds = bounds(of: player) else { return }
        let interval = configuration?.step(for: bounds.duration) ?? 10
        let position = min(bounds.duration, max(0, (target ?? pendingTarget ?? bounds.current) + interval * direction))
        stage(position, player: player)
    }

    func hold(_ direction: Int, player: AVPlayer) {
        guard direction == -1 || direction == 1, !holding, let bounds = bounds(of: player) else { return }
        autoCommit?.cancel()
        holdDirection = direction
        let base = target ?? pendingTarget ?? bounds.current
        let interval = configuration?.step(for: bounds.duration) ?? 10
        var cursor = min(bounds.duration, max(0, base + interval * direction))
        target = cursor
        repeating = Task {
            var intervalStart = ContinuousClock.now
            var stride = 1
            var increment = 1
            let limit = direction > 0 ? bounds.duration : 0
            while cursor != limit, !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                let now = ContinuousClock.now
                let elapsed = now - intervalStart
                if elapsed >= .milliseconds(500) {
                    stride = min(60, stride + increment)
                    increment = min(60, increment + 1)
                    intervalStart = now
                }
                let repetitions = Int(elapsed.components.seconds) + 1
                cursor = min(bounds.duration, max(0, cursor + direction * stride * repetitions))
                target = cursor
            }
        }
    }

    func finishHold(_ direction: Int, player: AVPlayer) {
        guard holdDirection == direction, let target else { return }
        repeating?.cancel()
        holdDirection = nil
        stage(target, player: player)
    }

    func cancelHold(_ direction: Int) {
        guard holdDirection == direction else { return }
        repeating?.cancel()
        holdDirection = nil
        _ = closePreview()
    }

    func closePreview() -> Bool {
        guard !holding, target != nil else { return false }
        autoCommit?.cancel()
        target = nil
        if let staged {
            self.staged = nil
            if staged.player.currentItem === staged.item {
                pendingTarget = staged.seconds
                if !seekInFlight { seekToLatestTarget(staged.player) }
            }
        }
        return true
    }

    func reset() {
        revision += 1
        autoCommit?.cancel()
        repeating?.cancel()
        staged = nil
        pendingTarget = nil
        seekInFlight = false
        target = nil
        holdDirection = nil
    }

    private func bounds(of player: AVPlayer) -> (current: Int, duration: Int)? {
        let head = player.currentTime().seconds
        guard head.isFinite, head >= 0, let length = player.currentItem?.duration.seconds,
              length.isFinite, length >= 1, length < Double(Int32.max) else { return nil }
        return (Int(min(head, length)), Int(length))
    }

    private func stage(_ seconds: Int, player: AVPlayer) {
        guard let item = player.currentItem else { return }
        autoCommit?.cancel()
        staged = (seconds, player, item)
        target = seconds
        let delay = configuration?.commitDelay ?? .seconds(3)
        autoCommit = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            _ = self?.closePreview()
        }
    }

    private func seekToLatestTarget(_ player: AVPlayer) {
        guard let seconds = pendingTarget, let item = player.currentItem, let bounds = bounds(of: player) else {
            pendingTarget = nil
            return
        }
        let destination = seconds == bounds.duration ? item.duration : CMTime(value: Int64(seconds), timescale: 1)
        if player.currentTime() == destination {
            pendingTarget = nil
            return
        }
        seekInFlight = true
        let generation = revision
        player.seek(to: destination, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak player, weak item] finished in
            Task { @MainActor in
                guard let self, let player, generation == self.revision else { return }
                guard let item, player.currentItem === item else { self.reset(); return }
                self.didSeek(to: seconds, finished: finished, player: player)
            }
        }
    }

    private func didSeek(to seconds: Int, finished: Bool, player: AVPlayer) {
        seekInFlight = false
        if pendingTarget != seconds {
            seekToLatestTarget(player)
            return
        }
        pendingTarget = nil
        if !finished, !holding, staged == nil { _ = closePreview() }
    }
}

@MainActor @Observable
final class PlayerSeekArtwork {
    struct Part: Hashable {
        let aid: Int64
        let cid: Int64
    }

    private(set) var index: VideoShotIndex?
    private(set) var sheet: (url: URL, image: CGImage)?
    private var currentPart: Part?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var requestedSheet: URL?
    @ObservationIgnored private let sheetData = NSCache<NSURL, NSData>()
    @ObservationIgnored private let fetchIndex: (Int64, Int64) async throws -> VideoShotIndex
    @ObservationIgnored private let fetchData: (URL) async throws -> Data

    init(fetchIndex: @escaping (Int64, Int64) async throws -> VideoShotIndex = PlayerSeekArtwork.videoShots,
         fetchData: @escaping (URL) async throws -> Data = PlayerSeekArtwork.data) {
        self.fetchIndex = fetchIndex
        self.fetchData = fetchData
        sheetData.countLimit = 3
        sheetData.totalCostLimit = 8 * 1024 * 1024
    }

    private nonisolated static func videoShots(aid: Int64, cid: Int64) async throws -> VideoShotIndex {
        let ids = ["aid": String(aid), "cid": String(cid)]
        var parameters = ids
        parameters["memory"] = String(os_proc_available_memory() / 1024 / 1024)
        parameters["batch_ext"] = ""
        parameters["resource_from"] = ""
        do {
            var tv: VideoShotIndex = try await BiliWebCatalog.get("/x/tv/video/shot", parameters)
            if !tv.image.isEmpty, tv.imgXLen > 0, tv.imgYLen > 0, tv.imgXSize > 0, tv.imgYSize > 0 {
                if tv.index?.isEmpty != false, let url = URL(string: normalizeImageURL(tv.pvdata)), url.scheme == "https" {
                    tv.index = VideoShotIndex.timestamps(in: try await data(from: url))
                }
                if tv.index?.isEmpty == false { return tv }
            }
        } catch let error as BiliWebCatalog.CatalogError {
            switch error {
            case .restricted, .loginRequired, .protectedStream: throw error
            case .notFound, .noStream: break
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // The web service also serves storyboards when the TV metadata or binary index is unavailable.
        }
        try Task.checkCancellation()
        return try await BiliWebCatalog.get("/x/player/videoshot", ["aid": String(aid), "cid": String(cid), "index": "1"])
    }

    func tile(at seconds: Int, for part: Part) -> VideoShotIndex.Tile? {
        currentPart == part ? index?.tile(at: seconds) : nil
    }

    func prepare(aid: Int64, cid: Int64) async {
        guard !Task.isCancelled else { return }
        let part = Part(aid: aid, cid: cid)
        guard currentPart != part || index == nil else { return }
        generation &+= 1
        let request = generation
        currentPart = part
        requestedSheet = nil
        index = nil
        sheet = nil
        sheetData.removeAllObjects()
        guard aid > 0, cid > 0 else { return }
        do {
            var info = try await fetchIndex(aid, cid)
            guard generation == request, !Task.isCancelled else { return }
            if info.index?.isEmpty != false, !info.image.isEmpty,
               let url = URL(string: normalizeImageURL(info.pvdata)), url.scheme == "https" {
                info.index = VideoShotIndex.timestamps(in: try await fetchData(url))
            }
            guard generation == request, !Task.isCancelled else { return }
            index = info
        } catch {}
    }

    func loadSheet(_ url: URL, for part: Part) async {
        guard currentPart == part, !Task.isCancelled else { return }
        requestedSheet = url
        guard sheet?.url != url else { return }
        let request = generation
        do {
            let key = url as NSURL
            let data: Data
            if let cached = sheetData.object(forKey: key) { data = cached as Data }
            else { data = try await fetchData(url) }
            guard generation == request, requestedSheet == url, !Task.isCancelled,
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return }
            sheetData.setObject(data as NSData, forKey: key, cost: data.count)
            sheet = (url, image)
        } catch {}
    }

    private nonisolated static func data(from url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpShouldHandleCookies = false
        request.timeoutInterval = 10
        request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        let (data, response) = try await URLSession.shared.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }
}

struct PlayerSeekPreview: View {
    let aid: Int64
    let cid: Int64
    let seconds: Int
    let duration: Double
    let width: CGFloat
    let cover: String
    let artwork: PlayerSeekArtwork

    var body: some View {
        let part = PlayerSeekArtwork.Part(aid: aid, cid: cid)
        let tile = artwork.tile(at: seconds, for: part)
        ZStack(alignment: .bottom) {
            SeekThumbnail(sheet: artwork.sheet?.url == tile?.url ? artwork.sheet?.image : nil,
                          rect: tile?.rect, cover: cover)
                .equatable()
                .frame(width: 320, height: 180)
                .accessibilityHidden(true)
            Text(seconds > 0 ? formatDuration(seconds) : "00:00")
                .font(.system(size: 28).monospacedDigit()).foregroundStyle(.white)
                .padding(.bottom, 15).frame(width: 320, height: 130, alignment: .bottom)
                .background(LinearGradient(colors: [.clear, .black.opacity(0.9)], startPoint: .top, endPoint: .bottom))
        }
        .frame(width: 320, height: 180, alignment: .bottom)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("跳转预览")
        .accessibilityValue(seconds > 0 ? formatDuration(seconds) : "00:00")
        .accessibilityIdentifier("player.seek.preview")
        .offset(x: max(0, min(width - 320, width * CGFloat(Double(seconds) / duration) - 160)), y: -250)
        .task(id: part) { await artwork.prepare(aid: aid, cid: cid) }
        .task(id: tile?.url) {
            if let url = tile?.url { await artwork.loadSheet(url, for: part) }
        }
        .allowsHitTesting(false)
    }
}

private struct SeekThumbnail: View, Equatable {
    let sheet: CGImage?
    let rect: CGRect?
    let cover: String

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.sheet === rhs.sheet && lhs.rect == rhs.rect && lhs.cover == rhs.cover
    }

    var body: some View {
        if let sheet, let rect, CGRect(x: 0, y: 0, width: sheet.width, height: sheet.height).contains(rect),
           let image = sheet.cropping(to: rect) {
            Image(decorative: image, scale: 1).resizable().scaledToFill()
        } else if !cover.isEmpty, let url = URL(string: normalizeImageURL(cover)) {
            AsyncImage(url: url) { phase in
                if let image = phase.image { image.resizable().scaledToFill() }
            }
        }
    }
}
