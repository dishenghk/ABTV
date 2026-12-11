import AVFoundation
import Network

/// Exposes the selected CDN tracks as on-demand HLS fragments on the device loopback.
@MainActor
final class IndexedPlaybackSource {
    struct Track {
        let index: DASHFragmentIndex
        let loader: CDNMediaLoader
        let mime: String

        init?(_ stream: TVPlayURLResponse.DashStream, mime: String, origin: URL) async throws {
            guard let url = stream.preferredURL.flatMap(URL.init(string:)),
                  let indexRange = DASHFragmentIndex.byteRange(stream.segmentBase?.indexRange),
                  indexRange.upperBound - indexRange.lowerBound < 512 * 1024,
                  let initialization = DASHFragmentIndex.byteRange(stream.segmentBase?.initialization) else { return nil }
            let loader = CDNMediaLoader(url: url, backups: (stream.backupUrl ?? []).compactMap(URL.init(string:)),
                                        source: origin, mime: mime)
            let (data, total) = try await loader.read(indexRange)
            guard let index = DASHFragmentIndex(sidx: data, range: indexRange, initialization: initialization, total: total) else { return nil }
            self.index = index
            self.loader = loader
            self.mime = mime
        }

        @MainActor func preloadBeginning() async {
            let initialization = index.initialization
            await loader.preload(initialization.lowerBound...min(initialization.upperBound, initialization.lowerBound + 64 * 1024 - 1))
            if let first = index.fragments.first?.bytes {
                await loader.preload(first.lowerBound...min(first.upperBound, first.lowerBound + 512 * 1024 - 1))
            }
        }
    }

    private let listener: NWListener
    private let token = UUID().uuidString
    private let master: Data
    private let video: Track
    private let audio: Track
    private var preload: Task<Void, Never>?
    private static var retentionKey: UInt8 = 0

    static func item(video: TVPlayURLResponse.DashStream, audio: TVPlayURLResponse.DashStream, origin: URL) async throws -> AVPlayerItem? {
        async let picture = Track(video, mime: "video/mp4", origin: origin)
        async let sound = Track(audio, mime: "audio/mp4", origin: origin)
        guard case let (videoTrack?, audioTrack?) = try await (picture, sound) else { return nil }
        let codecList = [video.codecs, audio.codecs].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ",")
        let source = try IndexedPlaybackSource(video: videoTrack, audio: audioTrack,
                                               bandwidth: max(video.bandwidth ?? 0, 1_000_000) + (audio.bandwidth ?? 192_000),
                                               codecs: codecList)
        let url = try await source.start()
        let item = AVPlayerItem(url: url)
        objc_setAssociatedObject(item, &retentionKey, source, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return item
    }

    static func isIndexed(_ item: AVPlayerItem) -> Bool {
        objc_getAssociatedObject(item, &retentionKey) is IndexedPlaybackSource
    }

    static func preloadBeginning(of item: AVPlayerItem) {
        guard let source = objc_getAssociatedObject(item, &retentionKey) as? IndexedPlaybackSource,
              source.preload == nil else { return }
        source.preload = Task(priority: .utility) { [video = source.video, audio = source.audio] in
            async let picture: Void = video.preloadBeginning()
            async let sound: Void = audio.preloadBeginning()
            _ = await (picture, sound)
        }
    }

