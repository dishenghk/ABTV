import XCTest
@testable import ABTV

final class CDNMediaLoaderTests: XCTestCase {
    @MainActor func testPlaybackJoinsAnOverlappingPreloadAndReusesItsBytes() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RangeProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let url = try XCTUnwrap(URL(string: "https://media.example.test/track"))
        let loader = CDNMediaLoader(url: url, backups: [], source: url, mime: "video/mp4", session: session)
        let first = expectation(description: "CDN received a single range request")
        first.assertForOverFulfill = true
        RangeProtocol.didRequest = { first.fulfill() }
        defer { RangeProtocol.didRequest = nil }
        let preload = Task { await loader.preload(0...7) }
        await fulfillment(of: [first], timeout: 3)
        let (overlap, size) = try await loader.read(2...5)
        await preload.value
        XCTAssertEqual(overlap, Data("cdef".utf8))
        XCTAssertEqual(size, 8)
        let (tail, _) = try await loader.read(6...7)
        XCTAssertEqual(tail, Data("gh".utf8))
    }
}

private final class RangeProtocol: URLProtocol {
    static var didRequest: (() -> Void)?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.didRequest?()
        XCTAssertEqual(request.value(forHTTPHeaderField: "Range"), "bytes=0-7")
        let response = HTTPURLResponse(url: request.url!, statusCode: 206, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Range": "bytes 0-7/8"])!
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.15) {
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: Data("abcdefgh".utf8))
            self.client?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() {}
}
