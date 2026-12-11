import Foundation

enum BiliWebCatalog {
    static let userAgent = "ABTV/1.0"
    enum PlaybackFormat: String { case progressive = "1", dash = "16" }

    static func home() async throws -> [VideoCardItem] {
        struct Feed: Decodable { let item: [HomeSlot] }
        async let recommendations: Feed = get("/x/web-interface/index/top/feed/rcmd", ["fresh_type": "3", "ps": "30"])
        var cards: [VideoCardItem] = []
        do {
            let modules: [EditorialModule] = try await get("/x/tv/modpage_v2", ["page_id": "0"])
            cards = modules.flatMap(\.cards)
        } catch {
            try Task.checkCancellation()
        }
        do {
            let ugc = try await recommendations.item.compactMap(\.card)
            cards.append(contentsOf: ugc)
        } catch {
            try Task.checkCancellation()
            if cards.isEmpty { throw error }
        }
        return cards
    }

    static func popular(page: Int = 1) async throws -> [VideoCardItem] {
        struct Response: Decodable { let list: [TVPopularCard] }
        let result: Response = try await get("/x/web-interface/popular", ["pn": String(page), "ps": "30"])
        return result.list.enumerated().compactMap { $0.element.toVideoCardItem(index: $0.offset) }
    }

    static func region(_ rid: Int, page: Int = 1) async throws -> [VideoCardItem] {
        struct Ranking: Decodable { let list: [TVPopularCard] }
        guard rid > 0, page > 0 else { return [] }
        let result: Ranking = try await get("/x/web-interface/ranking/v2", ["rid": String(rid), "type": "all"])
        let ranked = result.list.enumerated().compactMap { $0.element.toVideoCardItem(index: $0.offset) }
        guard page <= (ranked.count + 29) / 30 else { return [] }
        return Array(ranked.dropFirst((page - 1) * 30).prefix(30))
    }

    static func search(keyword: String, page: Int = 1) async throws -> [VideoCardItem] {
        struct Results: Decodable { let result: [SearchVideo]? }
        let term = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        let data: Results = try await get("/x/web-interface/search/type", [
            "keyword": term, "page": String(page), "search_type": "video"
        ])
        return data.result?.compactMap(\.card) ?? []
    }

    static func detail(aid: Int64) async throws -> UGCVideoDetail {
        try await get("/x/web-interface/view", ["aid": String(aid)])
    }

    static func playback(aid: Int64, cid: Int64, quality: Int = 64,
                         format: PlaybackFormat = .progressive) async throws -> TVPlayURLResponse {
        try await mediaResponse("/x/player/playurl", [
            "avid": String(aid), "cid": String(cid), "qn": String(quality), "fnval": format.rawValue, "fnver": "0", "voice_balance": "1"
        ])
    }

    static func mediaResponse(_ path: String, _ query: [String: String]) async throws -> TVPlayURLResponse {
        var query = query
        if PlayerLab.fourKState == 1, query["fnval"] == PlaybackFormat.dash.rawValue {
            query["fourk"] = "1"
            query["fnval"] = "80" // DASH video (16) with 4K support (64).
        }
        var response: TVPlayURLResponse = try await get(path, query)
        response.sourceURL = try requestURL(path, query)
        return try playableResponse(response)
    }

    static func playableResponse(_ result: TVPlayURLResponse) throws -> TVPlayURLResponse {
        guard !result.requiresDRM else { throw CatalogError.protectedStream }
        guard result.durl?.isEmpty == false || result.dash?.video?.isEmpty == false else {
            throw CatalogError.noStream
        }
        return result
    }

    static func history() async throws -> [VideoCardItem] {
        let result: HistoryListResponse = try await get("/x/web-interface/history/cursor", ["ps": "30"])
        return (result.list ?? []).enumerated().compactMap { index, item in
            guard item.history?.business != nil else { return nil }
            return item.toVideoCardItem(index: index)
        }
    }

