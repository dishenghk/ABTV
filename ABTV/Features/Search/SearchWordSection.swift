import SwiftUI

struct SearchWord: Decodable, Identifiable {
    let keyword: String
    let cornermarkUrl: String?
    var id: String { keyword }

    init(_ keyword: String) {
        self.keyword = keyword
        cornermarkUrl = nil
    }

    static func unique(_ words: [Self]) -> [Self] {
        var seen = Set<String>()
        return words.filter { !$0.keyword.isEmpty && seen.insert($0.keyword).inserted }
    }
}

struct SearchWordSection<Actions: View>: View {
    let title: String
    let words: [SearchWord]
    let select: (String) -> Void
    @ViewBuilder var actions: () -> Actions
    @FocusState private var focusedWord: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            HStack(spacing: 20) {
                Text(title)
                    .foregroundStyle(.white.opacity(0.4))
                    .font(.system(size: 36, weight: .bold))
                Spacer()
                actions().buttonStyle(SearchPillStyle())
            }
            .frame(height: 50)
            .padding(.leading, 60)
            .padding(.trailing, 85)

            if !words.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(340), spacing: 50), count: 3),
                          alignment: .leading, spacing: 0) {
                    ForEach(words) { word in
                        let focused = focusedWord == word.keyword
                        Button {
                            select(word.keyword)
                        } label: {
                            HStack(spacing: 10) {
                                Text(word.keyword).lineLimit(1)
                                if let mark = word.cornermarkUrl, !mark.isEmpty,
                                   let name = URL(string: normalizeImageURL(mark)) {
                                    AsyncImage(url: name) { image in image.resizable().scaledToFit() }
                                        placeholder: { Color.clear }
                                        .frame(width: 28, height: 28)
                                        .accessibilityHidden(true)
                                }
                            }
                            .font(.system(size: 28))
                            .padding(.horizontal, 20)
                            .frame(width: 340, height: 80, alignment: .leading)
                            .foregroundStyle(focused ? Color(red: 1, green: 77 / 255, blue: 131 / 255) : .white.opacity(0.7))
                            .background(focused ? Color(white: 238 / 255) : .clear, in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(BareTVButtonStyle())
                        .focusEffectDisabled()
                        .focused($focusedWord, equals: word.keyword)
                        .accessibilityIdentifier("search.word." + word.keyword)
                    }
                }
                .padding(.leading, 70)
            }
        }
    }
}

extension SearchWordSection where Actions == EmptyView {
    init(title: String, words: [SearchWord], select: @escaping (String) -> Void) {
        self.init(title: title, words: words, select: select) { EmptyView() }
    }
}

struct SearchPillStyle: ButtonStyle {
    @Environment(\.isFocused) private var focused
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 26))
            .frame(minWidth: 136, minHeight: 50)
            .foregroundStyle(focused ? Color(white: 0.13) : .white.opacity(0.7))
            .background(focused ? Color(white: 238 / 255) : Color(white: 0.13), in: Capsule())
    }
}
