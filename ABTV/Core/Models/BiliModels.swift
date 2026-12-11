import Foundation

// MARK: - Unified Video Card (used across Home, Popular, Search, Dynamic, History, Favorites)

struct CardCornerMark: Decodable {
    let title: String?
    let text: String?
    let link: String?

    var imageURL: String? {
        let url = normalizeImageURL(link)
        guard !url.isEmpty, URL(string: url)?.pathExtension.lowercased() != "json" else { return nil }
        return url
    }
}

struct FeedRowInfo: Hashable {
    struct Tag: Hashable {
        var text: String
        var textColor: String?
        var borderColor: String?
        var isFeedLabel = false
    }

    struct SeasonLink: Hashable {
        let id: Int64
        let text: String
    }

    struct UploaderLink: Identifiable, Hashable {
        let id: Int64
        let text: String
        let iconURL: String
        var startAid: Int64? = nil
        var fromUpperSpace = false
    }

    struct ChaseLink: Hashable {
        let id: Int64
        let text: String
        let followedText: String
        let isFollowed: Bool
    }

    struct ChannelLink: Hashable {
        let id: Int64
        let text: String
    }

    let uploaderLink: UploaderLink?
    let seasonLink: SeasonLink?
    var chaseLink: ChaseLink? = nil
    var channelLink: ChannelLink? = nil
    let caption: String
    let iconURL: String
    let tag: Tag?
    let hasPreview: Bool
    let collectionCovers: [String]
    let usesCompactTitle: Bool
}

struct VideoCardItem: Identifiable, Hashable {
    let id: String
    let aid: Int64
    let bvid: String
    let cid: Int64
    let title: String
    let coverURL: String
    var authorName: String
    let authorFace: String
    let durationText: String
    let durationSeconds: Int
    let viewCountText: String
    let danmakuCountText: String
    let badgeText: String?
    let seasonId: Int64?
    let epId: Int64?
    let idx: Int64?
    var sectionTitle: String? = nil
    var subtitle: String? = nil
    var cornerMarkURL: String? = nil
    var publishedDateText: String? = nil
    var playerListSubtitle: String? = nil

    var workCardTime: String {
        playerListSubtitle?.nilIfBlankForWorkCard ?? publishedDateText?.nilIfBlankForWorkCard ?? (durationSeconds > 0 ? durationText : "")
    }
    var allowsFeedLike: Bool? = nil
    var previewFrameURL: String? = nil
    var portraitBackdropURL: URL? = nil
    var watchHistory: WatchHistory? = nil
    var hoverTitle: String? = nil
    var hoverSubtitle: String? = nil
    var uploaderID: Int64? = nil
    var feedRow: FeedRowInfo? = nil
    var feedClips: [FeedClip] = []

    struct FeedClip: Hashable {
        let page: UGCVideoDetail.VideoPage
        let seasonID: Int64?
        let backdrop: URL?
        let frame: String?
        let requiresLogin: Bool
    }

    func content(for clip: FeedClip) -> Self {
        let page = clip.page
        let sameUploader = page.aid != nil && page.aid == aid
        return Self(id: id, aid: page.aid ?? 0, bvid: sameUploader ? bvid : "", cid: page.cid,
                    title: page.part, coverURL: page.cover ?? coverURL,
                    authorName: sameUploader ? authorName : "", authorFace: sameUploader ? authorFace : "",
                    durationText: formatDuration(page.duration), durationSeconds: page.duration,
                    viewCountText: sameUploader ? viewCountText : "", danmakuCountText: "", badgeText: nil,
                    seasonId: clip.seasonID, epId: page.epId, idx: idx, allowsFeedLike: allowsFeedLike,
                    previewFrameURL: clip.frame, portraitBackdropURL: clip.backdrop,
                    uploaderID: sameUploader ? uploaderID : nil)
    }

    var linkedSeason: Self? {
        guard let link = feedRow?.seasonLink else { return nil }
        return Self(id: "season-\(link.id)", aid: 0, bvid: "", cid: 0, title: title, coverURL: coverURL,
                    authorName: "", authorFace: "", durationText: "", durationSeconds: 0,
                    viewCountText: "", danmakuCountText: "", badgeText: nil, seasonId: link.id, epId: nil, idx: nil)
    }

    func title(focused: Bool) -> String {
        guard focused, let hoverTitle, !hoverTitle.isEmpty else { return title }
        return hoverTitle
    }

