import Foundation
import XCTest
@testable import ABTV

@MainActor
final class AuthStoreTests: XCTestCase {
    func testCodeRequestFailureAndRetryShowsFreshQRCode() async throws {
        let (auth, _) = makeStore()
        let model = LoginModel()
        StubProtocol.handle = { request, reply in
            XCTAssertEqual(request.timeoutInterval, 8)
            reply(403, [:], "")
        }
        await model.run(with: auth)
        guard case .failed(let reason) = model.phase else { return XCTFail("应显示取码失败原因") }
        XCTAssertTrue(reason.contains("HTTP 403"))
        StubProtocol.handle = { _, reply in
            reply(200, [:], #"{"code":0,"data":{"url":"https://passport.bilibili.com/scan?example=1","qrcode_key":"sample"}}"#)
        }
        let retry = Task { await model.run(with: auth) }
        defer { retry.cancel() }
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            if case .waiting = model.phase { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("重新取码后应显示新二维码")
    }

    func testCodeReportsNetworkFailuresIndividuallyAndOmitsServerMessage() {
        for (code, text): (URLError.Code, String) in [
            (.notConnectedToInternet, "未连接"), (.cannotFindHost, "DNS"),
            (.serverCertificateUntrusted, "安全连接"), (.timedOut, "超时")
        ] {
            let failure = LoginModel.failure(for: URLError(code), polling: false)
            XCTAssertTrue(failure.message.contains(text))
            XCTAssertEqual(failure.code, code.rawValue)
        }
        let rejection = LoginModel.failure(for: BiliAPIError.apiError(code: -412, message: "敏感的服务端原文"), polling: false)
        XCTAssertTrue(rejection.message.contains("-412"))
        XCTAssertFalse(rejection.message.contains("原文"))
        XCTAssertEqual(rejection.code, -412)
        XCTAssertTrue(LoginModel.failure(for: BiliAPIError.emptyData, polling: false).message.contains("二维码数据无效"))
        XCTAssertTrue(LoginModel.failure(for: BiliAPIError.emptyData, polling: true).message.contains("扫码结果无效"))
    }

    func testQRStatusesAndRefreshAfterExpiry() async throws {
        let (auth, _) = makeStore()
        let first = try await generate("first", with: auth)
        XCTAssertEqual(first.url, "https://account.bilibili.com/h5/account-h5/auth/scan-web?test=first")
        let waits = try await poll(86101, auth, first)
        let scanned = try await poll(86090, auth, first)
        let expired = try await poll(86038, auth, first)
        XCTAssertEqual(waits, .waiting)
        XCTAssertEqual(scanned, .scanned)
        XCTAssertEqual(expired, .expired)
        XCTAssertFalse(auth.isLoggedIn)
        let next = try await generate("second", with: auth)
        XCTAssertEqual(next.authCode, "second")
    }

    func testConfirmationCookieSurvivesRelaunchAndProfileExpiryClearsIt() async throws {
        let (auth, storage) = makeStore()
        let code = try await generate("confirm", with: auth)
        StubProtocol.handle = { request, reply in
            XCTAssertEqual(request.url?.query, "qrcode_key=confirm")
            let header = "SESSDATA=sample%2Csession; Domain=.bilibili.com; Path=/; Secure; HttpOnly"
            reply(200, ["Set-Cookie": header], Self.confirmed(uid: 123))
        }
        let result = try await auth.pollTVQRCode(authCode: code.authCode)
        XCTAssertEqual(result, .authenticated)
        XCTAssertTrue(auth.isLoggedIn)
        let (reopened, _) = makeStore(storage)
        XCTAssertTrue(reopened.isLoggedIn)
        XCTAssertEqual(reopened.mid, 123)
        StubProtocol.handle = { request, reply in
            XCTAssertEqual(request.url?.host, "api.bilibili.com")
            XCTAssertEqual(request.url?.path, "/x/web-interface/nav")
            let header = request.value(forHTTPHeaderField: "Cookie") ?? ""
            XCTAssertTrue(header.contains("SESSDATA=sample%2Csession"))
            XCTAssertTrue(header.contains("DedeUserID=123"))
            reply(200, [:], #"{"code":0,"data":{"isLogin":true,"mid":123,"uname":"测试用户","face":"//example.com/face.png","level_info":{"current_level":4}}}"#)
        }
        try await reopened.fetchUserProfile()
        XCTAssertEqual(reopened.userInfo?.name, "测试用户")
        XCTAssertEqual(reopened.userInfo?.level, 4)
        XCTAssertEqual(reopened.userInfo?.face, "https://example.com/face.png")
        XCTAssertEqual(makeStore(storage).0.userInfo, reopened.userInfo)

        StubProtocol.handle = { _, reply in reply(503, [:], "") }
        do {
            try await reopened.fetchUserProfile()
            XCTFail("服务不可用时应返回失败")
        } catch BiliAPIError.httpStatus(503) { }
        XCTAssertTrue(reopened.isLoggedIn)
        StubProtocol.handle = { _, reply in
            reply(200, [:], #"{"code":-101,"message":"账号未登录","data":{"isLogin":false}}"#)
        }
        try await reopened.fetchUserProfile()
        XCTAssertFalse(reopened.isLoggedIn)
        XCTAssertFalse(makeStore(storage).0.isLoggedIn)
    }

    func testLatePollCannotReplaceNewlyAuthenticatedSession() async throws {
        let (auth, storage) = makeStore()
        let previous = try await generate("old", with: auth)
        let received = expectation(description: "旧二维码轮询发出")
        var release: StubProtocol.Reply?
        StubProtocol.handle = { _, reply in
            release = reply
            received.fulfill()
        }
        let late = Task { try await auth.pollTVQRCode(authCode: previous.authCode) }
        await fulfillment(of: [received], timeout: 5)
        let current = try await generate("new", with: auth)
        StubProtocol.handle = { _, reply in reply(200, [:], Self.confirmed(uid: 456)) }
        let status = try await auth.pollTVQRCode(authCode: current.authCode)
        XCTAssertEqual(status, .authenticated)
        release?(200, [:], Self.confirmed(uid: 123))
        do {
            _ = try await late.value
            XCTFail("旧二维码响应应被忽略")
        } catch is CancellationError { }
        XCTAssertEqual(auth.mid, 456)
        XCTAssertEqual(makeStore(storage).0.mid, 456)
    }

    func testExpiredLocalCredentialDoesNotRestore() {
        let storage = MemorySessions()
        storage.session = BiliWebSession(id: UUID(), cookies: ["SESSDATA": "sample"],
                                         expiresAt: .distantPast, profile: nil)
        XCTAssertFalse(makeStore(storage).0.isLoggedIn)
    }

    func testServerExpiryWithEmptyProfileClearsSession() async throws {
        let storage = MemorySessions()
        storage.session = BiliWebSession(id: UUID(), cookies: ["SESSDATA": "sample"], expiresAt: nil, profile: nil)
        let (auth, _) = makeStore(storage)
        XCTAssertTrue(auth.isLoggedIn)
        StubProtocol.handle = { _, reply in
            reply(200, [:], #"{"code":-101,"message":"账号未登录","data":{}}"#)
        }
        try await auth.fetchUserProfile()
        XCTAssertFalse(auth.isLoggedIn)
        XCTAssertNil(storage.session)
    }

    func testKeychainRoundTripReplacementAndRemoval() throws {
        let service = "com.abtv.appletv.web-session.tests.\(UUID().uuidString)"
        let writer = KeychainBiliSessionStorage(service: service)
        let reader = KeychainBiliSessionStorage(service: service)
        defer { try? writer.remove() }
        XCTAssertNil(try reader.load())
        let first = BiliWebSession(id: UUID(), cookies: ["SESSDATA": "sample-first"], expiresAt: nil, profile: nil)
        try writer.save(first)
        XCTAssertEqual(try reader.load()?.id, first.id)
        let next = BiliWebSession(id: UUID(), cookies: ["SESSDATA": "sample-next"], expiresAt: nil, profile: nil)
        try writer.save(next)
        let saved = try XCTUnwrap(reader.load())
        XCTAssertEqual(saved.id, next.id)
        XCTAssertEqual(saved.cookies, next.cookies)
        try reader.remove()
        XCTAssertNil(try writer.load())
    }

    private func makeStore(_ storage: MemorySessions = MemorySessions()) -> (AuthStore, MemorySessions) {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        let client = BiliWebLoginClient(session: URLSession(configuration: config))
        return (AuthStore(client: client, storage: storage), storage)
    }

    private func generate(_ key: String, with auth: AuthStore) async throws -> TVQRCodeAuthData {
        StubProtocol.handle = { request, reply in
            XCTAssertEqual(request.url?.path, "/x/passport-login/web/qrcode/generate")
            reply(200, [:], #"{"code":0,"data":{"url":"https://account.bilibili.com/h5/account-h5/auth/scan-web?test=\#(key)","qrcode_key":"\#(key)"}}"#)
        }
        return try await auth.requestTVQRCode()
    }

    private func poll(_ code: Int, _ auth: AuthStore, _ challenge: TVQRCodeAuthData) async throws -> QRCodePollStatus {
        StubProtocol.handle = { _, reply in
            reply(200, [:], #"{"code":0,"data":{"code":\#(code),"message":"","url":"","timestamp":0,"refresh_token":""}}"#)
        }
        return try await auth.pollTVQRCode(authCode: challenge.authCode)
    }

    nonisolated private static func confirmed(uid: Int) -> String {
        #"{"code":0,"data":{"code":0,"url":"https://passport.biligame.com/crossDomain?DedeUserID=\#(uid)&SESSDATA=sample%2Ccallback","timestamp":1,"refresh_token":"unused"}}"#
    }
}

private final class MemorySessions: BiliSessionStorage {
    var session: BiliWebSession?

    func load() throws -> BiliWebSession? { session }
    func save(_ session: BiliWebSession) throws { self.session = session }
    func remove() throws { session = nil }
}

private final class StubProtocol: URLProtocol {
    typealias Reply = (Int, [String: String], String) -> Void
    static var handle: ((URLRequest, @escaping Reply) -> Void)?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handle = Self.handle, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        handle(request) { status, headers, body in
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: Data(body.utf8))
            self.client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}