    static func watchLater() async throws -> [VideoCardItem] {
        let result: WatchLaterResponse = try await get("/x/v2/history/toview")
        return (result.list ?? []).enumerated().compactMap { $0.element.toVideoCardItem(index: $0.offset) }
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 18
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    static func requestURL(_ path: String, _ parameters: [String: String]) throws -> URL {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "api.bilibili.com"
        parts.path = path
        if !parameters.isEmpty {
            parts.queryItems = parameters.keys.sorted().map { URLQueryItem(name: $0, value: parameters[$0]) }
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = parts.url else { throw BiliAPIError.invalidURL }
        return url
    }

    static func get<Value: Decodable>(_ path: String, _ parameters: [String: String] = [:]) async throws -> Value {
        try await get(path, parameters) { (payload: Value, _, _) in payload }
    }

    static func get<Value: Decodable, Output>(_ path: String, _ parameters: [String: String],
                                              transform: (Value, Data, JSONDecoder) throws -> Output) async throws -> Output {
        let url = try requestURL(path, parameters)
        var request = URLRequest(url: url)
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(await AuthStore.shared.cookieHeader(for: url), forHTTPHeaderField: "Cookie")
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw BiliAPIError.emptyData }
        guard (200..<300).contains(http.statusCode) else {
            if [403, 412, 429].contains(http.statusCode) { throw CatalogError.restricted(http.statusCode) }
            throw BiliAPIError.httpStatus(http.statusCode)
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let envelope = try decoder.decode(BiliResponse<Value>.self, from: data)
        switch envelope.code {
        case 0:
            guard let result = envelope.payload else { throw BiliAPIError.emptyData }
            return try transform(result, data, decoder)
        case -101:
            throw CatalogError.loginRequired
        case -404:
            throw CatalogError.notFound
        case -352, -412, -403, -509:
            throw CatalogError.restricted(envelope.code)
        default:
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.displayMessage)
        }
    }

    enum CatalogError: LocalizedError {
        case restricted(Int), loginRequired, notFound, noStream, protectedStream

        var errorDescription: String? {
            switch self {
            case let .restricted(code): return "哔哩哔哩暂时限制了此次访问（\(code)）"
            case .loginRequired: return "请登录哔哩哔哩后再试"
            case .notFound: return "哔哩哔哩未找到这项内容"
            case .noStream: return "哔哩哔哩未提供此视频的可用播放地址"
            case .protectedStream: return "此视频需要授权的 DRM 播放器"
            }
        }
    }

    struct HomeSlot: Decodable {
        let card: VideoCardItem?

        private enum CodingKeys: String, CodingKey {
            case goto, id, bvid, cid, title, pic, duration, owner, stat, rcmdReason
        }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            guard try fields.decodeIfPresent(String.self, forKey: .goto) == "av" else { card = nil; return }
            let aid = try fields.decode(Int64.self, forKey: .id)
            let title = try fields.decode(String.self, forKey: .title)
            guard aid > 0, !title.isEmpty else { card = nil; return }
            let duration = try fields.decodeIfPresent(Int.self, forKey: .duration) ?? 0
            let owner = try fields.decodeIfPresent(TVPopularCard.Owner.self, forKey: .owner)
            let stat = try fields.decodeIfPresent(TVPopularCard.Stat.self, forKey: .stat)
            let reason = try fields.decodeIfPresent(TVPopularCard.RcmdReason.self, forKey: .rcmdReason)
            card = try VideoCardItem(
                id: "av\(aid)", aid: aid, bvid: fields.decodeIfPresent(String.self, forKey: .bvid) ?? "",
                cid: fields.decodeIfPresent(Int64.self, forKey: .cid) ?? 0, title: title,
                coverURL: normalizeImageURL(fields.decodeIfPresent(String.self, forKey: .pic)),
                authorName: owner?.name ?? "", authorFace: normalizeImageURL(owner?.face),
                durationText: formatDuration(duration), durationSeconds: duration,
                viewCountText: formatCount(stat?.view), danmakuCountText: formatCount(stat?.danmaku),
                badgeText: reason?.content, seasonId: nil, epId: nil, idx: nil, sectionTitle: "为你推荐"
            )
        }
    }

    struct SearchVideo: Decodable {
        let aid: Int64
        let bvid: String?
        let title: String
        let pic: String?
        let author: String?
        let upic: String?
        let duration: String?
        let play: Int?
        let videoReview: Int?

        var card: VideoCardItem? {
            guard aid > 0, !title.isEmpty else { return nil }
            let plainTitle = title.replacingOccurrences(of: #"</?em\b[^>]*>"#, with: "", options: [.regularExpression, .caseInsensitive])
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&#39;", with: "'")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&amp;", with: "&")
            let seconds = duration?.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) } ?? 0
            return VideoCardItem(id: "av\(aid)", aid: aid, bvid: bvid ?? "", cid: 0, title: plainTitle,
                                 coverURL: normalizeImageURL(pic), authorName: author ?? "",
                                 authorFace: normalizeImageURL(upic), durationText: formatDuration(seconds),
                                 durationSeconds: seconds, viewCountText: formatCount(play),
                                 danmakuCountText: formatCount(videoReview), badgeText: nil,
                                 seasonId: nil, epId: nil, idx: nil)
        }
    }
}
