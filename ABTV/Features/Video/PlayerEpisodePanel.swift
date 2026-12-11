import SwiftUI

struct PlayerEpisodeGroup: Identifiable {
    typealias Page = UGCVideoDetail.VideoPage

    let id: Int
    let title: String
    let pages: ArraySlice<Page>

    static func make(_ pages: [Page], compact: Bool) -> [Self] {
        guard !pages.isEmpty else { return [] }
        guard compact, pages.count > 20, pages.first?.seasonType != 7 else {
            return [Self(id: 0, title: "", pages: pages[...])]
        }
        return stride(from: 0, to: pages.count, by: 20).map { first in
            let end = min(first + 20, pages.count)
            return Self(id: first / 20, title: "\(first + 1)~\(end)", pages: pages[first..<end])
        }
    }

    static func current(in pages: [Page], cid: Int64, episodeID: Int64?) -> Page? {
        if let episodeID, episodeID > 0 {
            if let episode = pages.first(where: { $0.epId == episodeID }) { return episode }
            return pages.first { $0.cid == cid && ($0.epId ?? 0) <= 0 }
        }
        return pages.first { $0.cid == cid }
    }
}

struct PlayerEpisodePanel: View {
    private typealias Page = UGCVideoDetail.VideoPage
    private enum Target: Hashable {
        case group(Int), episode(Page.PlaybackID)
    }

    private let groups: [PlayerEpisodeGroup]
    private let current: Page.PlaybackID?
    private let sharedCIDs: Set<Int64>
    let compact: Bool
    let select: (UGCVideoDetail.VideoPage) -> Void
    @State private var groupIndex: Int
    @State private var initialFocusApplied = false
    @State private var pendingEpisode: Page.PlaybackID?
    @FocusState private var focused: Target?
    @Namespace private var scope

    init(pages: [UGCVideoDetail.VideoPage], cid: Int64, currentEpisodeID: Int64? = nil, compact: Bool,
         select: @escaping (UGCVideoDetail.VideoPage) -> Void) {
        self.compact = compact
        self.select = select
        let groups = PlayerEpisodeGroup.make(pages, compact: compact)
        let current = PlayerEpisodeGroup.current(in: pages, cid: cid, episodeID: currentEpisodeID)?.playbackID
        self.groups = groups
        self.current = current
        self.sharedCIDs = Set(Dictionary(grouping: pages, by: \.cid).filter { $0.value.count > 1 }.keys)
        _groupIndex = State(initialValue: groups.first { $0.pages.contains { $0.playbackID == current } }?.id ?? 0)
    }