    func subtitle(focused: Bool) -> String? {
        guard focused, let hoverSubtitle, !hoverSubtitle.isEmpty else { return subtitle }
        return hoverSubtitle
    }

    var isBangumi: Bool { (seasonId ?? 0) > 0 || (epId ?? 0) > 0 }
    var showsFeedLike: Bool { !isBangumi && aid > 0 && allowsFeedLike == true }
}

// MARK: - Home Feed (/x/tv/card/feed_v2)

struct TVFeedResponse: Decodable {
    let items: [TVFeedCard]?
    let hasMore: Bool?
}

struct TVFeedCard: Decodable {
    let idx: Int64?
    let cardType: String?
    let cardGoto: String?
    let param: String?
    let title: String?
    let cover: String?
    let uri: String?
    let badge: String?
    let coverLeftText1: String?
    let coverLeftText2: String?
    let coverRightText: String?
    let args: Args?
    let playerArgs: PlayerArgs?

    struct Args: Decodable {
        let upName: String?
        let upId: Int64?
        let aid: Int64?
        let rid: Int64?
        let rname: String?
    }

    struct PlayerArgs: Decodable {
        let aid: Int64?
        let cid: Int64?
        let duration: Int?
    }

    func toVideoCardItem() -> VideoCardItem? {
        let resolvedAid = playerArgs?.aid ?? args?.aid ?? Int64(param ?? "") ?? 0
        guard resolvedAid > 0 || !(title ?? "").isEmpty else { return nil }
        guard resolvedAid > 0 else { return nil }
        let resolvedCid = playerArgs?.cid ?? 0
        let dur = playerArgs?.duration ?? 0
        return VideoCardItem(
            id: "feed_\(resolvedAid)_\(idx ?? 0)",
            aid: resolvedAid,
            bvid: "",
            cid: resolvedCid,
            title: title ?? "",
            coverURL: normalizeImageURL(cover),
            authorName: args?.upName ?? args?.rname ?? "",
            authorFace: "",
            durationText: coverRightText ?? formatDuration(dur),
            durationSeconds: dur,
            viewCountText: coverLeftText1 ?? "",
            danmakuCountText: coverLeftText2 ?? "",
            badgeText: badge,
            seasonId: nil,
            epId: nil,
            idx: idx
        )
    }
}

// MARK: - Popular (/x/tv/popular/list)

struct TVPopularCard: Decodable {
    let aid: Int64?
    let bvid: String?
    let cid: Int64?
    let title: String?
    let pic: String?
    let cover: String?
    let duration: Int?
    let owner: Owner?
    let stat: Stat?
    let rcmdReason: RcmdReason?

    struct Owner: Decodable {
        let mid: Int64?
        let name: String?
        let face: String?
    }

    struct Stat: Decodable {
        let view: Int?
        let danmaku: Int?
        let like: Int?
    }

    struct RcmdReason: Decodable {
        let content: String?
    }

    func toVideoCardItem(index: Int) -> VideoCardItem? {
        guard let aid, aid > 0 else { return nil }
        let dur = duration ?? 0
        return VideoCardItem(
            id: "pop_\(aid)_\(index)",
            aid: aid,
            bvid: bvid ?? "",
            cid: cid ?? 0,
            title: title ?? "",
            coverURL: normalizeImageURL(pic ?? cover),
            authorName: owner?.name ?? "",
            authorFace: normalizeImageURL(owner?.face),
            durationText: formatDuration(dur),
            durationSeconds: dur,
            viewCountText: formatCount(stat?.view),
            danmakuCountText: formatCount(stat?.danmaku),
            badgeText: rcmdReason?.content,
            seasonId: nil,
            epId: nil,
            idx: nil
        )
    }
}

// MARK: - Dynamic (/x/tv/dynamic/v2/all)

struct TVDynamicResponse: Decodable {
    let items: [TVDynamicItem]?
    let hasMore: Bool?
    let offset: Int64?
}

struct TVDynamicItem: Decodable {
    let aid: Int64?
    let cid: Int64?
    let title: String?
    let cover: String?
    let pic: String?
    let duration: Int?
    let uname: String?
    let face: String?
    let play: Int?
    let danmaku: Int?

