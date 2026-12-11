import Foundation

extension BiliWebCatalog {
    struct AutoplaySettings: Decodable {
        private let autoPlay: PlaybackFlag?
        private let lazyPlay: PlaybackFlag?
        private let autoNext: PlaybackFlag?
        private let defaultSound: PlaybackFlag?
        private let preLoadNum: Int?

        func nextPageOffset(count: Int) -> Int {
            let offset = preLoadNum ?? 0
            return (0..<count).contains(offset) ? offset : 1
        }

        var previewsOnFocus: Bool {
            if let lazyPlay { return !lazyPlay.enabled }
            return autoPlay?.enabled ?? true
        }
        var advancesAtEnd: Bool { autoNext?.enabled ?? true }
        var muted: Bool { defaultSound?.enabled == false }
    }

    struct AutoplayPage {
        let items: [VideoCardItem]
        let settings: AutoplaySettings?
        let nextPageOffset: Int
    }

    static func autoplayFeed(page: Int = 1, fresh: Bool = false) async throws -> AutoplayPage {
        struct Feed: Decodable {
            let items: [AutoplayEntry]?
            let conf: AutoplaySettings?
        }
        guard page > 0 else { return AutoplayPage(items: [], settings: nil, nextPageOffset: 0) }
        do {
            let feed: Feed = try await get("/x/tv/card/feed_v2", [
                "feed_id": "1", "mode": "1", "style_type": "0", "play_style": "1",
                "display_id": String(page), "first_load": page == 1 && !fresh ? "1" : "0", "fresh_type": fresh ? "1" : "0"
            ])
            if let entries = feed.items {
                let offset = feed.conf?.nextPageOffset(count: entries.count) ?? 1
                var items: [VideoCardItem] = []
                var visibleOffset = 0
                for (index, entry) in entries.enumerated() {
                    guard let card = entry.card else { continue }
                    if index < offset { visibleOffset += 1 }
                    items.append(card)
                }
                if !items.isEmpty {
                    return AutoplayPage(items: items, settings: feed.conf, nextPageOffset: visibleOffset)
                }
            }
        } catch {
            try Task.checkCancellation()
        }
        struct WebFeed: Decodable { let item: [HomeSlot] }
        let result: WebFeed = try await get("/x/web-interface/index/top/feed/rcmd", [
            "fresh_type": "3", "fresh_idx": String(page), "ps": "20"
        ])
        let items = result.item.compactMap(\.card)
        return AutoplayPage(items: items, settings: nil, nextPageOffset: max(0, items.count - 3))
    }

    static func recommendationTag(aid: Int64) async throws -> String {
        struct ArchiveTag: Decodable { let tagName: String? }
        let tags: [ArchiveTag] = try await get("/x/tag/archive/tags", ["aid": String(aid)])
        return tags.lazy.compactMap { $0.tagName?.nilIfBlankForWorkCard }.first ?? ""
    }

    struct AutoplayEntry: Decodable {
        let cardType: Int?
        let cardId: Int64?
        let cardFrom: Int?
        let showSubTitle169: Int?
        let cornermark: CardCornerMark?
        let labels: [Label]?
        let catalog: Catalog?
        let ogvCollection: CollectionArtwork?
        struct CollectionArtwork: Decodable { let covers: [String]? }
        let serialExt: SerialExtension?
        struct Catalog: Decodable { let catalogName: String? }
        struct ListSubtitle: Decodable { let text: String?; let icon: String? }
        struct SerialExtension: Decodable {
            let listSubtitle: ListSubtitle?
            let showNewStyle: Bool?
            let totalDesc: String?
        }
        struct Label: Decodable {
            let labelType: Int?
            let text: String?
            let textColor: String?
            let borderColor: String?
        }

        let subtitle2: String?
        let hoverTitle: String?
        let hoverSubtitle: String?
        let jumps: [Jump]?
        let title: String?
        let subtitle: String?
        let horizontalUrl: String?
        let verticalUrl: String?
        let uploader: Uploader?
        let autoPlay: Autoplay?
        let ugcExt: UGCExtension?
        let pgcExt: PGCExtension?

