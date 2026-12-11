import Foundation

struct BiliChannel: Identifiable, Hashable {
    enum Content: Hashable {
        case recommended, popular, membership, esports, following
        case page(Int)
    }

    let title: String
    let content: Content
    var pageID: Int? = nil
    var pageType: Int? = nil
    var index: BiliChannelIndex? = nil
    var backgroundURL: String? = nil
    var image: String? = nil
    var selectedImage: String? = nil
    var focusedImage: String? = nil
    var realID: Int? = nil
    var locked = false
    var id: Content { content }

    enum TabState {
        case regular, selected, focused

        init(selected: Bool, focused: Bool) {
            self = focused ? .focused : selected ? .selected : .regular
        }
    }

    func tabImage(in state: TabState) -> String? {
        let regular = normalizeImageURL(image)
        let selected = normalizeImageURL(selectedImage)
        let focused = normalizeImageURL(focusedImage)
        guard !regular.isEmpty, !selected.isEmpty, !focused.isEmpty else { return nil }
        return switch state {
        case .regular: regular
        case .selected: selected
        case .focused: focused
        }
    }

    static let recommended = BiliChannel(title: "推荐", content: .recommended)
    static let popular = BiliChannel(title: "热门", content: .popular)

    struct HomeDirectory: Codable {
        let regions: [Region]
        let settings: Settings

        struct Settings: Codable {
            let allowSort: Bool?
            let settingName: String?

            var managementTitle: String? {
                guard allowSort == true else { return nil }
                let title = settingName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return title.isEmpty ? "分区管理" : title
            }
        }
    }

    static func homeDirectory() async throws -> HomeDirectory {
        try await BiliWebCatalog.get("/x/tv/region", regionQuery) { (regions: [Region], data, decoder) in
            guard !regions.isEmpty else { throw BiliAPIError.emptyData }
            let settings = try decoder.decode(HomeDirectory.Settings.self, from: data)
            return HomeDirectory(regions: regions, settings: settings)
        }
    }

    static func cachedHomeDirectory(account: Int64, storage: UserDefaults = .standard) -> HomeDirectory? {
        guard let data = storage.data(forKey: homeDirectoryKey(account)),
              let directory = try? JSONDecoder().decode(HomeDirectory.self, from: data),
              !directory.regions.isEmpty else { return nil }
        return directory
    }

    static func cacheHomeDirectory(_ directory: HomeDirectory, account: Int64, storage: UserDefaults = .standard) {
        guard !directory.regions.isEmpty, let data = try? JSONEncoder().encode(directory) else { return }
        storage.set(data, forKey: homeDirectoryKey(account))
    }

    private static func homeDirectoryKey(_ account: Int64) -> String { "home.channelDirectory.\(account)" }

    private static var regionQuery: [String: String] { ["build": layoutBuild, "top_speed": "0"] }

    static func managementChannels() async throws -> [Self] {
        let regions: [Region] = try await BiliWebCatalog.get("/x/tv/region/list", regionQuery)
        guard !regions.isEmpty else { throw BiliAPIError.emptyData }
        return channels(from: regions)
    }

    static func channels(from regions: [Region]) -> [Self] {
        var seen = Set<Content>()
        let channels = regions.map(\.channel).filter { seen.insert($0.id).inserted }
        return channels.contains(where: { $0.id == .recommended }) ? channels : [.recommended] + channels
    }

    @MainActor static func saveOrder(_ channels: [Self], auth: AuthStore) async throws {
        let ids = channels.compactMap(\.realID)
        guard !ids.isEmpty, ids.count == channels.count, Set(ids).count == ids.count else {
            throw BiliAPIError.emptyData
        }
        _ = try await BiliAccountAction.post("/x/tv/region/save", fields: [
            .init(name: "real_ids_sort", value: ids.map(String.init).joined(separator: ",")),
            .init(name: "save_type", value: "1")
        ], auth: auth)
    }

    static let layoutBuild = "108900"

    struct Region: Codable {
        let id: Int
        let name: String
        let type: Int
        let indexType: Int?
        let indexTid: Int?
        let realId: Int?
        let locked: Int?
        let imageBackground: String?
        let image: String?
        let imageSelectedV2: String?
        let imageFocusV2: String?

        var channel: BiliChannel {
            let content: Content = switch type {
            case 5: .recommended
            case 18: .following
            case 27: .membership
            case 10 where name == "电竞": .esports
            default: .page(id)
            }
            var index: BiliChannelIndex?
            if let tid = indexTid, tid > 0 {
                if indexType == 1 { index = .series(tid) }
                if indexType == 2 { index = .posts(tid) }
            }
            return BiliChannel(title: name, content: content, pageID: id, pageType: type,
                               index: index, backgroundURL: imageBackground, image: image,
                               selectedImage: imageFocusV2, focusedImage: imageSelectedV2, realID: realId, locked: locked == 1)
        }
    }

    func modules() async throws -> [BiliWebCatalog.EditorialModule] {
        guard let pageID else { return [] }
        return try await BiliWebCatalog.get("/x/tv/modpage_v2", ["page_id": String(pageID), "build": Self.layoutBuild])
    }

    func videos() async throws -> [VideoCardItem] {
        if pageID != nil {
            let modules = try await modules()
            let cards = modules.flatMap(\.cards)
            if !cards.isEmpty { return cards }
        }
        switch content {
        case .recommended: return try await BiliWebCatalog.home()
        case .popular: return try await BiliWebCatalog.popular()
        case .page: return try await index?.page(1, selected: [:]).cards ?? []
        case .esports: return try await BiliWebCatalog.region(171)
        case .membership: return try await seasons(type: 1, status: "2,6")
        case .following: return try await FollowingTabPage.load().cards
        }
    }

    private func seasons(type: Int, status: String? = nil) async throws -> [VideoCardItem] {
        struct Page: Decodable { let list: [Season] }
        var parameters = ["type": "1", "order": "2", "sort": "0", "season_type": String(type),
                          "page": "1", "pagesize": "30"]
        parameters["season_status"] = status
        let page: Page = try await BiliWebCatalog.get("/pgc/season/index/result", parameters)
        return page.list.map(\.card)
    }

    private struct Season: Decodable {
        let seasonId: Int64
        let title: String
        let cover: String?
        let badge: String?
        let indexShow: String?
        let firstEp: Episode?
        struct Episode: Decodable { let cover: String?; let epId: Int64? }

        var card: VideoCardItem {
            VideoCardItem(
                id: "season-\(seasonId)", aid: 0, bvid: "", cid: 0,
                title: title, coverURL: normalizeImageURL(firstEp?.cover ?? cover),
                authorName: indexShow ?? "", authorFace: "", durationText: "", durationSeconds: 0,
                viewCountText: "", danmakuCountText: "", badgeText: badge, seasonId: seasonId,
                epId: firstEp?.epId, idx: nil
            )
        }
    }
}