    func toVideoCardItem(index: Int) -> VideoCardItem? {
        guard let aid, aid > 0 else { return nil }
        let dur = duration ?? 0
        return VideoCardItem(
            id: "dyn_\(aid)_\(index)",
            aid: aid,
            bvid: "",
            cid: cid ?? 0,
            title: title ?? "",
            coverURL: normalizeImageURL(cover ?? pic),
            authorName: uname ?? "",
            authorFace: normalizeImageURL(face),
            durationText: formatDuration(dur),
            durationSeconds: dur,
            viewCountText: formatCount(play),
            danmakuCountText: formatCount(danmaku),
            badgeText: nil,
            seasonId: nil,
            epId: nil,
            idx: nil
        )
    }
}

// MARK: - Search (/x/tv/search/v2 & /x/tv/search/hot)

struct TVHotSearchItem: Decodable, Identifiable, Hashable {
    var id: String { keyword ?? showName ?? UUID().uuidString }
    let keyword: String?
    let showName: String?
    let title: String?
    let icon: String?

    var displayTitle: String { showName ?? keyword ?? title ?? "" }
}

struct TVSearchResponse: Decodable {
    let items: [TVSearchItem]?
    let pages: Int?
    let total: Int?
}

struct TVSearchItem: Decodable {
    let aid: Int64?
    let param: String?
    let title: String?
    let cover: String?
    let author: String?
    let duration: String?
    let play: Int?
    let danmaku: Int?
    let cardType: String?
    let goto: String?
    let seasonId: Int64?
    let badge: String?

    func toVideoCardItem(index: Int) -> VideoCardItem? {
        let resolvedAid = aid ?? Int64(param ?? "") ?? 0
        guard resolvedAid > 0 else { return nil }
        let cleanTitle = (title ?? "")
            .replacingOccurrences(of: "<em class=\"keyword\">", with: "")
            .replacingOccurrences(of: "</em>", with: "")
        return VideoCardItem(
            id: "search_\(resolvedAid)_\(index)",
            aid: resolvedAid,
            bvid: "",
            cid: 0,
            title: cleanTitle,
            coverURL: normalizeImageURL(cover),
            authorName: author ?? "",
            authorFace: "",
            durationText: duration ?? "",
            durationSeconds: 0,
            viewCountText: formatCount(play),
            danmakuCountText: formatCount(danmaku),
            badgeText: badge,
            seasonId: seasonId,
            epId: nil,
            idx: nil
        )
    }
}

// MARK: - UGC Video Detail (/x/tv/ugc/view)

struct UGCVideoDetail: Decodable {
    let aid: Int64
    let bvid: String?
    let cid: Int64?
    let title: String
    let desc: String?
    let pic: String?
    let duration: Int?
    let pubdate: Int?
    let owner: Owner?
    let stat: Stat?
    let pages: [VideoPage]?
    let relates: [RelateVideo]?
    let reqUser: ReqUser?

    struct Owner: Decodable {
        let mid: Int64
        let name: String
        let face: String?
    }

    struct Stat: Decodable {
        let view: Int?
        let danmaku: Int?
        let reply: Int?
        let favorite: Int?
        let coin: Int?
        let share: Int?
        let like: Int?
    }

    struct VideoPage: Decodable, Identifiable, Hashable {
        enum PlaybackID: Hashable {
            case episode(Int64), cid(Int64)
        }

        var id: Int64 { cid }
        var playbackID: PlaybackID {
            if let epId, epId > 0 { return .episode(epId) }
            return .cid(cid)
        }
        let cid: Int64
        let page: Int
        let part: String
        let duration: Int
        var epId: Int64? = nil
        var aid: Int64? = nil
        var badge: String? = nil
        var cover: String? = nil
        var episodeTitle: String? = nil
        var episodeLongTitle: String? = nil
        var seasonType: Int? = nil
    }

    struct RelateVideo: Decodable {
        let aid: Int64?
        let cid: Int64?
        let title: String?
        let pic: String?
        let duration: Int?
        let pubdate: Int64?
        let owner: Owner?
        let stat: Stat?