        struct Jump: Decodable {
            let jumpType: Int?
            let jumpId: Int64?
            let jumpText: String?
            let jumpTextAfter: String?
        }

        struct PGCExtension: Decodable {
            let userStatus: UserStatus?
            struct UserStatus: Decodable {
                let follow: Int?
            }
        }

        struct Uploader: Decodable {
            let hasFollow: Bool?
            let upMid: Int64?
            let upName: String?
            let upFace: String?
        }
        struct UGCExtension: Decodable {
            let archiveView: String?
            let listSubtitle: ListSubtitle?
            let actions: [Action]?
            struct Action: Decodable {
                let type: String?
                let text: String?
                let icon: String?
                let jumpTo: String?
            }
        }
        struct Autoplay: Decodable {
            let cidList: [Clip]?
            struct Clip: Decodable {
                let title: String?
                let longTitle: String?
                let page: Int?
                let horizontalUrl: String?
                let isRecommend: PlaybackFlag?
                let needLogin: PlaybackFlag?
                let firsti: String?
                let firstiGau: String?
                let duration: Int?
                let publishDate: String?
                let playurlArgs: Arguments?
                struct Arguments: Decodable {
                    let playurlType: Int?
                    let objectId: Int64?
                    let cid: Int64?
                }
            }
        }

        private var uploaderLink: FeedRowInfo.UploaderLink? {
            guard cardType != 2, cardType != 5, let action = ugcExt?.actions?.first(where: { $0.type == "jump" }) else { return nil }
            let mid: Int64?
            var startAid: Int64?
            var fromUpperSpace = false
            if let route = action.jumpTo, !route.isEmpty {
                guard let url = URLComponents(string: route),
                      url.path == "/continuous" || (url.host == "continuous" && url.path.isEmpty),
                      url.queryItems?.first(where: { $0.name == "type" })?.value == "up" else { return nil }
                mid = url.queryItems?.first(where: { $0.name == "mid" })?.value.flatMap(Int64.init)
                startAid = url.queryItems?.first(where: { $0.name == "start_aid" })?.value.flatMap(Int64.init)
                fromUpperSpace = url.queryItems?.first(where: { $0.name == "from_upper_space" })?.value == "1"
            } else {
                mid = uploader?.upMid
            }
            guard let mid, mid > 0 else { return nil }
            return .init(id: mid, text: action.text ?? "", iconURL: normalizeImageURL(action.icon), startAid: startAid, fromUpperSpace: fromUpperSpace)
        }

