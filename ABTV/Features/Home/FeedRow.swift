import SwiftUI

struct FeedRow: View {
    let item: VideoCardItem
    let selected: Bool
    let focused: Bool
    let playing: Bool
    var fallbackTag: String? = nil
    private let pink = Color(red: 1, green: 97 / 255, blue: 134 / 255)

    var body: some View {
        let tag = showsMetadata ? item.feedRow?.tag : nil
        let caption = visibleCaption
        let icon = !caption.isEmpty && !playing && tag == nil ? captionIcon : nil
        let hasCaption = !caption.isEmpty || tag != nil
        HStack(spacing: 0) {
            Group {
                if let covers = item.feedRow?.collectionCovers, !covers.isEmpty {
                    FeedCollectionCover(covers: covers)
                } else {
                    AsyncImage(url: URL(string: item.coverURL)) { phase in
                        if let image = phase.image { image.resizable().scaledToFill() }
                        else { Color(white: 0.17) }
                    }
                }
            }
            .frame(width: 272, height: 153)
            .overlay(alignment: .topTrailing) {
                if let url = item.cornerMarkURL.flatMap(URL.init(string:)) {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFit().frame(height: 30)
                        }
                    }
                    .padding(.top, 10)
                    .accessibilityHidden(true)
                }
            }
            .clipped()
            VStack(alignment: .leading, spacing: 0) {
                if selected {
                    FeedPlayingTitle(title: item.title, playing: playing)
                        .font(.system(size: 28, weight: .bold)).foregroundStyle(pink)
                        .lineSpacing(5)
                        .lineLimit(compact || hasCaption ? 2 : 3)
                } else {
                    Text(item.title)
                        .font(.system(size: 28)).foregroundStyle(.white.opacity(0.7))
                        .lineSpacing(5)
                        .lineLimit(compact || hasCaption ? 2 : 3)
                }
                if hasCaption {
                    if compact { Color.clear.frame(height: 10) }
                    else { Spacer(minLength: 4) }
                    HStack(spacing: 10) {
                        if let tag {
                            Text(tag.text).font(.system(size: 18))
                                .foregroundStyle(tagColor(tag.textColor))
                                .padding(.horizontal, 5)
                                .frame(height: 28)
                                .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(tagColor(tag.borderColor), lineWidth: 1) }
                        } else if let icon {
                            AsyncImage(url: icon) { phase in
                                if let image = phase.image { image.resizable().scaledToFill() }
                            }
                            .frame(width: 30, height: 30)
                            .clipShape(Circle())
                        }
                        if !caption.isEmpty {
                            Text(caption).font(.system(size: 22)).foregroundStyle(.white.opacity(0.4))
                                .accessibilityIdentifier("feed.caption." + item.id)
                        }
                    }.lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: compact ? .leading : .topLeading)
            .padding(.horizontal, 24)
            .padding(.top, compact ? (hasCaption ? 10 : 0) : 20)
            .padding(.bottom, compact ? 0 : 17)
        }
        .frame(width: 630, height: 153)
        .background(Color(white: 33 / 255))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .frame(width: 648, height: 171)
        .overlay {
            if focused {
                RoundedRectangle(cornerRadius: 12).strokeBorder(Color(white: 238 / 255), lineWidth: 5)
            }
        }
        .contentShape(Rectangle())
    }

    var visibleCaption: String {
        guard showsMetadata else { return "" }
        if let row = item.feedRow {
            return row.caption.isEmpty && row.tag == nil ? fallbackTag ?? "" : row.caption
        }
        if let fallbackTag, !fallbackTag.isEmpty { return fallbackTag }
        return [item.publishedDateText, item.subtitle, item.authorName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? ""
    }

    var accessibilityValue: String {
        if playing { return "正在播放" }
        guard showsMetadata else { return "" }
        return [item.feedRow?.tag?.text, visibleCaption].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "，")
    }

    private var compact: Bool {
        guard let row = item.feedRow, row.usesCompactTitle else { return false }
        // Category badges such as “已关注” use the regular layout on unselected cards.
        return playing || row.tag == nil || row.tag?.isFeedLabel == true
    }

    private var showsMetadata: Bool {
        if compact { return focused && (!playing || item.feedRow?.tag != nil) }
        return !playing
    }

    private var captionIcon: URL? {
        let icon = item.feedRow?.iconURL ?? item.authorFace
        guard let url = URL(string: icon), url.scheme == "https" else { return nil }
        return url
    }

    private func tagColor(_ raw: String?) -> Color {
        guard let raw, raw.hasPrefix("#"), raw.count == 7,
              let value = UInt32(raw.dropFirst(), radix: 16) else {
            return Color(red: 233 / 255, green: 101 / 255, blue: 58 / 255)
        }
        return Color(red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255,
                     blue: Double(value & 255) / 255)
    }

}

