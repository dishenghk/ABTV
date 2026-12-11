import Foundation

struct BiliFavoriteFolder: Decodable, Identifiable, Hashable {
    let id: Int64
    let title: String
    let mediaCount: Int?

    var favState: Int?
    var fid: Int64?
    var attr: Int?
    var badge: Badge?

    struct Badge: Decodable, Hashable { let iconUrl: String? }

    var isPublic: Bool? { attr.map { $0 & 1 == 0 } }
    var isPickerFolder: Bool { fid != -8 && fid != -128 && title != "稍后再看" && title != "课堂" }

    static func containsVideo(in folders: [Self]) -> Bool? {
        let choices = folders.filter(\.isPickerFolder)
        if choices.contains(where: { $0.favState == 1 }) { return true }
        return choices.allSatisfy { $0.favState == 0 } ? false : nil
    }

    static func all(mid: Int64, videoID: Int64? = nil) async throws -> [Self] {
        struct Response: Decodable { let list: [BiliFavoriteFolder]? }
        var query = ["up_mid": String(mid)]
        if let videoID {
            query["rid"] = String(videoID)
            query["type"] = "2"
        }
        let response: Response = try await BiliWebCatalog.get(
            "/x/v3/fav/folder/created/list-all", query
        )
        return response.list ?? []
    }

    static func removalFields(videoID: Int64, folders: [Self]) -> [URLQueryItem]? {
        let eligible = folders.filter(\.isPickerFolder)
        guard videoID > 0, eligible.allSatisfy({ $0.favState == 0 || $0.favState == 1 }) else { return nil }
        let ids = eligible.filter { $0.favState == 1 }.map(\.id)
        guard !ids.isEmpty, ids.allSatisfy({ $0 > 0 }) else { return nil }
        return [URLQueryItem(name: "rid", value: String(videoID)), URLQueryItem(name: "type", value: "2"),
                URLQueryItem(name: "del_media_ids", value: ids.map { String($0) }.joined(separator: ","))]
    }

    @MainActor func setContains(_ contains: Bool, videoID: Int64, auth: AuthStore) async throws {
        let fields = [URLQueryItem(name: "rid", value: String(videoID)),
                      URLQueryItem(name: "type", value: "2"),
                      URLQueryItem(name: contains ? "add_media_ids" : "del_media_ids", value: String(id))]
        _ = try await BiliAccountAction.post("/x/v3/fav/resource/deal", fields: fields, auth: auth)
    }

    func videos(page: Int) async throws -> [VideoCardItem] {
        struct Page: Decodable { let medias: [Media]? }
        struct Media: Decodable {
            let type: Int
            let attr: Int?
            let id: Int64
            let title: String
            let cover: String?
            let bvid: String?
            let duration: Int?
            let upper: FavoriteMediaItem.Upper?
        }
        let page: Page = try await BiliWebCatalog.get("/x/v3/fav/resource/list", [
            "media_id": String(id), "pn": String(page), "ps": "20", "order": "mtime"
        ])
        return (page.medias ?? []).compactMap { media in
            guard media.type == 2, media.id > 0, media.attr != 9 else { return nil }
            let duration = media.duration ?? 0
            return VideoCardItem(id: "fav-\(media.id)", aid: media.id, bvid: media.bvid ?? "",
                                 cid: 0, title: media.title, coverURL: normalizeImageURL(media.cover),
                                 authorName: media.upper?.name ?? "", authorFace: "",
                                 durationText: formatDuration(duration), durationSeconds: duration,
                                 viewCountText: "", danmakuCountText: "", badgeText: nil,
                                 seasonId: nil, epId: nil, idx: nil)
        }
    }
}
