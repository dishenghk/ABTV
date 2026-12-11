import Foundation

enum BiliAccountAction {
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 12
        return URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }()

    @MainActor static func post(_ path: String, aid: Int64? = nil, fields: [URLQueryItem], auth: AuthStore) async throws -> Data {
        let url = try BiliWebCatalog.requestURL(path, [:])
        var request = try request(for: url, auth: auth)
        let csrf = request.value(forHTTPHeaderField: "Cookie")?
            .components(separatedBy: "; ")
            .first { $0.hasPrefix("bili_jct=") }?
            .dropFirst("bili_jct=".count)
        guard let csrf, !csrf.isEmpty else {
            throw BiliAPIError.apiError(code: -111, message: "登录凭据已失效，请重新登录")
        }
        var form = URLComponents()
        var parameters = fields
        if let aid { parameters.append(URLQueryItem(name: "aid", value: String(aid))) }
        parameters.append(URLQueryItem(name: "csrf", value: String(csrf)))
        form.queryItems = parameters
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = form.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        return try await send(request)
    }

    @MainActor static func request(for url: URL, auth: AuthStore) throws -> URLRequest {
        guard let cookies = auth.cookieHeader(for: url) else { throw BiliWebCatalog.CatalogError.loginRequired }
        var request = URLRequest(url: url)
        request.httpShouldHandleCookies = false
        request.setValue(cookies, forHTTPHeaderField: "Cookie")
        request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        request.setValue("ABTV/1.0", forHTTPHeaderField: "User-Agent")
        return request
    }

    static func send(_ request: URLRequest) async throws -> Data {
        struct Response: Decodable { let code: Int; let message: String? }
        try Task.checkCancellation()
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw BiliAPIError.emptyData }
        guard (200..<300).contains(http.statusCode) else { throw BiliAPIError.httpStatus(http.statusCode) }
        let result = try JSONDecoder().decode(Response.self, from: data)
        guard result.code == 0 else {
            throw BiliAPIError.apiError(code: result.code, message: result.message ?? "操作暂不可用")
        }
        return data
    }
}
