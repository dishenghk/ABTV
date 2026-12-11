import SwiftUI

struct VideoDetailView: View {
    let item: VideoCardItem

    @Environment(\.dismiss) private var dismiss
    @State private var detail: UGCVideoDetail?
    @State private var loadError: String?
    @State private var request = UUID()
    @State private var selection: VideoPlaybackSelection?
    @State private var selectedCID: Int64?
    @State private var showsDescription = false
    @FocusState private var focused: Control?
    @Namespace private var controls

    private enum Control: Hashable {
        case play, replay, description, page(Int64)
    }

    var body: some View {
        GeometryReader { geometry in
            let scale = min(geometry.size.width / 1920, geometry.size.height / 1080)
            ZStack(alignment: .trailing) {
                background
                content
                    .disabled(showsDescription)
                    .accessibilityHidden(showsDescription)
                if showsDescription, let detail {
                    Color.black.opacity(0.4)
                    VideoDescriptionPanel(detail: detail)
                }
            }
            .frame(width: 1920, height: 1080)
            .scaleEffect(scale)
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .ignoresSafeArea()
        .background(.black)
        .task(id: request) { await loadDetail() }
        .fullScreenCover(item: $selection) {
            VideoPlaybackView(selection: $0, owner: detail?.owner, pages: .constant((detail?.pages ?? []).filter { $0.cid > 0 }), onPageChanged: { selectedCID = $0 })
        }
        .onExitCommand {
            if showsDescription {
                showsDescription = false
                focused = .description
            } else {
                dismiss()
            }
        }
    }

    private var background: some View {
        ZStack {
            Color.black
            AsyncImage(url: URL(string: normalizeImageURL(detail?.pic ?? item.coverURL))) { image in
                image.resizable().scaledToFill()
            } placeholder: { Color.clear }
            .frame(width: 1920, height: 1080)
            .clipped()
            Color.black.opacity(0.4)
        }
        .accessibilityHidden(true)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 30) {
            Text(detail?.title ?? item.title)
                .font(.system(size: 40, weight: .bold))
                .lineLimit(2)

            HStack(spacing: 30) {
                let author = detail?.owner?.name ?? item.authorName
                if !author.isEmpty { Text(author) }
                if let count = detail?.stat?.view { Text("\(formatCount(count))播放") }
                if let count = detail?.stat?.danmaku { Text("\(formatCount(count))弹幕") }
                if let seconds = detail?.duration, seconds > 0 { Text(formatDuration(seconds)) }
            }
            .font(.system(size: 28))
            .foregroundStyle(.white.opacity(0.85))

            if let detail {
                HStack(spacing: 30) {
                    if let first = VideoPlaybackSelection.initial(for: item, detail: detail, preferredCID: selectedCID) {
                        action(playTitle(first), icon: "play.rectangle.fill", target: .play) { selection = first }
                            .prefersDefaultFocus(true, in: controls)
                        if case .resume = first.historyPosition {
                            action("从头播放", icon: "arrow.counterclockwise", target: .replay) {
                                selection = first.fromBeginning
                            }
                        }
                    } else {
                        Text(item.watchHistory != nil && detail.pages?.isEmpty == false
                             ? "历史分集已不可用，请重新选集" : "当前视频暂无可播放的分集")
                            .font(.system(size: 28))
                    }
                    action("视频详情", icon: "doc.text", target: .description) { showsDescription = true }
                }
                .focusSection()
                Spacer()
                if let pages = detail.pages, pages.count > 1 {
                    Text("选集").font(.system(size: 36, weight: .bold))
                    ScrollView(.horizontal) {
                        HStack(spacing: 20) {
                            ForEach(pages.filter { $0.cid > 0 }) { page in
                                Button {
                                    selectedCID = page.cid
                                    selection = VideoPlaybackSelection.forPage(page, item: item, title: page.part)
                                } label: {
                                    HStack(spacing: 12) {
                                        Text(item.isBangumi ? page.part : "P\(page.page)  \(page.part)")
                                            .font(.system(size: 28))
                                            .lineLimit(1)
                                        if let badge = page.badge, !badge.isEmpty {
                                            Text(badge).font(.system(size: 20, weight: .medium))
                                        }
                                    }
                                    .padding(.horizontal, 24)
                                    .frame(height: 80)
                                }
                                .buttonStyle(VideoActionStyle(focused: focused == .page(page.cid)))
                                .focused($focused, equals: .page(page.cid))
                            }
                        }
                        .padding(.vertical, 12)
                    }
                    .scrollIndicators(.hidden)
                    .focusSection()
                }
            } else if let loadError {
                Text(loadError).font(.system(size: 28))
                Button("重试") { request = UUID() }
                    .prefersDefaultFocus(true, in: controls)
                Spacer()
            } else {
                ProgressView().accessibilityLabel("正在加载视频")
                Spacer()
            }
        }
        .focusScope(controls)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(.white)
        .padding(.horizontal, 90)
        .padding(.top, 120)
        .padding(.bottom, 90)
    }

    private func playTitle(_ selection: VideoPlaybackSelection) -> String {
        switch selection.historyPosition {
        case .resume(let seconds): return "续播 " + formatDuration(seconds)
        case .completed: return "重新播放"
        case .beginning: return "全屏观看"
        }
    }

    private func action(_ title: String, icon: String, target: Control,
                        perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            VStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 30, weight: .semibold))
                    .frame(width: 36, height: 36)
                    .accessibilityHidden(true)
                Text(title).font(.system(size: 28))
            }
            .frame(width: 205, height: 140)
        }
        .buttonStyle(VideoActionStyle(focused: focused == target))
        .focused($focused, equals: target)
    }

    @MainActor private func loadDetail() async {
        loadError = nil
        do {
            let result = try await BiliWebCatalog.detail(for: item)
            try Task.checkCancellation()
            detail = result
        } catch {
            guard !Task.isCancelled else { return }
            loadError = error.localizedDescription
        }
    }
}

private struct VideoActionStyle: ButtonStyle {
    let focused: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(focused ? Color(white: 0.13) : Color(white: 0.93))
            .background(focused ? Color(white: 0.93) : Color(white: 0.13).opacity(0.7), in: .rect(cornerRadius: 8))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}
