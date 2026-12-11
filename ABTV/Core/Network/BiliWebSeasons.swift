import Foundation

extension BiliWebCatalog {
    static func detail(for item: VideoCardItem) async throws -> UGCVideoDetail {
        guard item.isBangumi else { return try await detail(aid: item.aid) }
        let parameters: [String: String]
        if let seasonID = item.seasonId, seasonID > 0 {
            parameters = ["season_id": String(seasonID)]
        } else if let episodeID = item.epId, episodeID > 0 {
            parameters = ["ep_id": String(episodeID)]
        } else {
            throw BiliAPIError.invalidURL
        }
        let season: Season = try await get("/pgc/view/web/season", parameters)
        return season.detail
    }

    static func playback(for item: VideoCardItem, page: UGCVideoDetail.VideoPage,
                         quality: Int = 64, format: PlaybackFormat = .progressive) async throws -> TVPlayURLResponse {
        guard item.isBangumi else {
            return try await playback(aid: item.aid, cid: page.cid, quality: quality, format: format)
        }
        guard let episodeID = page.epId, episodeID > 0 else { throw CatalogError.noStream }
        return try await mediaResponse("/pgc/player/web/playurl", [
            "ep_id": String(episodeID), "cid": String(page.cid), "qn": String(quality),
            "fnval": format.rawValue, "fnver": "0", "voice_balance": "1"
        ])
    }

    struct EditorialModule: Decodable {
        let id: Int?
        let name: String?
        let type: Int
        let title: String?
        let data: [Entry]?

        struct Topic: Decodable, Hashable {
            let id: Int
            let name: String

            func videos() async throws -> [VideoCardItem] {
                struct Page: Decodable {
                    struct Group: Decodable {
                        let id: Int
                        let title: String?
                        let contents: [Entry]?
                    }
                    let groups: [Group]?
                }
                let page: Page = try await BiliWebCatalog.get("/x/tv/topic/contents", ["topic_id": String(id), "build": BiliChannel.layoutBuild])
                return (page.groups ?? []).flatMap { group in
                    (group.contents ?? []).enumerated().compactMap { index, entry in
                        entry.card(section: group.title, slotID: "topic-\(group.id)-\(index)")
                    }
                }
            }
        }

        struct Entry: Decodable {
            let topic: Topic?
            let type: Int?
            let duration: Int?
            let seasonId: Int64?
            let title: String?
            let subtitle: String?
            let cover: String?
            let newEp: Episode?
            let cornermark: CardCornerMark?
            let archiveView: String?

            struct Episode: Decodable {
                let id: Int64?
                let indexShow: String?
                let cover: String?
            }

            func card(section: String?, slotID: String) -> VideoCardItem? {
                guard let seasonId, seasonId > 0, let title, !title.isEmpty else { return nil }
                let picture = (cover?.isEmpty == false ? cover : newEp?.cover)
                let isVideo: Bool
                switch type {
                case 2: isVideo = true
                case 1: isVideo = false
                case nil where (newEp?.id ?? 0) > 0: isVideo = false
                default: return nil
                }
                let seconds = isVideo ? duration ?? 0 : 0
                return VideoCardItem(
                    id: "editorial-\(slotID)-\(seasonId)", aid: isVideo ? seasonId : 0, bvid: "", cid: 0, title: title,
                    coverURL: normalizeImageURL(picture), authorName: "", authorFace: "",
                    durationText: seconds > 0 ? formatDuration(seconds) : newEp?.indexShow ?? "",
                    durationSeconds: seconds, viewCountText: archiveView ?? "",
                    danmakuCountText: "", badgeText: cornermark?.title, seasonId: isVideo ? nil : seasonId,
                    epId: isVideo ? nil : newEp?.id,
                    idx: nil, sectionTitle: section, subtitle: subtitle,
                    cornerMarkURL: cornermark?.imageURL
                )
            }
        }

        var cards: [VideoCardItem] {
            let entries = data ?? []
            let visible = type == 1 ? entries.prefix(5) : entries[...]
            return visible.enumerated().compactMap { offset, entry in
                entry.card(section: name ?? title, slotID: "\(id ?? type)-\(offset)")
            }
        }
    }

    struct Season: Decodable {
        let seasonId: Int64
        let type: Int?
        let title: String
        let cover: String?
        let evaluate: String?
        let upInfo: Owner?
        let stat: Stats?
        let episodes: [Episode]?

        struct Owner: Decodable {
            let mid: Int64?
            let uname: String?
            let avatar: String?
        }
        struct Stats: Decodable {
            let views: Int?
            let danmakus: Int?
            let reply: Int?
            let favorites: Int?
            let coins: Int?
            let share: Int?
            let likes: Int?
        }

        struct Episode: Decodable {
            let id: Int64
            let aid: Int64?
            let cid: Int64?
            let bvid: String?
            let title: String?
            let longTitle: String?
            let showTitle: String?
            let duration: Int?
            let badge: String?
            let cover: String?

            func page(at index: Int, seasonType: Int?) -> UGCVideoDetail.VideoPage? {
                guard let cid, cid > 0, id > 0 else { return nil }
                let short = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let full = longTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let official = showTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let name = [short, full == short ? "" : full].filter { !$0.isEmpty }.joined(separator: "  ")
                let fallback = "第\(index + 1)集"
                let completeTitle = [official, name, fallback].first { !$0.isEmpty } ?? fallback
                return .init(cid: cid, page: index + 1, part: completeTitle,
                             duration: (duration ?? 0) / 1000, epId: id, aid: aid, badge: badge, cover: cover,
                             episodeTitle: short.isEmpty ? completeTitle : short,
                             episodeLongTitle: !short.isEmpty && !full.isEmpty && full != short ? full : nil,
                             seasonType: seasonType)
            }
        }

        var detail: UGCVideoDetail {
            let episodes = episodes ?? []
            let pages = episodes.enumerated().compactMap { $0.element.page(at: $0.offset, seasonType: type) }
            let owner = upInfo.flatMap { info -> UGCVideoDetail.Owner? in
                guard let mid = info.mid, let name = info.uname else { return nil }
                return .init(mid: mid, name: name, face: info.avatar)
            }
            let stats = stat.map {
                UGCVideoDetail.Stat(view: $0.views, danmaku: $0.danmakus, reply: $0.reply, favorite: $0.favorites,
                                    coin: $0.coins, share: $0.share, like: $0.likes)
            }
            return .init(aid: pages.first?.aid ?? 0, bvid: episodes.first?.bvid, cid: pages.first?.cid,
                         title: title, desc: evaluate, pic: cover, duration: pages.first?.duration,
                         pubdate: nil, owner: owner, stat: stats, pages: pages, relates: nil, reqUser: nil)
        }
    }
}
