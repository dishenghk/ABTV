import SwiftUI

struct UploaderWorksView: View {
    let mid: Int64
    let author: String
    let currentAid: Int64
    let dismiss: () -> Void
    @State private var cards: [VideoCardItem] = []
    @State private var nextPage = 1
    @State private var hasMore = true
    @State private var request = 0
    @State private var loading = true
    @State private var error: String?
    @State private var playing: VideoCardItem?
    @FocusState private var focus: String?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(stops: [.init(color: .clear, location: 0.30),
                                   .init(color: .black.opacity(0.88), location: 0.78),
                                   .init(color: .black.opacity(0.96), location: 1)],
                           startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 18) {
                Text(author.isEmpty ? "更多作品" : author + "的作品")
                    .font(.system(size: 36, weight: .bold))
                    .padding(.leading, 90)
                if !cards.isEmpty {
                    ScrollViewReader { scroll in
                        ScrollView(.horizontal) {
                            LazyHStack(alignment: .top, spacing: 22) {
                                ForEach(cards) { card in
                                    Button { playing = card } label: {
                                        PlayerWorkCard(card: card, current: card.aid == currentAid,
                                                       focused: focus == card.id)
                                    }
                                    .buttonStyle(BareTVButtonStyle())
                                    .focused($focus, equals: card.id)
                                    .accessibilityLabel(card.title)
                                    .accessibilityValue(card.workCardTime)
                                    .accessibilityIdentifier("works.card." + card.id)
                                    .id(card.id)
                                }
                                if error != nil { retryButton }
                            }
                            .padding(.horizontal, 82)
                        }
                        .frame(height: 278, alignment: .top)
                        .scrollIndicators(.hidden)
                        .task {
                            guard let target = cards.first(where: { $0.aid == currentAid })?.id ?? cards.first?.id else { return }
                            scroll.scrollTo(target, anchor: .center)
                            focus = target
                        }
                        .onChange(of: focus) { _, id in
                            if let id, cards.suffix(3).contains(where: { $0.id == id }) {
                                requestNextPage()
                            }
                        }
                    }
                } else if !loading && error == nil {
                    Text("暂无作品").padding(.leading, 90)
                }
                if let error {
                    Text(error).font(.system(size: 24)).padding(.leading, 90)
                    if cards.isEmpty { retryButton.padding(.leading, 90) }
                } else if loading && cards.isEmpty {
                    ProgressView().padding(.leading, 90)
                }
            }
            .padding(.bottom, 56)
            .disabled(playing != nil)
            .accessibilityHidden(playing != nil)
            if let playing {
                VideoPlayerEntry(item: playing, close: {
                    self.playing = nil
                    focus = playing.id
                })
                .id(playing.id)
            }
        }
        .ignoresSafeArea()
        .onExitCommand(perform: playing == nil ? dismiss : nil)
        .task(id: request) { await load() }
    }

    private var retryButton: some View {
        Button("重试") {
            error = nil
            requestNextPage()
        }
    }

    private func requestNextPage() {
        guard hasMore, !loading, error == nil else { return }
        loading = true
        request += 1
    }

    private func load() async {
        defer { if !Task.isCancelled { loading = false } }
        do {
            var known = Set(cards.map(\.id))
            while hasMore {
                let data = try await BiliWebCatalog.uploaderPage(mid: mid, number: nextPage)
                try Task.checkCancellation()
                let rows = data.result ?? []
                let added = rows.compactMap(\.card).filter { known.insert($0.id).inserted }
                hasMore = !rows.isEmpty && nextPage < (data.page?.pageNum ?? nextPage)
                nextPage += 1
                if !added.isEmpty {
                    cards.append(contentsOf: added)
                    break
                }
            }
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}

struct PlayerWorkCard: View {
    let card: VideoCardItem
    let current: Bool
    let focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AsyncImage(url: URL(string: card.coverURL)) { phase in
                if let image = phase.image { image.resizable().scaledToFill() }
                else { Color(white: 0.18) }
            }
            .frame(width: 320, height: 180)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .padding(8)
            .overlay {
                if focused { RoundedRectangle(cornerRadius: 12).strokeBorder(.white, lineWidth: 5) }
            }
            Text(card.title)
                .font(.system(size: 28, weight: focused ? .bold : .regular))
                .lineLimit(1)
                .foregroundStyle(current ? Color(red: 1, green: 0.38, blue: 0.53) : .white)
                .padding(.horizontal, 8)
            if !card.workCardTime.isEmpty {
                Text(card.workCardTime).font(.system(size: 22))
                    .foregroundStyle(.white.opacity(0.68))
                    .lineLimit(1).padding(.horizontal, 8).padding(.top, 10)
            }
        }
        .frame(width: 336, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct PlayerCollectionArtwork: View {
    let album: BiliWebCatalog.UploaderPage.Collection
    let mid: Int64?
    @State private var url: URL?
    @State private var triedFallback = false

    var body: some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                Color(white: 0.16)
                    .task(id: phase.error != nil) {
                        guard phase.error != nil, !triedFallback, let mid else { return }
                        triedFallback = true
                        let fallback = try? await album.firstItemArtwork(mid: mid)
                        if !Task.isCancelled, let fallback, url != fallback { url = fallback }
                    }
            }
        }
        .accessibilityHidden(true)
        .task(id: album) {
            guard let mid else { return }
            let artwork = try? await album.artwork(mid: mid)
            if !Task.isCancelled { url = artwork }
        }
    }
}
