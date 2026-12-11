import Foundation

enum TVSearchCategory: String, CaseIterable {
    case all = "all_tv", seasons = "tv_pgc", videos = "tv_ugc"

    var title: String {
        switch self {
        case .all: return "综合"
        case .seasons: return "影视"
        case .videos: return "视频"
        }
    }
}

enum TVVideoSearchOrder: String, CaseIterable {
    case relevance = "default"
    case newest = "pubtime"
    case mostPlayed = "view"

    var title: String {
        switch self {
        case .relevance: return "默认排序"
        case .newest: return "新发布"
        case .mostPlayed: return "播放多"
        }
    }
}

struct TVSearchResults: Decodable {
    struct Tab: Decodable { let searchType: String }
    struct PageCounts: Decodable {
        struct Count: Decodable { let pages: Int? }
        let tvpgc: Count?
        let tvugc: Count?
    }
    struct Module: Decodable {
        let moduleType: Int
        let moduleName: String?
        let list: [Entry]?
    }
    struct Entry: Decodable {
        let cardType: Int?
        let cardId: Int64?
        let title: String?
        let subtitle: String?
        let subtitle2: String?
        let cornermark: CardCornerMark?
        let hoverTitle: String?
        let hoverSubtitle: String?
        let horizontalUrl: String?
        let verticalUrl: String?
        let uploader: BiliWebCatalog.AutoplayEntry.Uploader?
        let autoPlay: BiliWebCatalog.AutoplayEntry.Autoplay?

        func card(section: String?) -> VideoCardItem? {
            guard let id = cardId, id > 0, let title, !title.isEmpty,
                  let type = cardType, [1, 2, 6].contains(type) else { return nil }
            let season = type == 2
            let clip = autoPlay?.cidList?.first
            let args = clip?.playurlArgs
            let correctType = args?.playurlType == (season ? 2 : 1)
            let duration = season ? 0 : max(0, clip?.duration ?? 0)
            return VideoCardItem(
                id: (season ? "season-" : "av") + String(id), aid: season ? 0 : id,
                bvid: "", cid: correctType ? args?.cid ?? 0 : 0, title: title,
                coverURL: normalizeImageURL(horizontalUrl?.isEmpty == false ? horizontalUrl : verticalUrl),
                authorName: uploader?.upName ?? "", authorFace: normalizeImageURL(uploader?.upFace),
                durationText: duration > 0 ? formatDuration(duration) : "", durationSeconds: duration,
                viewCountText: "", danmakuCountText: "", badgeText: cornermark?.text, seasonId: season ? id : nil,
                epId: season && correctType ? args?.objectId : nil, idx: nil, sectionTitle: section, subtitle: subtitle,
                cornerMarkURL: cornermark?.imageURL,
                publishedDateText: subtitle2, hoverTitle: hoverTitle, hoverSubtitle: hoverSubtitle, uploaderID: uploader?.upMid)
        }
    }

    let resultV2: [Module]?
    let tabInfo: [Tab]?
    let pageinfo: PageCounts?

    var categories: [TVSearchCategory] {
        var seen: Set<TVSearchCategory> = [.all]
        return [.all] + (tabInfo ?? []).compactMap { TVSearchCategory(rawValue: $0.searchType) }
            .filter { seen.insert($0).inserted }
    }

    var cards: [VideoCardItem] {
        var seen = Set<String>()
        return (resultV2 ?? []).filter { $0.moduleType == 2 || $0.moduleType == 3 }
            .flatMap { group in (group.list ?? []).compactMap { $0.card(section: group.moduleName) } }
            .filter { seen.insert($0.id).inserted }
    }

    func hasNextPage(_ page: Int, category: TVSearchCategory) -> Bool {
        switch category {
        case .all: return false
        case .seasons: return page < (pageinfo?.tvpgc?.pages ?? 1)
        case .videos: return page < (pageinfo?.tvugc?.pages ?? 1)
        }
    }

    static func load(keyword: String, category: TVSearchCategory, page: Int,
                     videoOrder: TVVideoSearchOrder = .relevance) async throws -> Self {
        try await BiliWebCatalog.get("/x/tv/search/v2", [
            "keyword": keyword, "page": String(page), "pagesize": "20", "category": "0",
            "order": "totalrank", "ugc_order": category == .videos ? videoOrder.rawValue : TVVideoSearchOrder.relevance.rawValue,
            "search_type": category.rawValue
        ])
    }
}