        private func rowInfo(hasPreview: Bool) -> FeedRowInfo {
            var caption: String
            var icon: String?
            if cardType == 2 || cardType == 3 || cardType == 5 || cardFrom == 8 || cardFrom == 6 {
                caption = subtitle ?? ""
            } else {
                let source = cardType == 17 || cardType == 18 ? serialExt?.listSubtitle : ugcExt?.listSubtitle
                caption = source?.text ?? ""
                icon = source?.icon
            }

            let tag: FeedRowInfo.Tag?
            if let label = labels?.first(where: { $0.labelType == 9 }), let text = label.text, !text.isEmpty {
                tag = .init(text: text, textColor: label.textColor, borderColor: label.borderColor, isFeedLabel: true)
            } else {
                let style = labels?.first { $0.labelType == 3 }
                let category: String?
                switch cardFrom {
                case 5:
                    category = style?.text ?? "你正在追"
                    caption = labels?.first { $0.labelType == 2 }?.text ?? ""
                case 6, 8:
                    category = cardFrom == 6 ? "继续观看" : "你的预约"
                    caption = catalog?.catalogName ?? ""
                case 9: category = "稍后再看"
                case 7: category = "已关注"
                default: category = uploader?.hasFollow == true ? "已关注" : nil
                }
                tag = category.map { .init(text: $0, textColor: style?.textColor, borderColor: style?.borderColor) }
            }
            let covers = ogvCollection?.covers ?? []
            let seasonLink: FeedRowInfo.SeasonLink?
            if let first = jumps?.first, first.jumpType == 3, let id = first.jumpId, id > 0 {
                let text = first.jumpText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                seasonLink = .init(id: id, text: text.isEmpty ? "看全集" : text)
            } else {
                seasonLink = nil
            }
            let chaseLink: FeedRowInfo.ChaseLink?
            if let chase = jumps?.first(where: { $0.jumpType == 15 }),
               let id = chase.jumpId ?? seasonLink?.id, id > 0 {
                let rawText = chase.jumpText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let rawAfter = chase.jumpTextAfter?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                chaseLink = .init(
                    id: id,
                    text: rawText.isEmpty ? "追番" : rawText,
                    followedText: rawAfter.isEmpty ? "已追番" : rawAfter,
                    isFollowed: pgcExt?.userStatus?.follow == 1
                )
            } else {
                chaseLink = nil
            }
            let channelLink: FeedRowInfo.ChannelLink?
            if let channelJump = jumps?.first, channelJump.jumpType == 2, let id = channelJump.jumpId, id > 0 {
                let rawText = channelJump.jumpText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                channelLink = .init(id: id, text: rawText.isEmpty ? "进入频道" : rawText)
            } else {
                channelLink = nil
            }
            return .init(uploaderLink: uploaderLink, seasonLink: seasonLink, chaseLink: chaseLink, channelLink: channelLink,
                         caption: caption.trimmingCharacters(in: .whitespacesAndNewlines),
                         iconURL: tag == nil ? normalizeImageURL(icon) : "", tag: tag,
                         hasPreview: hasPreview, collectionCovers: [4, 8, 12].contains(covers.count) ? covers.map { normalizeImageURL($0) } : [],
                         usesCompactTitle: showSubTitle169 == 1 || showSubTitle169 == 2)
        }

        var card: VideoCardItem? { card(listType: nil) }

        var uploaderSpaceCard: VideoCardItem? {
            card(listType: nil, clips: (autoPlay?.cidList ?? []).prefix(1))
        }

        func card(listType: Int?) -> VideoCardItem? {
            card(listType: listType, clips: (autoPlay?.cidList ?? [])[...])
        }