        func toVideoCardItem(index: Int) -> VideoCardItem? {
            guard let aid, aid > 0 else { return nil }
            let dur = duration ?? 0
            return VideoCardItem(
                id: "rel_\(aid)_\(index)",
                aid: aid,
                bvid: "",
                cid: cid ?? 0,
                title: title ?? "",
                coverURL: normalizeImageURL(pic),
                authorName: owner?.name ?? "",
                authorFace: normalizeImageURL(owner?.face),
                durationText: formatDuration(dur),
                durationSeconds: dur,
                viewCountText: formatCount(stat?.view),
                danmakuCountText: formatCount(stat?.danmaku),
                badgeText: nil,
                seasonId: nil,
                epId: nil,
                idx: nil,
                publishedDateText: pubdate.flatMap { timestamp -> String? in
                    guard timestamp > 0 else { return nil }
                    let updated = Date(timeIntervalSince1970: TimeInterval(timestamp))
                    let zone = TimeZone(secondsFromGMT: 8 * 3600) ?? .current
                    var calendar = Calendar(identifier: .gregorian)
                    calendar.timeZone = zone
                    let date = updated.formatted(Date.ISO8601FormatStyle(timeZone: zone)
                        .year().month().day().dateSeparator(.dash))
                    return (calendar.isDate(updated, equalTo: .now, toGranularity: .year)
                            ? String(date.dropFirst(5)) : date) + " 更新"
                }
            )
        }
    }

    struct ReqUser: Decodable {
        let attention: Int?
        let favorite: Int?
        let like: Int?
        let coin: Int?
    }
}

// MARK: - PlayURL (/x/tv/playurl)

struct PlaybackFlag: Decodable {
    let enabled: Bool
    init(from decoder: Decoder) throws {
        let field = try decoder.singleValueContainer()
        if let value = try? field.decode(Bool.self) {
            enabled = value
        } else if let string = try? field.decode(String.self), let value = Int(string) {
            enabled = value != 0
        } else {
            enabled = try field.decode(Int.self) != 0
        }
    }
}

struct TVPlayURLResponse: Decodable {
    var volume: PlaybackLoudness? = nil
    var sourceURL: URL? = nil
    var isPreview: Int? = nil
    var isDrm: PlaybackFlag? = nil
    var drmTechType: Int? = nil
    var supportFormats: [SupportedFormat]? = nil
    let quality: Int?
    let format: String?
    let timelength: Int?
    let acceptDescription: [String]?
    let acceptQuality: [Int]?
    let durl: [DurlItem]?
    let dash: DashInfo?

    struct SupportedFormat: Decodable {
        let quality: Int
        let newDescription: String?
        let displayDesc: String?
        let codecs: [String]?
    }

    var requiresDRM: Bool { isDrm?.enabled == true || (drmTechType ?? 0) > 0 }

    struct DurlItem: Decodable {
        let order: Int?
        let length: Int?
        let size: Int?
        let url: String
        let backupUrl: [String]?
    }

    struct DashInfo: Decodable {
        let duration: Int?
        let minBufferTime: Double?
        let video: [DashStream]?
        let audio: [DashStream]?
        var dolby: Dolby? = nil
        var flac: FLAC? = nil
        struct Dolby: Decodable { let audio: [DashStream]? }
        struct FLAC: Decodable { let audio: DashStream? }
    }

    struct DashStream: Decodable {
        let id: Int
        let baseUrl: String?
        let backupUrl: [String]?
        let bandwidth: Int?
        let mimeType: String?
        let codecs: String?
        let width: Int?
        let height: Int?
        let frameRate: String?
        let codecid: Int?
        let segmentBase: SegmentBase?
        let audioId: Int?
        let requiresDRM: Bool

        private enum CodingKeys: String, CodingKey {
            case id, baseUrl, backupUrl, bandwidth, mimeType, codecs, width, height, frameRate, codecid
            case segmentBase, legacySegmentBase = "SegmentBase", audioId, bilidrmUri, widevinePssh
        }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            id = try fields.decode(Int.self, forKey: .id)
            baseUrl = try fields.decodeIfPresent(String.self, forKey: .baseUrl)
            backupUrl = try fields.decodeIfPresent([String].self, forKey: .backupUrl)
            bandwidth = try fields.decodeIfPresent(Int.self, forKey: .bandwidth)
            mimeType = try fields.decodeIfPresent(String.self, forKey: .mimeType)
            codecs = try fields.decodeIfPresent(String.self, forKey: .codecs)
            width = try fields.decodeIfPresent(Int.self, forKey: .width)
            height = try fields.decodeIfPresent(Int.self, forKey: .height)
            if let text = try? fields.decode(String.self, forKey: .frameRate) {
                frameRate = text
            } else {
                frameRate = try fields.decodeIfPresent(Double.self, forKey: .frameRate).map { String($0) }
            }
            codecid = try fields.decodeIfPresent(Int.self, forKey: .codecid)
            segmentBase = try fields.decodeIfPresent(SegmentBase.self, forKey: .segmentBase)
                ?? fields.decodeIfPresent(SegmentBase.self, forKey: .legacySegmentBase)
            audioId = try fields.decodeIfPresent(Int.self, forKey: .audioId)
            let drmURI = try fields.decodeIfPresent(String.self, forKey: .bilidrmUri)
            let pssh = try fields.decodeIfPresent(String.self, forKey: .widevinePssh)
            requiresDRM = drmURI?.isEmpty == false || pssh?.isEmpty == false
        }