    private init(video: Track, audio: Track, bandwidth: Int, codecs: String = "") throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        self.video = video
        self.audio = audio
        let codecAttribute = codecs.isEmpty ? "" : ",CODECS=\"\(codecs)\""
        self.master = Data("""
        #EXTM3U
        #EXT-X-VERSION:7
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",NAME="音频",DEFAULT=YES,AUTOSELECT=YES,URI="audio/list.m3u8"
        #EXT-X-STREAM-INF:BANDWIDTH=\(bandwidth)\(codecAttribute),AUDIO="audio"
        video/list.m3u8

        """.utf8)
    }

    deinit {
        preload?.cancel()
        listener.cancel()
    }

    private func start() async throws -> URL {
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { connection.cancel(); return }
            connection.start(queue: .main)
            Task { @MainActor in self.receive(connection, header: Data()) }
        }
        let listener = self.listener
        let port: NWEndpoint.Port = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                listener.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        guard let port = listener.port else { return }
                        listener.stateUpdateHandler = nil
                        continuation.resume(returning: port)
                    case .failed(let error):
                        listener.stateUpdateHandler = nil
                        continuation.resume(throwing: error)
                    case .cancelled:
                        listener.stateUpdateHandler = nil
                        continuation.resume(throwing: CancellationError())
                    default: break
                    }
                }
                listener.start(queue: .main)
            }
        } onCancel: { listener.cancel() }
        return URL(string: "http://127.0.0.1:\(port.rawValue)/\(token)/master.m3u8")!
    }

    private func receive(_ connection: NWConnection, header: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] bytes, _, complete, error in
            guard let self, let bytes, error == nil, header.count + bytes.count <= 16384 else { connection.cancel(); return }
            let data = header + bytes
            if let text = String(data: data, encoding: .utf8), text.contains("\r\n\r\n") {
                let task = Task { await self.respond(connection, request: text) }
                connection.stateUpdateHandler = { state in
                    if case .failed = state { task.cancel() }
                    if case .cancelled = state { task.cancel() }
                }
            } else if complete { connection.cancel() }
            else { Task { @MainActor in self.receive(connection, header: data) } }
        }
    }

    static func requestedRange(_ header: String, length: Int64) -> ClosedRange<Int64>? {
        let value = header.trimmingCharacters(in: .whitespaces).lowercased()
        guard length > 0, value.hasPrefix("bytes=") else { return nil }
        let bounds = value.dropFirst(6).split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard bounds.count == 2 else { return nil }
        if bounds[0].isEmpty {
            guard let suffix = Int64(bounds[1]), suffix > 0 else { return nil }
            return (length - min(length, suffix))...(length - 1)
        }
        guard let from = Int64(bounds[0]), from >= 0, from < length,
              let to = bounds[1].isEmpty ? length - 1 : Int64(bounds[1]), to >= from else { return nil }
        return from...min(to, length - 1)
    }

    private func respond(_ connection: NWConnection, request: String) async {
        defer { connection.stateUpdateHandler = nil; connection.cancel() }
        let lines = request.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        let path = first.count == 3 ? String(first[1]).components(separatedBy: "/") : []
        do {
            guard first.count == 3, first[0] == "GET" || first[0] == "HEAD", path.count >= 3, path[0].isEmpty, path[1] == token else {
                try await send(Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8), to: connection)
                return
            }
            let head = first[0] == "HEAD"
            let track = path.count == 4 ? (path[2] == "video" ? video : path[2] == "audio" ? audio : nil) : nil
            let playlist: Data?
            if path.count == 3, path[2] == "master.m3u8" { playlist = master }
            else if let track, path[3] == "list.m3u8" { playlist = Data(track.index.playlist.utf8) }
            else { playlist = nil }
            if let playlist {
                let header = "HTTP/1.1 200 OK\r\nContent-Type: application/vnd.apple.mpegurl\r\nContent-Length: \(playlist.count)\r\nConnection: close\r\n\r\n"
                try await send(Data(header.utf8) + (head ? Data() : playlist), to: connection)
                return
            }
            guard let track else { throw URLError(.fileDoesNotExist) }
            let range: ClosedRange<Int64>
            if path[3] == "init.mp4" { range = track.index.initialization }
            else if path[3].hasSuffix(".m4s"), let i = Int(path[3].dropLast(4)), track.index.fragments.indices.contains(i) {
                range = track.index.fragments[i].bytes
            } else { throw URLError(.fileDoesNotExist) }
            let length = range.upperBound - range.lowerBound + 1
            var relative = Int64(0)...(length - 1)
            var status = "200 OK"
            var contentRange = ""
            if let line = lines.first(where: { $0.lowercased().hasPrefix("range:") }) {
                guard let requested = Self.requestedRange(String(line.dropFirst(6)), length: length) else {
                    try await send(Data("HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(length)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8), to: connection)
                    return
                }
                relative = requested
                status = "206 Partial Content"
                contentRange = "Content-Range: bytes \(relative.lowerBound)-\(relative.upperBound)/\(length)\r\n"
            }
            let count = relative.upperBound - relative.lowerBound + 1
            let header = "HTTP/1.1 \(status)\r\nContent-Type: \(track.mime)\r\nAccept-Ranges: bytes\r\n\(contentRange)Content-Length: \(count)\r\nConnection: close\r\n\r\n"
            if head {
                try await send(Data(header.utf8), to: connection)
                return
            }
            var offset = range.lowerBound + relative.lowerBound
            let end = range.lowerBound + relative.upperBound
            while offset <= end {
                try Task.checkCancellation()
                let last = offset + min(end - offset, 512 * 1024 - 1)
                let data: Data
                do { (data, _) = try await track.loader.read(offset...last) }
                catch {
                    if offset == range.lowerBound + relative.lowerBound {
                        let status: Int
                        if case BiliAPIError.httpStatus(let code) = error, (400...599).contains(code) { status = code }
                        else { status = 502 }
                        try await send(Data("HTTP/1.1 \(status) Error\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8), to: connection)
                    }
                    return
                }
                if offset == range.lowerBound + relative.lowerBound { try await send(Data(header.utf8), to: connection) }
                try await send(data, to: connection)
                offset += Int64(data.count)
            }
        } catch { return }
    }

    private func send(_ data: Data, to connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            })
        }
    }
}
