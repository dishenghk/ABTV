import Foundation

enum BiliArchiveLike {
    struct InteractionChange {
        enum Action {
            case like(Bool)
            case triple(TripleResult?)
        }
        static let notification = Notification.Name("bili.archive.interaction.changed")
        let aid: Int64
        let mid: Int64
        let action: Action

        var liked: Bool? {
            switch action {
            case .like(let value): return value
            case .triple(let result): return result?.like
            }
        }

        func publish() { NotificationCenter.default.post(name: Self.notification, object: self) }
    }

    @MainActor static func status(aid: Int64, auth: AuthStore) async throws -> Bool {
        let url = try BiliWebCatalog.requestURL("/x/web-interface/archive/has/like", ["aid": String(aid)])
        let request = try BiliAccountAction.request(for: url, auth: auth)
        let data = try await BiliAccountAction.send(request)
        let state = try JSONDecoder().decode(BiliResponse<Int>.self, from: data).payload
        switch state {
        case 0: return false
        case 1: return true
        default: throw BiliAPIError.emptyData
        }
    }

    @MainActor static func setLiked(_ liked: Bool, aid: Int64, auth: AuthStore) async throws {
        _ = try await BiliAccountAction.post("/x/web-interface/archive/like", aid: aid,
                           fields: [URLQueryItem(name: "like", value: liked ? "1" : "2")], auth: auth)
    }

    struct TripleResult: Decodable {
        private let likeFlag: PlaybackFlag?
        private let coinFlag: PlaybackFlag?
        private let favoriteFlag: PlaybackFlag?
        private let repeatToast: String?

        private enum CodingKeys: String, CodingKey {
            case likeFlag = "like", coinFlag = "coin", favoriteFlag = "fav", repeatToast = "repeat_toast"
        }

        var like: Bool? { likeFlag?.enabled }
        var coin: Bool? { coinFlag?.enabled }
        var fav: Bool? { favoriteFlag?.enabled }

        var message: String? {
            guard let repeatToast, !repeatToast.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return repeatToast
        }
    }

    @MainActor static func triple(aid: Int64, auth: AuthStore) async throws -> TripleResult? {
        let account = auth.mid
        let data = try await BiliAccountAction.post("/x/web-interface/archive/like/triple", aid: aid, fields: [], auth: auth)
        return try applyTripleResponse(data, aid: aid, mid: account)
    }

    @MainActor static func applyTripleResponse(_ data: Data, aid: Int64, mid: Int64) throws -> TripleResult? {
        let response = try JSONDecoder().decode(BiliResponse<TripleResult>.self, from: data)
        guard response.code == 0 else { throw BiliAPIError.apiError(code: response.code, message: response.displayMessage) }
        InteractionChange(aid: aid, mid: mid, action: .triple(response.payload)).publish()
        return response.payload
    }

    @MainActor static func addCoin(aid: Int64, auth: AuthStore) async throws {
        _ = try await BiliAccountAction.post("/x/web-interface/coin/add", aid: aid, fields: [
            URLQueryItem(name: "multiply", value: "1"),
            URLQueryItem(name: "select_like", value: "0")
        ], auth: auth)
    }

    @MainActor static func isFollowing(mid: Int64, auth: AuthStore) async throws -> Bool {
        guard auth.isLoggedIn, mid > 0 else { return false }
        struct Relation: Decodable { let attribute: Int? }
        let url = try BiliWebCatalog.requestURL("/x/relation", ["fid": String(mid)])
        let request = try BiliAccountAction.request(for: url, auth: auth)
        let data = try await BiliAccountAction.send(request)
        let attr = try JSONDecoder().decode(BiliResponse<Relation>.self, from: data).payload?.attribute ?? 0
        return attr == 2 || attr == 6
    }

    @MainActor static func setFollowing(mid: Int64, follow: Bool, auth: AuthStore) async throws {
        _ = try await BiliAccountAction.post("/x/relation/modify", fields: [
            URLQueryItem(name: "fid", value: String(mid)),
            URLQueryItem(name: "act", value: follow ? "1" : "2"),
            URLQueryItem(name: "re_src", value: "11")
        ], auth: auth)
    }
}
