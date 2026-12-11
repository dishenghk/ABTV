import SwiftUI

struct PlayerCommandCard: View {
    let command: TVCommandDanmaku
    let item: VideoCardItem
    let cid: Int64
    let followed: (Int64) -> Void
    let dismiss: () -> Void
    let moveVideo: (Int) -> Void
    let share: () -> Void
    let notify: (String) -> Void

    @State private var loginPresented = false
    @State private var seconds = 0
    @State private var textIndex = 0
    @State private var extended = false
    @State private var submission: Task<Void, Never>?
    @FocusState private var focused: Int?
    private var extra: TVCommandDanmaku.Extra { command.extra }
    private var horizontal: Bool { command.style == .horizontalQuestion }
    private var options: [TVCommandDanmaku.Option] { extra.options ?? [] }

    var body: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / 1920, geo.size.height / 1080)
            ZStack(alignment: .bottomTrailing) {
                Color.clear.allowsHitTesting(false)
                if command.style == .booking || command.style == .seasonFollow {
                    PlayerSubscriptionCard(command: command, seconds: seconds, loginPresented: $loginPresented, notify: notify)
                } else if horizontal {
                    ZStack(alignment: .bottomTrailing) {
                        VStack(spacing: 40) {
                            Text(command.content).font(.system(size: 36)).lineLimit(1)
                            ScrollView(.horizontal) {
                                HStack(spacing: 24) { optionButtons }
                            }
                            .scrollIndicators(.hidden)
                            .frame(maxWidth: 976, maxHeight: 188)
                            Text("按【下键】可跳过评价，继续观看视频").font(.system(size: 24))
                        }
                        .padding(.top, 60)
                        .frame(width: 1200, height: 452, alignment: .top)
                        .background(Color(white: 33/255), in: RoundedRectangle(cornerRadius: 20))
                        .frame(width: 1384, height: 492, alignment: .topLeading)
                        if let cover = extra.cover, !cover.isEmpty { picture(cover).frame(width: 344, height: 344) }
                    }.padding(.trailing, 176).padding(.bottom, 298)
                } else {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(command.style == .follow ? command.content : extra.toast ?? "").font(.system(size: command.style == .sharePrompt ? 36 : 28, weight: .bold))
                        if command.style == .sharePrompt {
                            if let lines = extra.dynamicText, lines.indices.contains(textIndex) {
                                Text("“" + lines[textIndex] + "”").font(.system(size: 28))
                            }
                            Button(action: share) {
                                HStack {
                                    if let icon = extra.icon, !icon.isEmpty { picture(icon).frame(width: 36, height: 36) }
                                    Text(extra.buttonText ?? "扫码分享").font(.system(size: 28))
                                }.padding(.horizontal, 24).padding(.vertical, 12)
                            }
                            .buttonStyle(BrowseBubbleStyle()).focused($focused, equals: 0)
                        } else if command.style == .follow {
                            Button("追更", action: follow)
                                .buttonStyle(BrowseBubbleStyle()).focused($focused, equals: 0)
                        } else { VStack(spacing: 24) { optionButtons }.padding(.top, 8) }
                        Text(extended ? "按【返回键】关闭" : "\(seconds)s后消失，按【返回键】关闭")
                            .font(.system(size: 24)).foregroundStyle(.white.opacity(0.7))
                    }
                    .padding(40)
                    .frame(width: command.style == .sharePrompt ? 478 : command.style == .follow ? 407 : 505, alignment: .leading)
                    .background(Color(white: 33/255).opacity(0.9), in: RoundedRectangle(cornerRadius: 20))
                    .padding(.trailing, 120).padding(.bottom, command.style == .sharePrompt ? 200 : command.style == .follow ? 193 : 230)
                }
            }
            .frame(width: 1920, height: 1080)
            .foregroundStyle(.white)
            .scaleEffect(scale)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .onMoveCommand(perform: move)
        .onPlaybackDirectionButtons(enabled: !loginPresented && command.style != .question && command.style != .feedback) { offset in
            let direction: MoveCommandDirection = offset > 0 ? .down : .up
            if Self.navigation(style: command.style, direction: direction, focus: focused ?? 0, count: options.count) == .moveVideo {
                moveVideo(offset)
            }
        }
        .task {
            seconds = Self.seconds(from: extra.duration, fallback: 10)
            focused = options.firstIndex { $0.selected == true } ?? 0
            while seconds > 0 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard !loginPresented else { continue }
                seconds -= 1
                if command.style == .sharePrompt && seconds % 3 == 0, let count = extra.dynamicText?.count, count > 0 {
                    textIndex = (textIndex + 1) % count
                }
            }
            dismiss()
        }
        .onDisappear { submission?.cancel() }
    }

    private static func seconds(from milliseconds: Int?, fallback: Int) -> Int {
        guard let milliseconds, milliseconds > 0 else { return fallback }
        return Int(ceil(Double(milliseconds) / 1000))
    }

    private var optionButtons: some View {
        ForEach(options.indices, id: \.self) { i in
            let option = options[i]
            let active = focused == i
            Button { answer(option, index: i) } label: {
                VStack(spacing: 18) {
                    if horizontal, let image = option.image { picture(image).frame(width: 60, height: 60) }
                    Text(option.content).font(.system(size: 28)).padding(.leading, horizontal ? 0 : 27)
                }
                .frame(width: horizontal ? 176 : 425, height: horizontal ? 188 : 74, alignment: horizontal ? .center : .leading)
                .foregroundStyle(active ? Color(white: 33/255) : .white)
                .background(active ? Color(white: 238/255) : Color(white: 102/255).opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(BareTVButtonStyle()).focused($focused, equals: i)
            .accessibilityIdentifier("question.option.\(i)")
        }
    }

    private func picture(_ url: String) -> some View {
        AsyncImage(url: URL(string: normalizeImageURL(url))) { image in image.resizable().scaledToFit() }
            placeholder: { Color.clear }
    }

    private func move(_ direction: MoveCommandDirection) {
        switch Self.navigation(style: command.style, direction: direction, focus: focused ?? 0, count: options.count) {
        case .moveVideo: break
        case .stay: break
        case .focus(let next):
            seconds = Self.seconds(from: extra.clickDuration, fallback: 7)
            extended = true
            focused = next
        }
    }

    enum Navigation: Equatable { case stay, focus(Int), moveVideo }

    static func navigation(style: TVCommandDanmaku.Style, direction: MoveCommandDirection, focus: Int, count: Int) -> Navigation {
        let step: Int
        switch (style, direction) {
        case (.horizontalQuestion, .down): return .moveVideo
        case (.horizontalQuestion, .left), (.question, .up), (.feedback, .up): step = -1
        case (.horizontalQuestion, .right), (.question, .down), (.feedback, .down): step = 1
        case (.horizontalQuestion, _), (.question, _), (.feedback, _): return .stay
        case (_, .up), (_, .down): return .moveVideo
        default: return .stay
        }
        return count > 0 ? .focus(min(count - 1, max(0, focus + step))) : .stay
    }

    private func follow() {
        guard submission == nil, let fid = extra.infocExt?.fid else { return }
        submission = Task { @MainActor in
            defer { submission = nil }
            do {
                _ = try await BiliAccountAction.post("/x/tv/upper/follow", aid: extra.infocExt?.aid,
                    fields: [.init(name: "fid", value: String(fid)), .init(name: "src", value: "402"),
                             .init(name: "from", value: "dm")], auth: .shared)
                try Task.checkCancellation()
                followed(fid)
                if let text = extra.toast { notify(text) }
                dismiss()
            } catch { if !Task.isCancelled { notify("操作失败，请稍后重试") } }
        }
    }

    private func answer(_ option: TVCommandDanmaku.Option, index: Int) {
        guard submission == nil else { return }
        submission = Task { @MainActor in
            defer { submission = nil }
            if command.style == .feedback {
                do {
                    switch index {
                    case 0:
                        let account = AuthStore.shared.mid
                        try await BiliArchiveLike.setLiked(true, aid: item.aid, auth: .shared)
                        BiliArchiveLike.InteractionChange(aid: item.aid, mid: account, action: .like(true)).publish()
                    case 1:
                        let reason = BiliFeedbackGroup.Reason(id: 1, content: "不想看到该内容")
                        let group = BiliFeedbackGroup(id: 1, type: "不感兴趣", subTitle: nil, content: [reason])
                        try await group.submit(reason, item: item, cid: cid)
                    default: dismiss(); return
                    }
                    try Task.checkCancellation()
                    if let text = option.toast { notify(text) }
                    dismiss()
                } catch { if !Task.isCancelled { notify("操作失败，请稍后重试") } }
                return
            }
            guard let qid = extra.qid else { return }
            let fields = [
                URLQueryItem(name: "qid", value: qid), URLQueryItem(name: "option_id", value: option.id),
                URLQueryItem(name: "option_cont", value: option.content),
                URLQueryItem(name: "sid", value: horizontal ? "" : item.seasonId.map(String.init) ?? ""),
                URLQueryItem(name: "epid", value: horizontal ? "" : item.epId.map(String.init) ?? "")
            ]
            do {
                _ = try await BiliAccountAction.post("/x/tv/dm/questionaire_answer", aid: item.aid, fields: fields, auth: .shared)
                try Task.checkCancellation()
                if let text = horizontal ? extra.toast : extra.toast2 { notify(text) }
                dismiss()
            } catch { if !Task.isCancelled { notify("操作失败，请稍后重试") } }
        }
    }
}
