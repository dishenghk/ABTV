import AVFoundation
import SwiftUI

struct VideoDanmakuView: View {
    let player: AVPlayer
    let cid: Int64
    @State private var segment = 1
    @State private var batches: [Int: [BiliDanmaku]] = [:]
    @State private var entries: [Entry] = []
    @State private var viewSize: CGSize = .zero
    @State private var currentTime: Double = 0

    var body: some View {
        GeometryReader { geometry in
            let time = currentTime
            Canvas { context, size in
                let width = size.width
                let height = size.height
                guard width > 0, height > 0, time.isFinite else { return }
                var lower = 0
                var upper = entries.count
                while lower < upper {
                    let middle = (lower + upper) / 2
                    if entries[middle].item.time < time - 14 { lower = middle + 1 } else { upper = middle }
                }
                for entry in entries[lower...] {
                    let age = time - entry.item.time
                    if age < 0 { break }
                    guard age < entry.lifetime else { continue }
                    let x: CGFloat
                    switch entry.item.mode {
                    case 4, 5: x = (width - entry.width) / 2
                    case 6: x = -entry.width + age * entry.speed
                    default: x = width - age * entry.speed
                    }
                    let y = entry.item.mode == 4 ? height - 70 - CGFloat(entry.row) * 52 : 36 + CGFloat(entry.row) * 52
                    let rgb = entry.item.color
                    let color = Color(red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255,
                                      blue: Double(rgb & 255) / 255)
                    let text = Text(entry.item.text).font(.system(size: entry.fontSize, weight: .medium))
                    context.draw(text.foregroundStyle(.black.opacity(0.85)), at: CGPoint(x: x+2, y: y+2), anchor: .topLeading)
                    context.draw(text.foregroundStyle(color), at: CGPoint(x: x, y: y), anchor: .topLeading)
                }
            }
            .onChange(of: geometry.size, initial: true) { _, newSize in
                guard newSize != viewSize else { return }
                viewSize = newSize
                entries = layout(width: newSize.width, height: newSize.height)
            }
        }
        .onChange(of: batches) { _, _ in
            entries = layout(width: viewSize.width, height: viewSize.height)
        }
        .task(id: ObjectIdentifier(player)) {
            let initial = player.currentTime().seconds
            if initial.isFinite, initial >= 0 {
                currentTime = initial
                segment = Int(initial / 360) + 1
            }
            let observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 60), queue: .main) { time in
                let seconds = time.seconds
                guard seconds.isFinite, seconds >= 0 else { return }
                currentTime = seconds
                let nextSegment = Int(seconds / 360) + 1
                if nextSegment != segment { segment = nextSegment }
            }
            defer { player.removeTimeObserver(observer) }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
            }
        }
        .task(id: segment) {
            let window = max(1, segment - 1)...(segment + 1)
            batches = batches.filter { window.contains($0.key) }
            for number in [segment, segment - 1, segment + 1] where number > 0 && batches[number] == nil {
                if let items = try? await BiliDanmaku.segment(cid: cid, index: number), !Task.isCancelled {
                    batches[number] = items
                }
                if Task.isCancelled { return }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private struct Entry {
        let item: BiliDanmaku
        let row: Int
        let width, fontSize, speed, lifetime: CGFloat
    }

    private func layout(width: CGFloat, height: CGFloat) -> [Entry] {
        guard width > 0, height > 0 else { return [] }
        let rows = max(1, Int((height - 100) / 52))
        var free = Array(repeating: -Double.infinity, count: rows)
        var fixed = free
        var previousDirection = Array(repeating: 0, count: rows)
        var result = [Entry]()
        for item in batches.keys.sorted().flatMap({ batches[$0] ?? [] }) {
            let stationary = item.mode == 4 || item.mode == 5
            let direction = stationary ? 0 : (item.mode == 6 ? -1 : 1)
            let candidates = item.mode == 4 ? Array(free.indices.reversed()) : Array(free.indices)
            guard let row = candidates.first(where: {
                (previousDirection[$0] == direction && !stationary ? free[$0] : fixed[$0]) <= item.time
            }) else { continue }
            let fontSize = CGFloat(min(42, max(16, item.size))) * 1.35
            let length = (item.text as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: fontSize, weight: .medium)]).width
            let speed = max(width / 8, (width + length) / 14)
            let lifetime = stationary ? 4.0 : (width + length) / speed
            result.append(Entry(item: item, row: item.mode == 4 ? rows - 1 - row : row,
                                width: length, fontSize: fontSize, speed: speed, lifetime: lifetime))
            previousDirection[row] = direction
            fixed[row] = item.time + lifetime
            free[row] = stationary || speed > width / 8 ? fixed[row] : item.time + (length + 40) / speed
        }
        return result
    }
}
