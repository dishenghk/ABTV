import SwiftUI

struct FeedActionBar: View {
    let row: VideoCardItem
    let content: VideoCardItem
    let auth: AuthStore
    let focus: FocusState<BrowseFocus?>.Binding
    let openSeason: () -> Void
    let openUploader: () -> Void
    let openChannel: (FeedRowInfo.ChannelLink) -> Void
    let openLogin: () -> Void
    let triple: ((RemoteHoldPhase) -> Void)?
    let holding: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: 7) {
            if let link = row.feedRow?.seasonLink {
                let highlighted = focus.wrappedValue == .seasonLink
                Button(action: openSeason) {
                    Text(link.text)
                        .font(.system(size: 28, weight: highlighted ? .bold : .regular))
                        .multilineTextAlignment(.center)
                        .padding(.leading, 8)
                        .padding(.horizontal, 25)
                        .frame(width: 174, height: 60)
                        .foregroundStyle(highlighted ? Color(white: 33 / 255) : .white.opacity(0.7))
                        .background(highlighted ? Color(white: 238 / 255) : Color(white: 33 / 255).opacity(0.6), in: Capsule())
                        .padding(9)
                }
                .buttonStyle(BareTVButtonStyle())
                .focused(focus, equals: .seasonLink)
                .accessibilityIdentifier("home.season." + String(link.id))
                .onMoveCommand { move($0, from: .seasonLink) }
            }
            if let channel = row.feedRow?.channelLink {
                let highlighted = focus.wrappedValue == .channelLink
                Button { openChannel(channel) } label: {
                    Text(channel.text)
                        .font(.system(size: 28, weight: highlighted ? .bold : .regular))
                        .lineLimit(1)
                        .padding(.horizontal, 25)
                        .frame(minWidth: 150)
                        .frame(height: 60)
                        .foregroundStyle(highlighted ? Color(white: 33 / 255) : .white.opacity(0.7))
                        .background(highlighted ? Color(white: 238 / 255) : Color(white: 33 / 255).opacity(0.6), in: Capsule())
                        .padding(9)
                }
                .buttonStyle(BareTVButtonStyle())
                .focused(focus, equals: .channelLink)
                .accessibilityIdentifier("home.channel." + String(channel.id))
                .onMoveCommand { move($0, from: .channelLink) }
            }
            if let chase = row.feedRow?.chaseLink {
                FeedChaseControl(link: chase, auth: auth, focus: focus, openLogin: openLogin)
                    .id("\(auth.isLoggedIn)-\(auth.mid)-\(chase.id)")
                    .onMoveCommand { move($0, from: .chase) }
            } else if content.showsFeedLike {
                FeedLikeControl(aid: content.aid, auth: auth, openLogin: openLogin, triple: triple, browseFocus: focus)
                    .id("\(auth.isLoggedIn)-\(auth.mid)-\(content.aid)")
                    .onMoveCommand { move($0, from: .like) }
            }
            if let link = row.feedRow?.uploaderLink {
                let highlighted = focus.wrappedValue == .uploader
                Button(action: openUploader) {
                    HStack(spacing: 15) {
                        Color.clear.frame(width: 60, height: 60)
                            .overlay {
                                if !link.iconURL.isEmpty, let url = URL(string: link.iconURL) {
                                    AsyncImage(url: url) { image in image.resizable().scaledToFill() } placeholder: { Color.clear }
                                }
                            }
                            .clipShape(Circle())
                        Text(link.text).lineLimit(1)
                            .font(.system(size: 28, weight: highlighted ? .bold : .regular))
                            .frame(width: 168, alignment: .leading)
                    }
                    .padding(.trailing, 15)
                    .foregroundStyle(highlighted ? Color(white: 33 / 255) : .white.opacity(0.7))
                    .background(highlighted ? Color(white: 238 / 255) : Color(white: 33 / 255).opacity(0.6), in: Capsule())
                    .padding(9)
                }
                .buttonStyle(BareTVButtonStyle())
                .focused(focus, equals: .uploader)
                .accessibilityLabel(link.text.isEmpty ? "UP主空间" : link.text)
                .accessibilityIdentifier("home.uploader." + String(link.id))
                .onMoveCommand { move($0, from: .uploader) }
            }

        }
        .padding(.trailing, 81)
        .padding(.bottom, 51)
    }

    static func actions(for row: VideoCardItem, content: VideoCardItem) -> [BrowseFocus] {
        var actions: [BrowseFocus] = []
        if row.feedRow?.seasonLink != nil { actions.append(.seasonLink) }
        else if row.feedRow?.channelLink != nil { actions.append(.channelLink) }
        if row.feedRow?.chaseLink != nil { actions.append(.chase) }
        else if content.showsFeedLike { actions.append(.like) }
        if row.feedRow?.uploaderLink != nil { actions.append(.uploader) }
        return actions
    }

    private func move(_ direction: MoveCommandDirection, from origin: BrowseFocus) {
        guard !holding else { return }
        let actions = [.row(row.id)] + Self.actions(for: row, content: content)
        guard let index = actions.firstIndex(of: origin) else { return }
        switch direction {
        case .left where index > 0: focus.wrappedValue = actions[index - 1]
        case .right where index + 1 < actions.count: focus.wrappedValue = actions[index + 1]
        case .up:
            focus.wrappedValue = .channel(.recommended)
        default: break
        }
    }
}