        struct SegmentBase: Decodable {
            let initialization: String?
            let indexRange: String?

            private enum CodingKeys: String, CodingKey {
                case initialization, legacyInitialization = "Initialization", indexRange
            }

            init(from decoder: Decoder) throws {
                let fields = try decoder.container(keyedBy: CodingKeys.self)
                initialization = try fields.decodeIfPresent(String.self, forKey: .initialization)
                    ?? fields.decodeIfPresent(String.self, forKey: .legacyInitialization)
                indexRange = try fields.decodeIfPresent(String.self, forKey: .indexRange)
            }
        }

        var preferredURL: String? {
            guard !requiresDRM else { return nil }
            return ([baseUrl].compactMap { $0 } + (backupUrl ?? [])).first { address in
                guard let url = URL(string: address), url.scheme?.lowercased() == "https",
                      url.host?.isEmpty == false, url.user == nil, url.password == nil else { return false }
                return true
            }
        }
    }
}

extension TVPlayURLResponse.DashInfo {
    typealias Stream = TVPlayURLResponse.DashStream

    func selection(quality: Int, supportedVideoCodecs: [String], supportedAudioCodecs: [String],
                   allowVideoStream: (Stream) -> Bool = { _ in true })
        -> (video: Stream, audio: Stream)? {
        let audioStreams = (audio ?? []) + (dolby?.audio ?? []) + [flac?.audio].compactMap { $0 }
        let audioChoices = sortedStreams(audioStreams, media: "audio", codecs: supportedAudioCodecs)
        let videoChoices = sortedStreams(video ?? [], media: "video", codecs: supportedVideoCodecs, allowStream: allowVideoStream)
        let pairs = videoChoices.compactMap { video -> (video: Stream, audio: Stream)? in
            let audio = audioChoices.first { candidate in
                guard let id = video.audioId, id > 0 else { return true }
                return candidate.id == id
            }
            return audio.map { (video, $0) }
        }
        let levels = pairs.map { $0.video.id }
        let selected = levels.filter { $0 <= quality }.max() ?? levels.min()
        return pairs.first { $0.video.id == selected }
    }

    private func sortedStreams(_ streams: [Stream], media: String, codecs: [String],
                               allowStream: (Stream) -> Bool = { _ in true }) -> [Stream] {
        let preferences = codecs.map { $0.lowercased() }
        let candidates = streams.compactMap { stream -> (stream: Stream, rank: Int)? in
            guard stream.id > 0, stream.preferredURL != nil,
                  stream.mimeType?.lowercased() == "\(media)/mp4",
                  allowStream(stream),
                  let family = stream.codecs?.split(separator: ".").first?.lowercased(),
                  let rank = preferences.firstIndex(of: family) else { return nil }
            return (stream, rank)
        }
        return candidates.sorted { left, right in
            if left.rank != right.rank { return left.rank < right.rank }
            return (left.stream.bandwidth ?? 0) > (right.stream.bandwidth ?? 0)
        }.map(\.stream)
    }
}

// MARK: - History / Favorites / Watch Later

struct WatchHistory: Hashable {
    let progress: Int
    let pageNumber: Int?

    enum Position: Equatable {
        case beginning, resume(Int), completed
    }

    func position(duration: Int) -> Position {
        if progress < 0 { return .completed }
        guard progress > 0 else { return .beginning }
        if duration > 0, duration - progress <= 5 { return .completed }
        return .resume(progress)
    }
}

struct HistoryListResponse: Decodable {
    let list: [HistoryItem]?
}

struct HistoryItem: Decodable {
    let title: String?
    let cover: String?
    let covers: [String]?
    let authorName: String?
    let authorFace: String?
    let duration: Int?
    let progress: Int?
    let history: HistoryMeta?

