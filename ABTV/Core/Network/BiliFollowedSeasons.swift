import Foundation

enum FollowedSeasonKind: Int { case anime = 1, drama = 2 }

struct FollowingTabPage: Decodable {
    private let list: [BiliWebCatalog.AutoplayEntry]?
    private let curTabType: String?
    private let followAnime: FollowInfo?
    private let followDrama: FollowInfo?

    private struct FollowInfo: Decodable {
        struct Tip: Decodable { let feedTip: String? }
        struct Mine: Decodable {
            struct Entry: Decodable {
                struct Progress: Decodable { let showTitle: String? }
                let cardType: Int?
                let seasonId: Int64?
                let title: String?
                let newestEpCover: String?
                let cover: String?
                let newestTitle: String?
                let userSeason: Progress?

                var card: VideoCardItem? {
                    guard cardType == 1, let seasonId, seasonId > 0, let title = title?.nilIfBlankForWorkCard else { return nil }
                    return VideoCardItem(id: "follow-ss\(seasonId)", aid: 0, bvid: "", cid: 0, title: title,
                                         coverURL: normalizeImageURL(newestEpCover?.nilIfBlankForWorkCard ?? cover),
                                         authorName: userSeason?.showTitle ?? "", authorFace: "", durationText: newestTitle ?? "",
                                         durationSeconds: 0, viewCountText: "", danmakuCountText: "", badgeText: nil,
                                         seasonId: seasonId, epId: nil, idx: nil, sectionTitle: "", subtitle: newestTitle)
                }
            }
            let followList: [Entry]?
        }
        let mineFollowList: Mine?
        let followTip: Tip?
        let feedFollowList: [BiliWebCatalog.AutoplayEntry]?

        var cards: [VideoCardItem] {
            let mine = (mineFollowList?.followList ?? []).compactMap(\.card)
            let feed = FollowingTabPage.playableCards(in: feedFollowList ?? [], section: followTip?.feedTip)
            return mine + feed
        }
    }

    private static func playableCards(in entries: [BiliWebCatalog.AutoplayEntry], section: String? = nil) -> [VideoCardItem] {
        var heading = section?.nilIfBlankForWorkCard
        return entries.compactMap { entry in
            if entry.cardType == 25 {
                heading = entry.title?.nilIfBlankForWorkCard
                return nil
            }
            guard var card = entry.card else { return nil }
            card.sectionTitle = heading ?? ""
            return card
        }
    }

    var cards: [VideoCardItem] {
        let contents: [VideoCardItem]
        if let list, !list.isEmpty {
            contents = Self.playableCards(in: list)
        } else if let anime = followAnime?.cards, !anime.isEmpty {
            contents = anime
        } else {
            contents = followDrama?.cards ?? []
        }
        var seen = Set<String>()
        return contents.filter { seen.insert($0.id).inserted }
    }

    static func load() async throws -> FollowingTabPage {
        let path = "/x/tv/mine/tab"
        let page: Self = try await BiliWebCatalog.get(path, ["type": "", "build": BiliChannel.layoutBuild])
        if let type = page.curTabType, !["update_remind", "follow_anime", "follow_drama"].contains(type), page.cards.isEmpty {
            return try await BiliWebCatalog.get(path, ["type": "update_remind", "build": BiliChannel.layoutBuild])
        }
        return page
    }
}

struct FollowedSeasonPage: Decodable {
    let pn: Int
    let ps: Int
    let total: Int
    let list: [Season]

    var hasNext: Bool {
        guard pn > 0, ps > 0, total > 0 else { return false }
        return pn <= (total - 1) / ps
    }

    struct Season: Decodable {
        let seasonId: Int64
        let title: String
        let cover: String?
        let horizontalCover169: String?
        let firstEp: Int64?
        let newEp: Episode?
        let badge: String?
        let progress: String?

        struct Episode: Decodable {
            let indexShow: String?
            let cover: String?
        }

        var card: VideoCardItem? {
            guard seasonId > 0, !title.isEmpty else { return nil }
            let image = [horizontalCover169, newEp?.cover, cover].compactMap { $0 }.first { !$0.isEmpty }
            return VideoCardItem(
                id: "follow-ss\(seasonId)", aid: 0, bvid: "", cid: 0, title: title,
                coverURL: normalizeImageURL(image), authorName: progress ?? "", authorFace: "",
                durationText: newEp?.indexShow ?? "", durationSeconds: 0,
                viewCountText: "", danmakuCountText: "", badgeText: badge,
                seasonId: seasonId, epId: firstEp.flatMap { $0 > 0 ? $0 : nil }, idx: nil,
                subtitle: newEp?.indexShow
            )
        }
    }

    static func load(kind: FollowedSeasonKind, mid: Int64, page: Int) async throws -> Self {
        guard mid > 0 else { throw BiliWebCatalog.CatalogError.loginRequired }
        return try await BiliWebCatalog.get("/x/space/bangumi/follow/list", [
            "vmid": String(mid), "type": String(kind.rawValue), "pn": String(page), "ps": "15"
        ])
    }
}
