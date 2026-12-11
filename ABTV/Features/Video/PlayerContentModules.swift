import SwiftUI

struct PlayerContentModule: Identifiable {
    struct Serial: Identifiable {
        let id: Int64
        let title: String
        let cover: String
        let updated: String?
        let count: String?

        init?(_ card: BiliWebCatalog.AutoplayEntry) {
            guard card.cardType == 17, let id = card.cardId, id > 0, let title = card.title?.nilIfBlankForWorkCard else { return nil }
            self.id = id
            self.title = title
            cover = normalizeImageURL(card.horizontalUrl)
            updated = card.subtitle2?.nilIfBlankForWorkCard
            count = card.serialExt?.showNewStyle == true ? card.serialExt?.totalDesc?.nilIfBlankForWorkCard : nil
        }
    }

    enum Entry: Identifiable {
        case video(VideoCardItem)
        case serial(Serial)
        case collection(BiliWebCatalog.UploaderPage.Collection)

        var title: String {
            switch self {
            case .video(let card): card.title
            case .serial(let serial): serial.title
            case .collection(let album): album.title
            }
        }

        var subtitle: String? {
            switch self {
            case .video(let card):
                if let subtitle = card.playerListSubtitle?.nilIfBlankForWorkCard { return subtitle }
                guard let date = card.publishedDateText?.nilIfBlankForWorkCard else { return nil }
                return date.hasSuffix("更新") ? date : date + " 更新"
            case .serial(let serial): return serial.updated
            case .collection: return nil
            }
        }

        var collectionBadge: String? {
            switch self {
            case .serial(let serial): serial.count ?? "合集"
            case .collection: "合集"
            case .video(let card): card.feedRow?.collectionCovers.isEmpty == false ? "合集" : nil
            }
        }

        func represents(_ playing: VideoCardItem) -> Bool {
            guard case let .video(card) = self else { return false }
            if playing.isBangumi {
                guard let season = playing.seasonId, season > 0 else { return false }
                return card.seasonId == season
            }
            return !card.isBangumi && playing.aid > 0 && card.aid == playing.aid
        }

        var id: String {
            switch self {
            case .video(let card): card.id
            case .serial(let serial): "serial-\(serial.id)"
            case .collection(let album): "collection-\(album.id)"
            }
        }
    }

    let id: String
    let title: String
    let entries: [Entry]
    var listType: Int? = nil
    var orders: [Order] = []

    struct Order: Identifiable {
        let id: Int
        let title: String
        let selected: Bool
        let entryIDs: [String]
    }

    func order(_ id: Int?) -> Order? {
        orders.first { $0.id == id } ?? orders.first(where: \.selected)
    }

    func entries(orderedBy id: Int?) -> [Entry] {
        guard let id, let order = orders.first(where: { $0.id == id }) else { return entries }
        let lookup = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return order.entryIDs.compactMap { lookup[$0] }
    }

    func focusID(playing: VideoCardItem, remembered: String?, order: Int? = nil) -> String? {
        let entries = entries(orderedBy: order)
        if let remembered, entries.contains(where: { $0.id == remembered }) { return remembered }
        if let listType, [4, 10, 11].contains(listType), let current = entries.first(where: { $0.represents(playing) }) {
            return current.id
        }
        return entries.first?.id
    }
}

struct PlayerCardResponse: Decodable {
    struct Tab: Decodable {
        let title: String?
        let groupId: Int?
        let listType: Int?
    }
    struct ListData: Decodable {
        let listName: String?
        let listType: Int?
        let groupId: Int?
        let listCards: [BiliWebCatalog.AutoplayEntry]?
        let orderIds: [OrderData]?
    }
    struct OrderData: Decodable {
        let type: Int
        let text: String?
        let selected: PlaybackFlag?
        let order: [Int64]?
    }
    struct Uploader: Decodable {
        let upMid: Int64?
        let canFollow: Bool?
        let hasFollow: Bool?
        let isValid: Bool?

        var notificationTarget: Int64? {
            guard let upMid, upMid > 0, isValid != false, canFollow == true || hasFollow == true else { return nil }
            return upMid
        }
    }
    let uploader: Uploader?
    let autoPlay: BiliWebCatalog.AutoplayEntry.Autoplay?
    struct Stats: Decodable { let archiveView: String? }
    let title: String?
    let ugcExt: Stats?
    let playlistTab: [Tab]?
    let playList: [ListData]?

    var serialPlayback: (cards: [VideoCardItem], index: Int)? {
        let cards = (playList ?? []).filter { $0.listType == 10 }
            .flatMap { $0.listCards ?? [] }.compactMap { $0.card(listType: 10) }
        guard !cards.isEmpty else { return nil }
        let cid = autoPlay?.cidList?.first?.playurlArgs?.cid
        return (cards, cards.firstIndex { $0.cid == cid } ?? 0)
    }