    struct HistoryMeta: Decodable {
        let oid: Int64?
        let cid: Int64?
        let epid: Int64?
        let page: Int?
        let bvid: String?
        let business: String?
    }

    func toVideoCardItem(index: Int) -> VideoCardItem? {
        guard let history else { return nil }
        let aid: Int64
        let episode: Int64?
        switch history.business {
        case "archive", nil:
            guard let oid = history.oid, oid > 0 else { return nil }
            aid = oid
            episode = nil
        case "pgc":
            guard let epid = history.epid, epid > 0 else { return nil }
            aid = 0
            episode = epid
        default:
            return nil
        }
        let dur = duration ?? 0
        let record = WatchHistory(progress: progress ?? 0, pageNumber: history.page)
        let progressText: String
        switch record.position(duration: dur) {
        case .beginning: progressText = ""
        case .completed: progressText = "已看完"
        case .resume(let seconds): progressText = "已看 \(formatDuration(seconds))"
        }
        let identity = episode.map { "ep\($0)" } ?? String(aid)
        let subtitle = [authorName, progressText].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return VideoCardItem(
            id: "hist_\(identity)_\(index)",
            aid: aid,
            bvid: history.bvid ?? "",
            cid: history.cid ?? 0,
            title: title ?? "",
            coverURL: normalizeImageURL(cover ?? covers?.first),
            authorName: authorName ?? "",
            authorFace: normalizeImageURL(authorFace),
            durationText: formatDuration(dur),
            durationSeconds: dur,
            viewCountText: progressText,
            danmakuCountText: "",
            badgeText: nil,
            seasonId: nil,
            epId: episode,
            idx: nil,
            subtitle: subtitle,
            watchHistory: record
        )
    }
}

struct FavoriteFolder: Decodable, Identifiable, Hashable {
    var id: Int64 { mediaId ?? fid ?? 0 }
    let fid: Int64?
    let mediaId: Int64?
    let title: String?
    let name: String?
    let mediaCount: Int?

    var displayName: String { title ?? name ?? "默认收藏夹" }
}

struct FavoriteContentResponse: Decodable {
    let list: [FavoriteMediaItem]?
    let medias: [FavoriteMediaItem]?
    let hasMore: Bool?

    var items: [FavoriteMediaItem] { list ?? medias ?? [] }
}

struct FavoriteMediaItem: Decodable {
    let id: Int64?
    let aid: Int64?
    let bvid: String?
    let title: String?
    let cover: String?
    let pic: String?
    let duration: Int?
    let upper: Upper?

    struct Upper: Decodable {
        let name: String?
        let face: String?
    }

    func toVideoCardItem(index: Int) -> VideoCardItem? {
        let resolvedAid = aid ?? id ?? 0
        guard resolvedAid > 0 else { return nil }
        let dur = duration ?? 0
        return VideoCardItem(
            id: "fav_\(resolvedAid)_\(index)",
            aid: resolvedAid,
            bvid: bvid ?? "",
            cid: 0,
            title: title ?? "",
            coverURL: normalizeImageURL(cover ?? pic),
            authorName: upper?.name ?? "",
            authorFace: normalizeImageURL(upper?.face),
            durationText: formatDuration(dur),
            durationSeconds: dur,
            viewCountText: "",
            danmakuCountText: "",
            badgeText: nil,
            seasonId: nil,
            epId: nil,
            idx: nil
        )
    }
}

struct WatchLaterResponse: Decodable {
    let list: [TVPopularCard]?
    let count: Int?
}

// MARK: - Formatting Helpers

func formatDuration(_ seconds: Int) -> String {
    guard seconds > 0 else { return "" }
    let h = seconds / 3600
    let m = (seconds % 3600) / 60
    let s = seconds % 60
    if h > 0 {
        return String(format: "%d:%02d:%02d", h, m, s)
    }
    return String(format: "%02d:%02d", m, s)
}

func formatCount(_ count: Int?) -> String {
    guard let count, count >= 0 else { return "" }
    if count >= 100_000_000 {
        return String(format: "%.1f亿", Double(count) / 100_000_000.0)
    }
    if count >= 10_000 {
        return String(format: "%.1f万", Double(count) / 10_000.0)
    }
    return "\(count)"
}

extension String {
    var nilIfBlankForWorkCard: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
