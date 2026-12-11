import AVFoundation
import UniformTypeIdentifiers

final class CDNMediaLoader: NSObject, AVAssetResourceLoaderDelegate {
    private let urls: [URL]
    private var preferredIndex = 0
    private let source: URL
    private let mime: String
    private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var prefetched: [ClosedRange<Int64>: Task<(Data, Int64), Error>] = [:]
    private final class RangeResponses: NSObject, URLSessionDataDelegate {
        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            let http = response as? HTTPURLResponse
            // An origin ignoring Range can return an entire film for a metadata read.
            completionHandler(http?.statusCode == 200 || response.expectedContentLength > 512 * 1024 ? .cancel : .allow)
        }
    }
    private let session: URLSession
    private static let mediaSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 18
        return URLSession(configuration: config, delegate: RangeResponses(), delegateQueue: nil)
    }()

    init(url: URL, backups: [URL], source: URL, mime: String, session: URLSession? = nil) {
        self.urls = [url] + backups.filter { $0 != url && $0.scheme == "https" && $0.host != nil && $0.user == nil && $0.password == nil }
        self.source = source
        self.mime = mime
        self.session = session ?? Self.mediaSession
    }

    func asset() -> AVURLAsset {
        let local = URL(string: "bili-media://play/" + UUID().uuidString + ".mp4")!
        let asset = AVURLAsset(url: local)
        asset.resourceLoader.setDelegate(self, queue: .main)
        return asset
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        let key = ObjectIdentifier(request)
        guard tasks[key] == nil else { return true }
        tasks[key] = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { tasks[key] = nil }
            do {
                try await fulfill(request)
                if !Task.isCancelled, !request.isCancelled, !request.isFinished { request.finishLoading() }
            } catch {
                if !Task.isCancelled, !request.isCancelled, !request.isFinished { request.finishLoading(with: error) }
            }
        }
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) {
        tasks.removeValue(forKey: ObjectIdentifier(request))?.cancel()
    }

    @MainActor private func fulfill(_ request: AVAssetResourceLoadingRequest) async throws {
        let data = request.dataRequest
        var offset = max(data?.currentOffset ?? 0, data?.requestedOffset ?? 0)
        var end = data.map { $0.requestsAllDataToEndOfResource ? Int64.max : $0.requestedOffset + Int64($0.requestedLength) } ?? 1
        while offset < end {
            try Task.checkCancellation()
            let last = offset + min(512 * 1024, end - offset) - 1
            let (bytes, total) = try await read(offset...last)
            try Task.checkCancellation()
            guard !request.isFinished, !request.isCancelled else { return }
            if let info = request.contentInformationRequest {
                info.contentType = UTType(mimeType: mime)?.identifier ?? UTType.mpeg4Movie.identifier
                info.contentLength = total
                info.isByteRangeAccessSupported = true
            }
            data?.respond(with: bytes)
            offset += Int64(bytes.count)
            end = min(end, total)
        }
    }

    @MainActor func read(_ range: ClosedRange<Int64>) async throws -> (Data, Int64) {
        try Task.checkCancellation()
        if let (span, request) = prefetched.first(where: { $0.key.contains(range.lowerBound) }),
           let (bytes, total) = try? await request.value {
            try Task.checkCancellation()
            let start = Int(range.lowerBound - span.lowerBound)
            if start < bytes.count {
                let count = Int(min(Int64(bytes.count - start), range.upperBound - range.lowerBound + 1))
                return (bytes.subdata(in: start..<(start + count)), total)
            }
        }
        return try await loadRange(range)
    }

    @MainActor func preload(_ range: ClosedRange<Int64>) async {
        guard !Task.isCancelled, prefetched[range] == nil else { return }
        let request = Task { try await loadRange(range) }
        prefetched[range] = request
        do {
            _ = try await withTaskCancellationHandler { try await request.value } onCancel: { request.cancel() }
        } catch {
            prefetched.removeValue(forKey: range)
        }
    }

    @MainActor private func loadRange(_ range: ClosedRange<Int64>) async throws -> (Data, Int64) {
        let (bytes, response) = try await fetch(range: "bytes=\(range.lowerBound)-\(range.upperBound)")
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard http.statusCode == 206 else { throw BiliAPIError.httpStatus(http.statusCode) }
        let fields = (http.value(forHTTPHeaderField: "Content-Range") ?? "")
            .split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "/" })
        guard fields.count == 4, fields[0] == "bytes", Int64(fields[1]) == range.lowerBound,
              let last = Int64(fields[2]), let total = Int64(fields[3]), last < total, last <= range.upperBound,
              !bytes.isEmpty, Int64(bytes.count) == last - range.lowerBound + 1 else {
            throw URLError(.badServerResponse)
        }
        return (bytes, total)
    }

    @MainActor private func fetch(range: String) async throws -> (Data, URLResponse) {
        let first = preferredIndex
        for offset in urls.indices {
            try Task.checkCancellation()
            let index = (first + offset) % urls.count
            var request = URLRequest(url: urls[index], timeoutInterval: 4)
            request.setValue(range, forHTTPHeaderField: "Range")
            request.setValue(source.absoluteString, forHTTPHeaderField: "Referer")
            request.setValue(BiliWebCatalog.userAgent, forHTTPHeaderField: "User-Agent")
            do {
                let response = try await session.data(for: request)
                if let http = response.1 as? HTTPURLResponse, (500..<600).contains(http.statusCode), offset + 1 < urls.count { continue }
                preferredIndex = index
                return response
            } catch let error as URLError {
                let transient: [URLError.Code] = [.timedOut, .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .networkConnectionLost]
                if !transient.contains(error.code) || offset + 1 == urls.count { throw error }
            }
        }
        throw URLError(.resourceUnavailable)
    }
}