struct FeedLikeControl: View {
    let aid: Int64
    let auth: AuthStore
    let openLogin: () -> Void

    var inPlayer = false
    var triple: ((RemoteHoldPhase) -> Void)?
    var onActivate: (() -> Void)?
    var browseFocus: FocusState<BrowseFocus?>.Binding?
    @State private var liked: Bool?
    @State private var feedback: String?
    @State private var mutation: Task<Void, Never>?
    @State private var generation = 0
    @State private var refresh = 0
    @FocusState private var playerFocused: Bool
    private var focused: Bool {
        if let browseFocus { return browseFocus.wrappedValue == .like }
        return playerFocused
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 12) {
            if let feedback {
                Text(feedback)
                    .font(.system(size: 23))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 8))
                    .frame(maxWidth: 560, alignment: .trailing)
            }
            let button = Button(action: activate) {
                if inPlayer {
                    TransportActionLabel(title: liked == true ? "已点赞" : "点赞", icon: .symbol(liked == true ? "hand.thumbsup.fill" : "hand.thumbsup", active: liked == true), focused: focused)
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: liked == true ? "hand.thumbsup.fill" : "hand.thumbsup")
                            .font(.system(size: 24, weight: .semibold))
                            .frame(width: 30, height: 30)
                            .accessibilityHidden(true)
                        Text(liked == true ? "已点赞" : "点赞").font(.system(size: 28, weight: focused ? .bold : .regular))
                    }
                    .foregroundStyle(focused ? Color(white: 33 / 255) : .white.opacity(0.7))
                    .frame(width: 174, height: 60)
                    .background(focused ? Color(white: 238 / 255) : Color(white: 33 / 255).opacity(0.6), in: Capsule())
                    .padding(9)
                }
            }
            .buttonStyle(BareTVButtonStyle())
            .focusEffectDisabled()
            Group {
                if let browseFocus { button.focused(browseFocus, equals: .like) }
                else { button.focused($playerFocused) }
            }
            .background {
                if focused, let triple { RemoteButtonHold(action: triple) }
            }
            .accessibilityIdentifier(inPlayer ? "player.like" : "home.like")
        }
        .task(id: refresh) {
            let revision = generation
            guard auth.isLoggedIn else { return }
            do {
                await mutation?.value
                try Task.checkCancellation()
                let state = try await BiliArchiveLike.status(aid: aid, auth: auth)
                if revision == generation, !Task.isCancelled { liked = state }
            } catch {
                if revision == generation, !Task.isCancelled { feedback = "暂时无法读取点赞状态" }
            }
        }
        .task(id: feedback) {
            guard feedback != nil else { return }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { feedback = nil }
        }
        .onDisappear { mutation?.cancel() }
        .onReceive(NotificationCenter.default.publisher(for: BiliArchiveLike.InteractionChange.notification)) { notification in
            guard let state = notification.object as? BiliArchiveLike.InteractionChange,
                  state.aid == aid, auth.isLoggedIn, state.mid == auth.mid else { return }
            generation += 1
            liked = state.liked
            feedback = nil
            if state.liked == nil { refresh += 1 }
        }
    }

    private func activate() {
        onActivate?()
        guard auth.isLoggedIn else { openLogin(); return }
        guard mutation == nil else { return }
        generation += 1
        let account = auth.mid
        let desired = liked != true
        feedback = nil
        mutation = Task { @MainActor in
            defer { mutation = nil }
            do {
                let current: Bool
                if let liked { current = liked }
                else { current = try await BiliArchiveLike.status(aid: aid, auth: auth) }
                try Task.checkCancellation()
                guard auth.isLoggedIn, auth.mid == account else { return }
                guard current != desired else {
                    liked = current
                    return
                }
                try await BiliArchiveLike.setLiked(desired, aid: aid, auth: auth)
                guard auth.isLoggedIn, auth.mid == account else { return }
                let revision = generation
                let observed = try await BiliArchiveLike.status(aid: aid, auth: auth)
                try Task.checkCancellation()
                guard auth.isLoggedIn, auth.mid == account else { return }
                guard generation == revision else { refresh += 1; return }
                BiliArchiveLike.InteractionChange(aid: aid, mid: account, action: .like(observed)).publish()
                feedback = observed != desired ? "点赞状态尚未更新" : (observed ? "点赞爆棚，感谢推荐！" : "取消点赞")
            } catch {
                if !Task.isCancelled {
                    liked = nil
                    feedback = error.localizedDescription
                }
            }
        }
    }
}

