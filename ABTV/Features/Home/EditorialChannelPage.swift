import SwiftUI

struct EditorialChannelPage: View {
    struct Anchor {
        let channel: BiliChannel.Content
        let module: Int
        let card: String
    }

    let channel: BiliChannel
    let active: Bool
    @Binding var returnAnchor: Anchor?
    let play: (VideoCardItem) -> Void
    let openTopic: (BiliWebCatalog.EditorialModule.Topic) -> Void
    @State private var modules: [BiliWebCatalog.EditorialModule] = []
    @State private var loading = true
    @State private var failed = false
    @State private var attempt = 0
    @FocusState private var focusedCard: String?

    var body: some View {
        ZStack {
            if let url = channel.backgroundURL, !url.isEmpty {
                AsyncImage(url: URL(string: url)) { phase in
                    phase.image?.resizable().scaledToFill()
                }
                .frame(width: 1920, height: 1080).clipped().accessibilityHidden(true)
            }
            if loading { ProgressView() }
            else if failed {
                Button("重新加载") { attempt += 1 }
            } else if modules.isEmpty {
                Text("暂无内容")
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 40) {
                            ForEach(modules, id: \.id) { module in
                                section(module).id(module.id ?? module.type)
                            }
                        }
                        .padding(.horizontal, 89)
                        .padding(.top, 9)
                        .padding(.bottom, 90)
                    }
                    .scrollIndicators(.hidden)
                    .padding(.top, 226)
                    .task(id: active) {
                        guard active, let target = returnAnchor, target.channel == channel.id else { return }
                        scroll.scrollTo(target.module, anchor: .center)
                        for _ in 0..<6 {
                            do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
                            if focusedCard == target.card { break }
                            focusedCard = target.card
                        }
                        if focusedCard == target.card { returnAnchor = nil }
                    }
                }
            }
        }
        .task(id: attempt) {
            loading = true
            failed = false
            do {
                let result = try await channel.modules()
                try Task.checkCancellation()
                modules = result.filter { $0.data?.isEmpty == false }
            } catch {
                if Task.isCancelled { return }
                failed = true
            }
            loading = false
        }
    }

    private func section(_ module: BiliWebCatalog.EditorialModule) -> some View {
        let large = module.type == 10
        let width: CGFloat = large ? 853 : 408
        let height: CGFloat = large ? 478 : 230
        let banner = module.type == 9
        return VStack(alignment: .leading, spacing: 16) {
            if let title = module.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                Text(title).font(.system(size: 40, weight: .medium)).accessibilityAddTraits(.isHeader)
            }
            let entries = module.data ?? []
            let row = HStack(spacing: large ? 36 : 34) {
                ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                    let slot = "\(module.id ?? module.type)-\(index)"
                    if entry.type == 3, let topic = entry.topic {
                        tile(id: "topic.\(slot)", caption: entry.title ?? "", label: topic.name, cover: normalizeImageURL(entry.cover),
                             width: banner ? 1742 : width, height: banner ? 240 : height, large: large) {
                            returnAnchor = Anchor(channel: channel.id, module: module.id ?? module.type, card: "topic." + slot)
                            openTopic(topic)
                        }
                    } else if let card = entry.card(section: module.title, slotID: slot) {
                        tile(id: "video." + card.id, caption: card.title, label: card.title, cover: card.coverURL,
                             width: width, height: height, large: large) {
                            returnAnchor = Anchor(channel: channel.id, module: module.id ?? module.type, card: "video." + card.id)
                            play(card)
                        }
                    }
                }
            }
            if entries.count > (large ? 2 : 4) {
                ScrollView(.horizontal) { row }.scrollIndicators(.hidden).scrollClipDisabled()
            } else { row }
        }
    }

    private func tile(id: String, caption: String, label: String, cover: String, width: CGFloat, height: CGFloat,
                      large: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                Color(white: 0.14)
                AsyncImage(url: URL(string: cover)) { phase in
                    phase.image?.resizable().scaledToFill()
                }
                .frame(width: width, height: height).clipped()
                if !caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    LinearGradient(colors: [.clear, .black.opacity(0.87)], startPoint: .top, endPoint: .bottom)
                        .frame(height: large ? 100 : 74)
                    Text(caption).font(.system(size: large ? 32 : 30))
                        .lineLimit(1).padding(.horizontal, large ? 20 : 16).padding(.bottom, 16)
                }
            }
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
                if focusedCard == id {
                    RoundedRectangle(cornerRadius: 12).strokeBorder(.white, lineWidth: 5).padding(-9)
                }
            }
        }
        .buttonStyle(BareTVButtonStyle()).focusEffectDisabled()
        .focused($focusedCard, equals: id)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}
