import Foundation

struct BiliFeedbackGroup: Decodable, Identifiable {
    let id: Int
    let type: String
    let subTitle: String?
    let content: [Reason]

    struct Reason: Decodable, Identifiable {
        let id: Int
        let content: String
    }

    static func load(for item: VideoCardItem) async throws -> [Self] {
        struct Response: Decodable { let list: [BiliFeedbackGroup]? }
        var query: [String: String] = [:]
        if item.aid > 0 { query["aid"] = String(item.aid) }
        if let sid = item.seasonId, sid > 0 { query["sid"] = String(sid) }
        if let epid = item.epId, epid > 0 { query["epid"] = String(epid) }
        let response: Response = try await BiliWebCatalog.get("/x/tv/feed/feedback/list", query)
        return (response.list ?? []).filter { !$0.content.isEmpty }
    }

    func fields(for reason: Reason, item: VideoCardItem, cid: Int64) -> [String: String] {
        return ["cid": String(cid), "sid": String(item.seasonId ?? 0), "epid": String(item.epId ?? 0),
                      "upid": String(item.uploaderID ?? 0), "type_id": String(id), "content": String(reason.id),
                      "ep_type": item.isBangumi ? "1" : "2", "scene": "1", "is_ad": "0",
                      "spmid": "ott-platform.ott-recommend.0.0"]
    }

    @MainActor func submit(_ reason: Reason, item: VideoCardItem, cid: Int64) async throws {
        let fields = fields(for: reason, item: item, cid: cid)
        _ = try await BiliAccountAction.post("/x/tv/feed/feedback/add", aid: item.aid,
                                             fields: fields.sorted { $0.key < $1.key }.map(URLQueryItem.init),
                                             auth: .shared)
    }
}
