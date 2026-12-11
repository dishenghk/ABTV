import Foundation

struct BiliWebLoginClient {
    enum PollResult {
        case waiting, scanned, expired, confirmed(BiliWebSession)
    }

    private let session: URLSession
    private let passport = URL(string: "https://passport.bilibili.com/x/passport-login/web/qrcode/")!
    private let nav = URL(string: "https://api.bilibili.com/x/web-interface/nav")!

    init(session: URLSession? = nil) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 10
        configuration.waitsForConnectivity = false
        self.session = session ?? URLSession(configuration: configuration)
    }

    func generateCode() async throws -> TVQRCodeAuthData {
        struct Payload: Decodable {
            let url: String
            let qrcodeKey: String
        }
        let (value, _): (Payload, HTTPURLResponse) = try await fetch(passport.appendingPathComponent("generate"))
        guard !value.qrcodeKey.isEmpty, let destination = URL(string: value.url),
              destination.scheme == "https", let host = destination.host,
              host == "bilibili.com" || host.hasSuffix(".bilibili.com") else { throw BiliAPIError.invalidURL }
        return TVQRCodeAuthData(url: value.url, authCode: value.qrcodeKey)
    }

    func poll(code: String) async throws -> PollResult {
        struct Payload: Decodable {
            let code: Int
            let message: String?
            let url: String?
        }
        let url = passport.appendingPathComponent("poll").appending(queryItems: [
            URLQueryItem(name: "qrcode_key", value: code)
        ])
        let (value, response): (Payload, HTTPURLResponse) = try await fetch(url)
        switch value.code {
        case 86101: return .waiting
        case 86090: return .scanned
        case 86038: return .expired
        case 0:
            return .confirmed(try Self.loginSession(response: response, callback: value.url))
        default:
            throw BiliAPIError.apiError(code: value.code, message: value.message ?? "扫码登录失败")
        }
    }

    func profile(for account: BiliWebSession) async throws -> BiliUserInfo {
        struct Profile: Decodable {
            let isLogin: Bool
            let mid: Int64?
            let uname: String?
            let face: String?
            let levelInfo: LevelInfo?
            let vipStatus: Int?
            let vipLabel: Label?

            struct LevelInfo: Decodable { let currentLevel: Int? }
            struct Label: Decodable { let text: String? }
        }
        let (value, _): (Profile, HTTPURLResponse) = try await fetch(nav, account: account)
        guard value.isLogin else { throw BiliAPIError.apiError(code: -101, message: "登录已过期") }
        guard let mid = value.mid, let name = value.uname else { throw BiliAPIError.emptyData }
        return BiliUserInfo(mid: mid, name: name, face: normalizeImageURL(value.face),
                            level: value.levelInfo?.currentLevel, vipStatus: value.vipStatus,
                            vipLabelText: value.vipLabel?.text)
    }

    private func fetch<Payload: Decodable>(
        _ url: URL, account: BiliWebSession? = nil
    ) async throws -> (Payload, HTTPURLResponse) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.httpShouldHandleCookies = false
        request.setValue("ABTV/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        request.setValue(account?.cookieHeader(for: url), forHTTPHeaderField: "Cookie")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw BiliAPIError.emptyData }
        guard (200..<300).contains(http.statusCode) else { throw BiliAPIError.httpStatus(http.statusCode) }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let envelope: BiliResponse<Payload>
        do {
            envelope = try decoder.decode(BiliResponse<Payload>.self, from: data)
        } catch {
            throw BiliAPIError.decoding(error)
        }
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.displayMessage)
        }
        guard let payload = envelope.payload else { throw BiliAPIError.emptyData }
        return (payload, http)
    }

    static func loginSession(response: HTTPURLResponse, callback: String?) throws -> BiliWebSession {
        guard let url = response.url, url.host == "passport.bilibili.com", url.scheme == "https" else {
            throw BiliAPIError.invalidURL
        }
        let acceptedNames: Set<String> = ["SESSDATA", "bili_jct", "DedeUserID", "DedeUserID__ckMd5", "sid"]
        var cookies: [String: String] = [:]
        var expiresAt: Date?
        if let headers = response.allHeaderFields as? [String: String] {
            for cookie in HTTPCookie.cookies(withResponseHeaderFields: headers, for: url)
                where acceptedNames.contains(cookie.name) {
                cookies[cookie.name] = cookie.value
                if cookie.name == "SESSDATA" { expiresAt = cookie.expiresDate }
            }
        }
        // Some passport responses also supply the session in the redirect query.
        // Keep the wire representation of cookie values (including percent escapes).
        if let callback, let components = URLComponents(string: callback), components.scheme == "https",
           let host = components.host, ["passport.bilibili.com", "passport.biligame.com"].contains(host) {
            for field in components.percentEncodedQueryItems ?? [] where acceptedNames.contains(field.name) {
                if cookies[field.name] == nil { cookies[field.name] = field.value }
            }
        }
        let allowedBytes = CharacterSet(charactersIn: "!#$%&'()*+-./0123456789:<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[]^_\u{0060}abcdefghijklmnopqrstuvwxyz{|}~")
        cookies = cookies.filter { !$0.value.isEmpty && $0.value.unicodeScalars.allSatisfy(allowedBytes.contains) }
        let account = BiliWebSession(id: UUID(), cookies: cookies, expiresAt: expiresAt, profile: nil)
        guard account.hasCredential else { throw BiliAPIError.emptyData }
        return account
    }
}