    private var episodeHeight: CGFloat { compact ? 100 : 134 }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("选集")
                .foregroundStyle(.white.opacity(0.8))
                .font(.system(size: 32, weight: .bold))
                .padding(.leading, 90)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("player.episodePanel.title")
            if groups.indices.contains(groupIndex) {
                if groups.count > 1 { groupBar }
                let pages = groups[groupIndex].pages
                ScrollViewReader { scroll in
                    ScrollView(.horizontal) {
                        let buttons = ForEach(pages, id: \.playbackID) { episodeButton($0) }
                        if groups.count > 1 {
                            HStack(spacing: 30) { buttons }
                        } else {
                            LazyHStack(spacing: 30) { buttons }
                        }
                    }
                    .contentMargins(.horizontal, 90, for: .scrollContent)
                    .frame(height: episodeHeight)
                    .scrollIndicators(.hidden)
                    .focusSection()
                    .task(id: groupIndex) {
                        guard let target = pendingEpisode ?? preferred(in: pages) else { return }
                        scroll.scrollTo(target, anchor: .center)
                        await Task.yield()
                        if !Task.isCancelled, pendingEpisode != nil || !initialFocusApplied {
                            initialFocusApplied = true
                            pendingEpisode = nil
                            focused = .episode(target)
                        }
                    }
                    .onChange(of: focused) { _, target in
                        if case .episode(let id) = target { scroll.scrollTo(id, anchor: .center) }
                    }
                }
            }
        }
        .padding(.bottom, 80)
        .background {
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black.opacity(0.8), location: 0.45), .init(color: .black.opacity(0.94), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .padding(.top, -140)
        }
        .focusScope(scope)
        .onChange(of: focused) { _, target in
            if case .group(let id) = target { groupIndex = id }
        }
    }

    private func preferred(in pages: ArraySlice<Page>) -> Page.PlaybackID? {
        pages.first { $0.playbackID == current }?.playbackID ?? pages.first?.playbackID
    }

    private func episodeButton(_ page: Page) -> some View {
        let target = Target.episode(page.playbackID)
        let highlighted = focused == target
        let active = page.playbackID == current
        let detail = compact ? page.episodeLongTitle : nil
        return Button { select(page) } label: {
            HStack(spacing: 10) {
                if active {
                    Image(systemName: "waveform")
                        .font(.system(size: 20)).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(compact ? page.episodeTitle ?? page.part : page.part)
                        .font(.system(size: compact ? 28 : 32, weight: highlighted ? .bold : .regular))
                        .lineLimit(compact ? 1 : 2)
                    if let detail {
                        Text(detail).font(.system(size: 21)).lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, compact ? 18 : 30)
            .frame(width: compact ? (detail == nil ? 160 : 274) : 320, height: episodeHeight)
            .foregroundStyle(highlighted ? Color(white: 0.13) : active ? Color(red: 1, green: 0.38, blue: 0.53) : .white.opacity(0.7))
            .background(highlighted ? .white : Color(white: 0.13), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(BareTVButtonStyle())
        .focused($focused, equals: target)
        .onMoveCommand(perform: groups.count > 1 ? { move($0, from: page) } : nil)
        .prefersDefaultFocus(active || (current == nil && page.playbackID == groups.first?.pages.first?.playbackID), in: scope)
        .accessibilityLabel(page.part)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier(sharedCIDs.contains(page.cid) && page.epId != nil
                                 ? "player.episode.ep.\(page.epId ?? 0)" : "player.episode.\(page.cid)")
        .id(page.playbackID)
    }

    private func move(_ direction: MoveCommandDirection, from page: Page) {
        if direction == .up {
            focused = .group(groupIndex)
            return
        }
        guard direction == .left || direction == .right else { return }
        let step = direction == .right ? 1 : -1
        let pages = groups[groupIndex].pages
        guard let index = pages.firstIndex(where: { $0.playbackID == page.playbackID }) else { return }
        let next = index + step
        if pages.indices.contains(next) {
            focused = .episode(pages[next].playbackID)
            return
        }
        let nextGroup = groupIndex + step
        guard groups.indices.contains(nextGroup) else { return }
        let adjacent = groups[nextGroup].pages
        pendingEpisode = (step > 0 ? adjacent.first : adjacent.last)?.playbackID
        groupIndex = nextGroup
    }

    private var groupBar: some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal) {
                HStack(spacing: 18) {
                    ForEach(groups) { group in
                        Button {
                            groupIndex = group.id
                        } label: {
                            Text(group.title)
                                .font(.system(size: 24, weight: group.id == groupIndex ? .bold : .regular))
                                .padding(.horizontal, 22)
                                .frame(minWidth: 145, minHeight: 60)
                                .foregroundStyle(focused == .group(group.id) ? Color.black : .white)
                                .background(focused == .group(group.id) ? Color.white : .white.opacity(group.id == groupIndex ? 0.27 : 0.12),
                                            in: .capsule)
                        }
                        .buttonStyle(BareTVButtonStyle())
                        .focused($focused, equals: .group(group.id))
                        .onMoveCommand { direction in
                            switch direction {
                            case .down:
                                if let target = preferred(in: group.pages) { focused = .episode(target) }
                            case .left, .right:
                                let next = group.id + (direction == .right ? 1 : -1)
                                if groups.indices.contains(next) { focused = .group(next) }
                            default: break
                            }
                        }
                        .accessibilityAddTraits(group.id == groupIndex ? [.isSelected] : [])
                        .accessibilityIdentifier("player.episodeGroup.\(group.id)")
                        .id(group.id)
                    }
                }
            }
            .contentMargins(.horizontal, 90, for: .scrollContent)
            .fixedSize(horizontal: false, vertical: true)
            .scrollIndicators(.hidden)
            .focusSection()
            .onAppear { scroll.scrollTo(groupIndex, anchor: .center) }
            .onChange(of: groupIndex) { _, index in scroll.scrollTo(index, anchor: .center) }
        }
    }
}
