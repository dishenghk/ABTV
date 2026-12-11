import AVFoundation
import SwiftUI

extension VideoPlaybackSelection {
    static func fromCard(_ item: VideoCardItem) -> Self? {
        guard item.cid > 0, item.isBangumi ? (item.epId ?? 0) > 0 : item.aid > 0 else { return nil }
        if let clip = item.feedClips.first {
            var selection = forPage(clip.page, item: item, title: item.feedClips.count > 1 ? clip.page.part : item.title)
            selection.feedClipIndex = 0
            return selection
        }
        let page = UGCVideoDetail.VideoPage(cid: item.cid, page: item.watchHistory?.pageNumber ?? 1,
                                           part: item.title, duration: item.durationSeconds,
                                           epId: item.epId, aid: item.aid > 0 ? item.aid : nil)
        return forPage(page, item: item, title: item.title)
    }
}

struct VideoPlayerEntry: View {
    let item: VideoCardItem
    let close: (() -> Void)?
    let startAt: CMTime?
    let transferred: VideoPlaybackModel?
    let advance: ((Int) -> Void)?
    let muted: Bool
    let repeatsAtEnd: Bool
    let savePosition: (FeedPlaybackPosition) -> Void
    let onReturnPlayer: ((VideoPlaybackModel) -> Void)?

    @State private var selection: VideoPlaybackSelection?
    @State private var detailItem: VideoCardItem
    private struct DetailRequest: Hashable {
        let aid: Int64
        let season: Int64?
        let episode: Int64?
        let attempt: Int
    }
    private var detailRequest: DetailRequest {
        DetailRequest(aid: detailItem.aid, season: detailItem.seasonId,
                      episode: detailItem.seasonId == nil ? detailItem.epId : nil, attempt: attempt)
    }
    @State private var owner: UGCVideoDetail.Owner?
    @State private var pages: [UGCVideoDetail.VideoPage] = []
    @State private var error: String?
    @State private var attempt = 0
    @Environment(\.dismiss) private var dismiss

    init(item: VideoCardItem, close: (() -> Void)? = nil, startAt: CMTime? = nil, transferred: VideoPlaybackModel? = nil, advance: ((Int) -> Void)? = nil,
         resume: FeedPlaybackPosition? = nil, repeatsAtEnd: Bool = false, muted: Bool = false,
         savePosition: @escaping (FeedPlaybackPosition) -> Void = { _ in },
         onReturnPlayer: ((VideoPlaybackModel) -> Void)? = nil) {
        self.item = item
        self.close = close
        let saved = resume?.forItem(item)
        self.startAt = saved?.time ?? startAt
        self.repeatsAtEnd = repeatsAtEnd
        self.muted = muted
        self.transferred = transferred
        self.advance = advance
        self.savePosition = savePosition
        self.onReturnPlayer = onReturnPlayer
        let initial = saved?.selection ?? VideoPlaybackSelection.fromCard(item)
        _selection = State(initialValue: initial)
        _detailItem = State(initialValue: initial?.contentItem ?? item)
    }

    private func leavePlayer() { if let close { close() } else { dismiss() } }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let selection {
                VideoPlaybackView(selection: selection, close: close, owner: owner, pages: $pages, startAt: startAt, transferred: transferred, advance: advance,
                                  repeatsAtEnd: repeatsAtEnd, muted: muted, savePosition: savePosition, onReturnPlayer: onReturnPlayer, onContentChanged: { current in
                    let previous = detailRequest
                    detailItem = current
                    if previous != detailRequest {
                        owner = nil
                        pages = []
                    }
                })
            } else if let error {
                VStack(spacing: 28) {
                    Text(item.title).font(.title2)
                    Text(error)
                    if !pages.isEmpty {
                        ScrollView(.horizontal) {
                            HStack {
                                ForEach(pages) { page in
                                    Button(page.part) {
                                        selection = VideoPlaybackSelection.forPage(page, item: item, title: page.part)
                                    }
                                }
                            }.padding(12)
                        }
                    }
                    HStack {
                        Button("重试") { attempt += 1 }
                        Button("返回", action: leavePlayer)
                    }
                }
                .frame(maxWidth: 1200)
                .onPlaybackDirectionButtons(enabled: advance != nil) { offset in advance?(offset) }
                .onExitCommand(perform: leavePlayer)
            } else {
                ProgressView().accessibilityLabel("正在准备播放")
                    .focusable()
                    .onPlaybackDirectionButtons(enabled: advance != nil) { offset in advance?(offset) }
                    .onExitCommand(perform: leavePlayer)
            }
        }
        .task(id: detailRequest) {
            let request = detailRequest
            error = nil
            do {
                let detail = try await BiliWebCatalog.detail(for: detailItem)
                try Task.checkCancellation()
                guard request == detailRequest else { return }
                owner = detail.owner
                pages = (detail.pages ?? []).filter { $0.cid > 0 }
                if selection == nil {
                    selection = VideoPlaybackSelection.initial(for: item, detail: detail)
                    if selection == nil {
                        error = pages.isEmpty ? "当前视频没有可播放的分集" : "历史分集已不可用，请重新选集"
                    }
                }
            } catch {
                guard !Task.isCancelled, selection == nil else { return }
                self.error = error.localizedDescription
            }
        }
    }
}