        private func card(listType: Int?, clips: ArraySlice<Autoplay.Clip>) -> VideoCardItem? {
            let playable = clips.enumerated().compactMap { index, clip -> Autoplay.Clip? in
                guard let args = clip.playurlArgs, args.playurlType == 1 || args.playurlType == 2,
                      (args.objectId ?? 0) > 0, (args.cid ?? 0) > 0 else { return nil }
                // The terminal recommended item is a handoff to another recommendation.
                if index > 0 && index == clips.count - 1 && clip.isRecommend?.enabled == true { return nil }
                return clip
            }
            let clip = playable.first
            let seasonJump = jumps?.first { $0.jumpType == 3 && ($0.jumpId ?? 0) > 0 }?.jumpId
            let aid: Int64
            let season: Int64?
            let episode: Int64?
            let cid: Int64
            let id: String
            if let args = clip?.playurlArgs, let type = args.playurlType, let objectID = args.objectId, let clipID = args.cid {
                cid = clipID
                aid = type == 1 ? objectID : 0
                season = type == 2 ? seasonJump : nil
                episode = type == 2 ? objectID : nil
                id = "autoplay-\(type)-\(objectID)-\(cid)"
            } else {
                let declaredTypes = clips.compactMap { $0.playurlArgs?.playurlType }
                guard declaredTypes.allSatisfy({ $0 == 1 || $0 == 2 }) else { return nil }
                cid = 0
                episode = nil
                if cardType == 1 || cardType == 6, let cardId, cardId > 0 {
                    aid = cardId
                    season = nil
                    id = "autoplay-post-\(cardId)"
                } else if cardType == 2 || cardType == 5, let series = seasonJump ?? cardId, series > 0 {
                    aid = 0
                    season = series
                    id = "autoplay-season-\(series)"
                } else { return nil }
            }
            let label = title?.isEmpty == false ? title : clip?.title
            guard let label, !label.isEmpty else { return nil }
            let duration = max(0, clip?.duration ?? 0)
            let length = aid > 0 ? duration : duration / 1000
            let blur = normalizeImageURL(clip?.firstiGau?.trimmingCharacters(in: .whitespacesAndNewlines))
            let backdrop = URL(string: blur).flatMap { $0.scheme == "https" && $0.host != nil ? $0 : nil }
            let frame = !blur.isEmpty
                ? "" : normalizeImageURL(clip?.firsti)
            let cover: String?
            if listType == 7 || listType == 9 {
                cover = clips.first?.horizontalUrl
            } else {
                cover = [horizontalUrl, verticalUrl, frame].compactMap { $0 }.first { !$0.isEmpty }
            }
            let listSubtitle = listType == 2 || listType == 13
                ? subtitle2
                : ugcExt?.listSubtitle?.text?.nilIfBlankForWorkCard ?? subtitle2
            let feedClips = playable.compactMap { clip -> VideoCardItem.FeedClip? in
                guard let args = clip.playurlArgs, let cid = args.cid, let object = args.objectId else { return nil }
                let isEpisode = args.playurlType == 2
                let duration = max(0, clip.duration ?? 0)
                let name = [clip.longTitle, clip.title].compactMap { $0 }.first { !$0.isEmpty } ?? label
                let blur = normalizeImageURL(clip.firstiGau)
                let backdrop = URL(string: blur).flatMap { $0.scheme == "https" && $0.host != nil ? $0 : nil }
                let frame = blur.isEmpty ? normalizeImageURL(clip.firsti) : ""
                let artwork = [normalizeImageURL(clip.horizontalUrl), frame].first { !$0.isEmpty }
                let page = UGCVideoDetail.VideoPage(cid: cid, page: max(1, clip.page ?? 1), part: name,
                                                   duration: isEpisode ? duration / 1000 : duration,
                                                   epId: isEpisode ? object : nil, aid: isEpisode ? nil : object, cover: artwork)
                return .init(page: page, seasonID: isEpisode ? seasonJump : nil, backdrop: backdrop,
                             frame: frame.isEmpty ? nil : frame, requiresLogin: clip.needLogin?.enabled == true)
            }
            return VideoCardItem(
                id: id, aid: aid, bvid: "", cid: cid,
                title: label, coverURL: normalizeImageURL(cover),
                authorName: uploader?.upName ?? "", authorFace: normalizeImageURL(uploader?.upFace),
                durationText: formatDuration(length), durationSeconds: length, viewCountText: ugcExt?.archiveView ?? "", danmakuCountText: "",
                badgeText: nil, seasonId: season, epId: episode, idx: nil,
                subtitle: subtitle, cornerMarkURL: cornermark?.imageURL, publishedDateText: clip?.publishDate, playerListSubtitle: listSubtitle,
                allowsFeedLike: aid > 0 && (cardType == 1 || cardType == 6) && ugcExt?.actions?.contains { $0.type == "like" } == true,
                previewFrameURL: frame.isEmpty ? nil : frame, portraitBackdropURL: backdrop,
                hoverTitle: hoverTitle, hoverSubtitle: hoverSubtitle,
                uploaderID: uploader?.upMid, feedRow: rowInfo(hasPreview: clip != nil), feedClips: feedClips
            )
        }
    }
}

extension BiliWebCatalog {
    struct UploaderPage: Decodable {
        struct Collection: Decodable, Identifiable, Hashable {
            let id: Int64
            let title: String
            var cover: String? = nil
            var originId: Int64? = nil
            var seasonType: Int? = nil

            func artwork(mid: Int64) async throws -> URL? {
                if let url = Self.imageURL(cover) { return url }
                if seasonType == 0, let originId, originId > 0 {
                    struct Details: Decodable {
                        struct Meta: Decodable { let mid: Int64; let seasonId: Int64; let cover: String? }
                        let meta: Meta?
                    }
                    let query = ["mid": String(mid), "season_id": String(originId), "page_num": "1", "page_size": "1"]
                    let details: Details? = try? await BiliWebCatalog.get("/x/polymer/web-space/seasons_archives_list", query)
                    try Task.checkCancellation()
                    if let meta = details?.meta, meta.mid == mid, meta.seasonId == originId,
                       let url = Self.imageURL(meta.cover) { return url }
                }
                return try await firstItemArtwork(mid: mid)
            }

