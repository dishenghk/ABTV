import Foundation

struct BiliDanmaku: Equatable {
    var time = 0.0
    var mode = 1
    var size = 25
    var color = 0xffffff
    var text = ""

    static func segment(cid: Int64, index: Int) async throws -> [Self] {
        let url = try BiliWebCatalog.requestURL("/x/v2/dm/list/seg.so", [
            "type": "1", "oid": String(cid), "segment_index": String(index)
        ])
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.httpShouldHandleCookies = false
        request.setValue(BiliWebCatalog.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return [] }
        return try decode(data)
    }

    static func decode(_ data: Data) throws -> [Self] {
        var stream = ProtobufFields(data: data)
        var items = [Self]()
        while let key = try stream.next() {
            guard key == 10 else { try stream.skip(key); continue }
            var element = ProtobufFields(data: try stream.bytes())
            var item = Self()
            while let field = try element.next() {
                switch field {
                case 16: item.time = Double(try element.integer()) / 1000
                case 24: item.mode = try element.integer()
                case 32: item.size = try element.integer()
                case 40: item.color = try element.integer()
                case 58: item.text = String(decoding: try element.bytes(), as: UTF8.self)
                default: try element.skip(field)
                }
            }
            if (1...6).contains(item.mode), !item.text.isEmpty { items.append(item) }
        }
        return items.sorted { $0.time < $1.time }
    }

}

struct ProtobufFields {
    var data: Data
    var index: Data.Index
    init(data: Data) { self.data = data; index = data.startIndex }
    func invalid() -> CocoaError { CocoaError(.fileReadCorruptFile) }
    mutating func next() throws -> Int? { index == data.endIndex ? nil : try integer() }
    mutating func integer() throws -> Int {
        var value: UInt64 = 0
        for shift in stride(from: 0, through: 63, by: 7) {
            guard index < data.endIndex else { throw invalid() }
            let byte = data[index]
            index += 1
            if shift == 63 && byte > 1 { throw invalid() }
            value |= UInt64(byte & 127) << shift
            if byte < 128 { return Int(truncatingIfNeeded: value) }
        }
        throw invalid()
    }
    mutating func bytes() throws -> Data {
        let count = try integer()
        guard count >= 0, count <= data.endIndex - index else { throw invalid() }
        defer { index += count }
        return data[index..<(index + count)]
    }
    mutating func skip(_ key: Int) throws {
        switch key & 7 {
        case 0: _ = try integer()
        case 2: _ = try bytes()
        case 1, 5:
            let width = key & 7 == 1 ? 8 : 4
            guard width <= data.endIndex - index else { throw invalid() }
            index += width
        default: throw invalid()
        }
    }
}
