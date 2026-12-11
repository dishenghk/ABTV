import Foundation

struct ChannelFilter: Identifiable {
    struct Option: Decodable, Hashable {
        let name: String
        let keyword: String
    }
    let id: String
    let title: String
    let options: [Option]
}

enum BiliChannelIndex: Hashable {
    case series(Int), posts(Int)

    func filters() async throws -> [ChannelFilter] {
        switch self {
        case .posts(let region):
            struct Group: Decodable {
                struct Label: Decodable { let name: String; let value: String }
                let param: String
                let paramName: String
                let labels: [Label]
            }
            let groups: [Group] = try await BiliWebCatalog.get("/x/tv/labels", [
                "cat_type": "2", "category": String(region)
            ])
            let order = ChannelFilter(id: "order", title: "排序", options: [
                .init(name: "最热", keyword: "2"), .init(name: "最新", keyword: "1")
            ])
            return [order] + groups.map {
                ChannelFilter(id: $0.param, title: $0.paramName,
                              options: $0.labels.map { .init(name: $0.name, keyword: $0.value) })
            }
        case .series(let category):
            struct Response: Decodable {
                struct Group: Decodable { let field: String; let name: String; let values: [ChannelFilter.Option] }
                struct Orders: Decodable {
                    let orderPos: Int?
                    let orderItems: [ChannelFilter.Option]
                }
                let filters: [Group]
                let orders: Orders?
            }
            let data: Response = try await BiliWebCatalog.get("/x/tv/v2/pgc/labels", ["category": String(category)])
            var groups = data.filters.map { ChannelFilter(id: $0.field, title: $0.name, options: $0.values) }
            if let orders = data.orders, !orders.orderItems.isEmpty {
                let position = min(groups.count, max(0, (orders.orderPos ?? 1) - 1))
                groups.insert(.init(id: "sort", title: "排序", options: orders.orderItems), at: position)
            }
            return groups
        }
    }

    struct Page {
        let cards: [VideoCardItem]
        let hasNext: Bool
    }

    func page(_ page: Int, selected: [String: String]) async throws -> Page {
        switch self {
        case .posts(let region):
            struct Response: Decodable {
                struct Pagination: Decodable { let pageNum: Int }
                let page: Pagination
                let result: [BiliWebCatalog.EditorialModule.Entry]
            }
            var query = selected
            query["category"] = String(region)
            query["pn"] = String(page)
            query["sort"] = "0"
            query["order"] = selected["order"] ?? "2"
            let result: Response = try await BiliWebCatalog.get("/x/tv/index/ugc", query)
            let cards = result.result.enumerated().compactMap { index, item in
                item.card(section: nil, slotID: "index-\(region)-\(page)-\(index)")
            }
            return Page(cards: cards, hasNext: page < result.page.pageNum)
        case .series(let category):
            struct Response: Decodable {
                let result: [TVSearchResults.Entry]
                let size: Int
                let total: Int
            }
            var filters = selected
            let sort = filters.removeValue(forKey: "sort")
            var query = ["category": String(category), "pn": String(page)]
            query["sort"] = sort
            let json = try JSONEncoder().encode(filters)
            query["search_params"] = String(decoding: json, as: UTF8.self)
            let response: Response = try await BiliWebCatalog.get("/x/tv/index/v2/pgc", query)
            var seen = Set<String>()
            let cards = response.result.compactMap { $0.card(section: nil) }.filter { seen.insert($0.id).inserted }
            return Page(cards: cards, hasNext: response.size > 0 && page * response.size < response.total)
        }
    }
}
