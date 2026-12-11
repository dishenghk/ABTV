import Foundation

struct DASHFragmentIndex {
    struct Fragment {
        let bytes: ClosedRange<Int64>
        let seconds: Double
    }

    let initialization: ClosedRange<Int64>
    let fragments: [Fragment]

    static func byteRange(_ value: String?) -> ClosedRange<Int64>? {
        guard let value else { return nil }
        let fields = value.components(separatedBy: "-")
        guard fields.count == 2, let first = Int64(fields[0]), let last = Int64(fields[1]),
              first >= 0, last >= first, last < Int64.max else { return nil }
        return first...last
    }

    init?(sidx: Data, range: ClosedRange<Int64>, initialization: ClosedRange<Int64>, total: Int64) {
        var cursor = 0
        func integer(_ count: Int) -> UInt64? {
            guard cursor + count <= sidx.count else { return nil }
            defer { cursor += count }
            return sidx[cursor..<(cursor + count)].reduce(0) { $0 << 8 | UInt64($1) }
        }
        guard initialization.upperBound < range.lowerBound, range.upperBound < total,
              Int64(sidx.count) == range.upperBound - range.lowerBound + 1,
              integer(4) == UInt64(sidx.count), integer(4) == 0x73696478,
              let version = integer(1), version <= 1, integer(3) != nil, integer(4) != nil,
              let timescale = integer(4), timescale > 0 else { return nil }
        let width = version == 0 ? 4 : 8
        guard integer(width) != nil, let firstOffset = integer(width),
              firstOffset < UInt64(total - range.upperBound),
              integer(2) != nil, let count = integer(2), count > 0,
              Int(count) * 12 == sidx.count - cursor else { return nil }
        var offset = range.upperBound + 1 + Int64(firstOffset)
        var fragments = [Fragment]()
        for _ in 0..<count {
            guard let size = integer(4), size > 0, size < 0x80000000,
                  let duration = integer(4), duration > 0, integer(4) != nil,
                  Int64(size) <= total - offset else { return nil }
            let end = offset + Int64(size)
            fragments.append(Fragment(bytes: offset...(end - 1), seconds: Double(duration) / Double(timescale)))
            offset = end
        }
        self.initialization = initialization
        self.fragments = fragments
    }

    var playlist: String {
        let longest = fragments.map(\.seconds).max() ?? 1
        var lines = ["#EXTM3U", "#EXT-X-VERSION:7", "#EXT-X-TARGETDURATION:\(Int(ceil(longest)))",
                     "#EXT-X-PLAYLIST-TYPE:VOD", "#EXT-X-MEDIA-SEQUENCE:0", "#EXT-X-MAP:URI=\"init.mp4\""]
        for (number, fragment) in fragments.enumerated() {
            lines.append("#EXTINF:\(fragment.seconds),")
            lines.append("\(number).m4s")
        }
        lines.append("#EXT-X-ENDLIST")
        return lines.joined(separator: "\n") + "\n"
    }
}