struct FeedChaseControl: View {
    let link: FeedRowInfo.ChaseLink
    let auth: AuthStore
    var focus: FocusState<BrowseFocus?>.Binding? = nil
    @FocusState private var playerFocused: Bool
    let openLogin: () -> Void
    @State private var followed: Bool?
    @State private var feedback: String?
    @State private var mutation: Task<Void, Never>?

    private var isFollowed: Bool { followed ?? link.isFollowed }
    private var focused: Bool { focus.map { $0.wrappedValue == .chase } ?? playerFocused }

    var body: some View {
        VStack(alignment: .trailing, spacing: 12) {
            if let feedback {
                Text(feedback)
                    .font(.system(size: 23))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 8))
            }
            let button = Button(action: toggle) {
                if focus == nil {
                    TransportActionLabel(title: isFollowed ? link.followedText : link.text,
                                         icon: .symbol(isFollowed ? "bell.fill" : "bell", active: isFollowed), focused: focused)
                } else {
                    Text(isFollowed ? link.followedText : link.text)
                        .font(.system(size: 28, weight: focused ? .bold : .regular))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 25)
                        .frame(minWidth: 160)
                        .frame(height: 60)
                        .foregroundStyle(focused ? Color(white: 33 / 255) : .white.opacity(0.7))
                        .background(focused ? Color(white: 238 / 255) : Color(white: 33 / 255).opacity(0.6), in: Capsule())
                        .padding(9)
                }
            }.buttonStyle(BareTVButtonStyle())
            if let focus {
                button.focused(focus, equals: .chase).accessibilityIdentifier("home.chase." + String(link.id))
            } else {
                button.focused($playerFocused).accessibilityIdentifier("player.control.chase")
            }
        }
        .task(id: feedback) {
            guard feedback != nil else { return }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            feedback = nil
        }
        .onDisappear { mutation?.cancel() }
    }

    private func toggle() {
        guard auth.isLoggedIn else { openLogin(); return }
        guard mutation == nil else { return }
        let desired = !isFollowed
        let path = desired ? "/pgc/web/follow/add" : "/pgc/web/follow/del"
        mutation = Task { @MainActor in
            defer { mutation = nil }
            do {
                _ = try await BiliAccountAction.post(
                    path,
                    fields: [URLQueryItem(name: "season_id", value: String(link.id))],
                    auth: auth
                )
                followed = desired
                feedback = desired ? "已追番" : "已取消追番"
            } catch {
                if !Task.isCancelled { feedback = error.localizedDescription }
            }
        }
    }
}