    var modules: [PlayerContentModule] {
        let lists = playList ?? []
        var tabs = playlistTab ?? []
        for list in lists where !tabs.contains(where: { $0.listType == list.listType && ($0.groupId == nil || $0.groupId == list.groupId) }) {
            tabs.append(Tab(title: list.listName, groupId: list.groupId, listType: list.listType))
        }
        var seen = Set<String>()
        return tabs.compactMap { tab in
            guard let name = tab.title?.nilIfBlankForWorkCard, let type = tab.listType, type != 15 else { return nil }
            let key = "\(tab.groupId ?? 0)-\(type)"
            guard seen.insert(key).inserted else { return nil }
            let matching = lists.filter { $0.listType == type && (tab.groupId == nil || $0.groupId == tab.groupId) }
            var entryIDs = Set<String>()
            var idsByCard: [Int64: String] = [:]
            let entries = matching.flatMap { $0.listCards ?? [] }.compactMap { card -> PlayerContentModule.Entry? in
                let entry: PlayerContentModule.Entry
                if let serial = PlayerContentModule.Serial(card) {
                    entry = .serial(serial)
                } else if var video = card.card(listType: type) {
                    if type == 4 || type == 11 {
                        video.playerListSubtitle = card.ugcExt?.listSubtitle?.text
                        video.publishedDateText = nil
                    }
                    entry = .video(video)
                } else {
                    return nil
                }
                if let cardID = card.cardId, idsByCard[cardID] == nil { idsByCard[cardID] = entry.id }
                return entryIDs.insert(entry.id).inserted ? entry : nil
            }
            guard !entries.isEmpty else { return nil }
            let title: String
            switch name {
            case "合集": title = "Ta的合集"
            case "更多推荐": title = "相关推荐"
            default: title = name
            }
            var orderTypes = Set<Int>()
            let orders = matching.flatMap { $0.orderIds ?? [] }.compactMap { choice -> PlayerContentModule.Order? in
                guard let label = choice.text?.nilIfBlankForWorkCard else { return nil }
                var included = Set<String>()
                let ordered = (choice.order ?? []).compactMap { idsByCard[$0] }.filter { included.insert($0).inserted }
                guard !ordered.isEmpty, orderTypes.insert(choice.type).inserted else { return nil }
                return .init(id: choice.type, title: label, selected: choice.selected?.enabled == true, entryIDs: ordered)
            }
            return PlayerContentModule(id: key, title: title, entries: entries, listType: type, orders: orders)
        }
    }
}

extension BiliWebCatalog {
    static func playerCard(aid: Int64, cardType: Int = 1) async throws -> PlayerCardResponse {
        try await get("/x/tv/card/view_v2", ["view_type": "1", "card_type": String(cardType), "object_id": String(aid),
                                              "play_style": "1", "need_recommend": "1", "build": BiliChannel.layoutBuild])
    }

    static func relatedPlayerCards(aid: Int64) async throws -> [VideoCardItem] {
        let related: [UGCVideoDetail.RelateVideo] = try await get("/x/web-interface/archive/related", ["aid": String(aid)])
        return related.enumerated().compactMap { $0.element.toVideoCardItem(index: $0.offset) }.filter { $0.aid != aid }
    }

    static func playerOnlineText(aid: Int64, cid: Int64) async throws -> String? {
        struct Online: Decodable {
            struct Visibility: Decodable { let total: Bool? }
            let total: String?
            let showSwitch: Visibility?
        }
        let result: Online = try await get("/x/player/online/total", ["aid": String(aid), "cid": String(cid)])
        guard result.showSwitch?.total != false, let count = result.total?.nilIfBlankForWorkCard, count != "0" else { return nil }
        return count + "人正在看"
    }
}

struct PlayerSerialPlayback: View {
    let serial: PlayerContentModule.Serial
    let close: () -> Void
    @State private var cards: [VideoCardItem] = []
    @State private var index = 0
    @State private var failed = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if cards.indices.contains(index) {
                let card = cards[index]
                VideoPlayerEntry(item: card, close: close, advance: { offset in
                    let next = index + offset
                    if cards.indices.contains(next) { index = next }
                })
                .id(card.id)
            } else if failed {
                VStack(spacing: 24) {
                    Text("暂无可播放的视频")
                    Button("返回", action: close)
                }
                .onExitCommand(perform: close)
            } else {
                ProgressView().onExitCommand(perform: close)
            }
        }
        .task(id: serial.id) {
            let result = try? await BiliWebCatalog.playerCard(aid: serial.id, cardType: 17)
            guard !Task.isCancelled else { return }
            if let playback = result?.serialPlayback {
                index = playback.index
                cards = playback.cards
            } else {
                failed = true
            }
        }
    }
}

struct TVPlaybackMenuPage: Decodable {
    struct Group: Decodable {
        struct Tab: Decodable { let type: Int; let line: Int? }
        let tab: [Tab]?
    }
    let page: String
    let list: [Group]?

    static func topActions(pages: [Self], fromFeed: Bool) -> [Int] {
        let key = fromFeed ? "no_detail_common_v159_ugc" : "detail_common_v159_ugc"
        guard let groups = pages.first(where: { $0.page == key })?.list else {
            return [35, 26, 34, 28, 27, 44]
        }
        var seen = Set<Int>()
        return groups.flatMap { $0.tab ?? [] }.filter { $0.line == 1 && seen.insert($0.type).inserted }.map(\.type)
    }
}