            func firstItemArtwork(mid: Int64) async throws -> URL? {
                let page = try await BiliWebCatalog.uploaderPage(mid: mid, number: 1, collection: id, pageSize: 1)
                guard page.targetSid == id else { return nil }
                return page.result?.lazy.compactMap { Self.imageURL($0.horizontalUrl) }.first
            }

            private static func imageURL(_ value: String?) -> URL? {
                guard let url = URL(string: normalizeImageURL(value)), url.scheme == "https", url.host != nil else { return nil }
                return url
            }
        }
        let targetAid: Int64?
        let targetSid: Int64?
        struct Collections: Decodable { let list: [Collection]? }
        let name: String?
        let face: String?
        let archiveCountText: String?
        let canFollow: Bool?
        let isFollowing: Bool?
        let defaultTypeTitle: String?
        let seasons: Collections?
        var collections: [Collection] {
            var seen: Set<Int64> = [0]
            let title = defaultTypeTitle ?? ""
            return [.init(id: 0, title: title.isEmpty ? "全部内容" : title)] +
                (seasons?.list ?? []).filter { $0.id > 0 && !$0.title.isEmpty && seen.insert($0.id).inserted }
        }
        let result: [AutoplayEntry]?
        let page: Page?
        struct Page: Decodable { let pageNum: Int?; let num: Int? }

        func initialSelection(collection: Int64, startAid: Int64?, resumeHistory: Bool, works: [VideoCardItem]) -> (collection: Int64, workID: String?) {
            if let startAid, startAid > 0 {
                return (collection, work(matching: startAid, in: works)?.id)
            }
            guard resumeHistory, collection == 0, let targetAid, targetAid > 0 else { return (collection, nil) }
            let group = collections.first { $0.id == targetSid }?.id ?? collection
            return (group, work(matching: targetAid, in: works)?.id)
        }

        func work(matching aid: Int64, in works: [VideoCardItem]) -> VideoCardItem? {
            guard aid > 0 else { return nil }
            return works.first {
                guard let first = $0.feedClips.first?.page else { return false }
                return (first.aid ?? first.epId) == aid
            }
        }
    }

    static func uploaderPage(mid: Int64, number: Int, collection: Int64? = nil, pageSize: Int? = nil, startAid: Int64? = nil,
                             useHistory: Bool? = nil, useSeasonHistory: Bool = false) async throws -> UploaderPage {
        let seasonID = collection.flatMap { $0 > 0 ? $0 : nil }
        var query = ["mid": String(mid), "pn": String(number), "ps": String(pageSize ?? (seasonID == nil ? 20 : 12)), "fourk": "1"]
        if let seasonID { query["season_id"] = String(seasonID) }
        if seasonID == nil, number == 1 {
            if let startAid, startAid > 0 { query["aid"] = String(startAid) }
            if let useHistory {
                query["use_history"] = String(useHistory)
                query["use_season_history"] = String(useSeasonHistory)
            }
        }
        return try await get("/x/tv/index/space", query)
    }
}

extension BiliWebCatalog {
    struct SmartChannelPage: Decodable {
        let items: [AutoplayEntry]?
        let hasMore: Bool?
        let conf: AutoplaySettings?
    }

    struct SmartChannelTags: Decodable {
        struct Tag: Decodable {
            let tid: String
            let name: String
        }
        let data: [Tag]?
        let hasMore: Bool?
    }

    static func smartChannelPage(tag: Int64, page: Int) async throws -> SmartChannelPage {
        try await get("/x/tv/tag/list", ["tag_id": String(tag), "pn": String(page), "ps": "10"])
    }

    static func smartChannelTags(tag: Int64, page: Int) async throws -> SmartChannelTags {
        try await get("/x/tv/tag/sug", ["tag_id": String(tag), "pn": String(page), "ps": "10"])
    }
}