struct FeedCollectionCover: View {
    let covers: [String]

    // PuzzleView lays out its covers on a 1920 × 1080 canvas, including the cropped outer columns.
    static func frames(count: Int) -> [CGRect] {
        func row(_ count: Int, x: Int, y: Int, width: Int, height: Int, gap: Int) -> [CGRect] {
            (0..<count).map { CGRect(x: x + $0 * (width + gap), y: y, width: width, height: height) }
        }
        switch count {
        case 4:
            return [50, 555].flatMap { row(2, x: 101, y: $0, width: 844, height: 475, gap: 30) }
        case 8:
            return row(3, x: 230, y: 50, width: 460, height: 260, gap: 40)
                + row(2, x: 230, y: 340, width: 710, height: 400, gap: 40)
                + row(3, x: 230, y: 770, width: 460, height: 260, gap: 40)
        case 12:
            return row(4, x: -242, y: 51, width: 544, height: 306, gap: 30)
                + row(4, x: -81, y: 387, width: 544, height: 306, gap: 30)
                + row(4, x: -242, y: 723, width: 544, height: 306, gap: 30)
        default: return []
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let scaleX = geometry.size.width / 1920
            let scaleY = geometry.size.height / 1080
            ZStack(alignment: .topLeading) {
                ForEach(Array(Self.frames(count: covers.count).enumerated()), id: \.offset) { index, rect in
                    AsyncImage(url: URL(string: covers[index])) { phase in
                        if let image = phase.image { image.resizable().scaledToFill() }
                    }
                    .frame(width: rect.width * scaleX, height: rect.height * scaleY)
                    .clipShape(RoundedRectangle(cornerRadius: 2))
                    .offset(x: rect.minX * scaleX, y: rect.minY * scaleY)
                }
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

private struct FeedPlayingTitle: View {
    let title: String
    let playing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Procedurally rendered 24-frame equalizer loop. The first line reserves 30 points for its 20-point badge.
    private static let frames: [Image] = {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 30, height: 20))
        let color = UIColor(red: 1, green: 97 / 255.0, blue: 134 / 255.0, alpha: 1)
        let phases: [Double] = [0.0, 2.1, 4.2]
        return (0..<24).map { frame in
            let theta = Double(frame) / 24.0 * 2.0 * .pi
            let image = renderer.image { ctx in
                color.setFill()
                for (bar, phase) in phases.enumerated() {
                    let level = 0.28 + 0.72 * (0.5 + 0.5 * sin(theta + phase))
                    let barHeight = max(4.0, 16.0 * level)
                    let rect = CGRect(x: CGFloat(bar) * 7.0 + 1.0, y: 18.0 - barHeight, width: 4.0, height: barHeight)
                    UIBezierPath(roundedRect: rect, cornerRadius: 2).fill()
                }
            }
            return Image(uiImage: image).renderingMode(.original)
        }
    }()

    var body: some View {
        let animate = playing && !reduceMotion
        TimelineView(.animation(minimumInterval: 1 / 24, paused: !animate)) { tick in
            let frame = animate ? Int(tick.date.timeIntervalSinceReferenceDate * 24) % 24 : 0
            if Self.frames.indices.contains(frame) {
                (Text(Self.frames[frame]) + Text(title)).accessibilityLabel(title)
            } else { Text(title) }
        }
    }
}
