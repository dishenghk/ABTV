import SwiftUI

struct CatalogVideoCard: View {
    enum Style {
        case featured, compact, standard, seriesIndex

        var size: CGSize {
            switch self {
            case .featured: CGSize(width: 870, height: 418)
            case .compact: CGSize(width: 426, height: 248)
            case .standard, .seriesIndex: CGSize(width: 338, height: 198)
            }
        }
    }

    let item: VideoCardItem
    let style: Style
    let focused: Bool

    private var indexFocused: Bool { style == .seriesIndex && focused }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Color(white: 49 / 255)
                AsyncImage(url: URL(string: item.coverURL)) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    }
                }
                .frame(width: style.size.width - 18, height: style.size.height - 18)
                .clipped()
            }
            .overlay(alignment: .bottomLeading) {
                if style == .featured || style == .compact {
                    Text(item.title(focused: focused))
                        .font(.system(size: 28, weight: .bold))
                        .lineLimit(1)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(LinearGradient(colors: [.clear, .black.opacity(0.7)],
                                                   startPoint: .top, endPoint: .bottom))
                } else if !item.durationText.isEmpty, item.durationSeconds > 0 {
                    Text(item.durationText)
                        .font(.system(size: 18))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .frame(height: 30)
                        .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4))
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .overlay(alignment: .topTrailing) {
                if let url = item.cornerMarkURL.flatMap(URL.init(string:)) {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFit()
                                .frame(maxWidth: 122, maxHeight: 40, alignment: .trailing)
                        }
                    }
                    .padding(.top, 10)
                }
            }
            .frame(width: style.size.width - 18, height: style.size.height - 18)
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 8,
                                               bottomLeadingRadius: indexFocused ? 0 : 8,
                                               bottomTrailingRadius: indexFocused ? 0 : 8,
                                               topTrailingRadius: 8))
            .padding(9)
            .overlay {
                if focused {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(.white, lineWidth: 5)
                }
            }

            if style == .seriesIndex {
                let titleColor = indexFocused ? Color(white: 33 / 255) : Color(white: 238 / 255).opacity(0.7)
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.title(focused: focused))
                        .font(.system(size: indexFocused ? 28 / 1.1 : 28, weight: indexFocused ? .bold : .regular))
                        .foregroundStyle(titleColor)
                        .lineLimit(2)
                    if let date = item.publishedDateText, !date.isEmpty { Text(date) }
                    if let subtitle = item.subtitle(focused: focused), !subtitle.isEmpty { Text(subtitle) }
                }
                .font(.system(size: indexFocused ? 22 / 1.1 : 22))
                .lineLimit(1)
                .foregroundStyle(indexFocused ? Color(white: 33 / 255).opacity(0.7) : Color(white: 238 / 255).opacity(0.4))
                .padding(.horizontal, indexFocused ? 16 / 1.1 : 0)
                .padding(.vertical, indexFocused ? 16 / 1.1 : 16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(indexFocused ? Color(white: 227 / 255) : .clear,
                            in: UnevenRoundedRectangle(bottomLeadingRadius: 8, bottomTrailingRadius: 8))
                .padding(.horizontal, 9)
                .padding(.top, -9)
            } else if style == .standard {
                VStack(alignment: .leading, spacing: 10) {
                    Text(item.title(focused: focused))
                        .font(.system(size: 28))
                        .foregroundStyle(.white.opacity(focused ? 1 : 0.7))
                        .lineLimit(2, reservesSpace: true)
                        .lineSpacing(5)
                    if let subtitle = item.subtitle(focused: focused), !subtitle.isEmpty {
                        Text(subtitle)
                    } else if !item.authorName.isEmpty {
                        Text(item.authorName)
                    }
                }
                .font(.system(size: 22))
                .lineLimit(1)
                .foregroundStyle(.white.opacity(0.5))
                .padding(.horizontal, 9)
                .padding(.top, 7)
            }
        }
        .frame(width: style.size.width, alignment: .leading)
        .contentShape(Rectangle())
        .scaleEffect(indexFocused ? 1.1 : 1)
        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: indexFocused)
    }
}
