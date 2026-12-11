import SwiftUI

struct BrowseHeader: View {
    let channels: [BiliChannel]
    @Binding var selected: BiliChannel
    let auth: AuthStore
    let focus: FocusState<BrowseFocus?>.Binding
    let managementTitle: String?
    let openSearch: () -> Void
    let openAccount: () -> Void
    let openFrequent: () -> Void
    let refreshRecommendations: () -> Void
    let openIndex: (BiliChannel, BiliChannelIndex) -> Void
    @Binding var directoryPresented: Bool
    @State private var directoryChoice: BiliChannel?
    @State private var focusAfterDirectory: BrowseFocus?
    

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 24) {
                Button(action: openSearch) {
                    Label("搜索", systemImage: "magnifyingglass")
                        .padding(.horizontal, 22).frame(height: 60)
                        .background(bubbleColor(.search), in: Capsule())
                }
                .focused(focus, equals: .search)
                .foregroundStyle(focus.wrappedValue == .search ? .black : Color(white: 0.78))
                .accessibilityIdentifier("browse.search")
                Button(action: openFrequent) {
                    Label("历史/收藏", systemImage: "clock.fill").padding(.horizontal, 20).frame(height: 60)
                        .background(bubbleColor(.frequent), in: Capsule())
                }
                .focused(focus, equals: .frequent)
                .foregroundStyle(focus.wrappedValue == .frequent ? .black : Color(white: 0.78))
                .accessibilityIdentifier("browse.frequent")
                Button(action: openAccount) {
                    HStack(spacing: 12) {
                        if auth.isLoggedIn {
                            AsyncImage(url: URL(string: auth.userInfo?.face ?? "")) { phase in
                                if let avatar = phase.image { avatar.resizable() }
                                else {
                                    ZStack {
                                        Color(white: 0.24)
                                        Image(systemName: "person.fill")
                                            .font(.system(size: 20))
                                            .foregroundStyle(.white.opacity(0.75))
                                    }
                                }
                            }
                            .frame(width: 38, height: 38).clipShape(Circle())
                        } else {
                            Image(systemName: "person.crop.circle")
                                .font(.system(size: 26, weight: .medium))
                        }
                        Text(auth.isLoggedIn ? (auth.userInfo?.name ?? "个人中心") : "账号")
                            .lineLimit(1).font(.system(size: 28))
                    }
                    .padding(.horizontal, 24).frame(height: 60)
                    .background(bubbleColor(.account), in: Capsule())
                }
                .focused(focus, equals: .account)
                .foregroundStyle(focus.wrappedValue == .account ? .black : Color(white: 0.68))
                .accessibilityIdentifier("browse.account")
                if let membership = channels.first(where: { $0.content == .membership }) {
                    Button {
                        selected = membership
                        focusAfterDirectory = .channel(membership.id)
                    } label: {
                        Label("开通超大", systemImage: "star.circle.fill").padding(.horizontal, 20).frame(height: 60)
                            .background(bubbleColor(.membership), in: Capsule())
                    }
                    .focused(focus, equals: .membership)
                    .foregroundStyle(focus.wrappedValue == .membership ? .black : Color(white: 0.78))
                }
                Spacer()
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    Text(context.date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute())
                        .font(.system(size: 26)).monospacedDigit().foregroundStyle(.secondary)
                }
                Rectangle().fill(.white.opacity(0.5)).frame(width: 1, height: 28)
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color(red: 1.0, green: 0.31, blue: 0.48),
                                        Color(red: 0.98, green: 0.48, blue: 0.35)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 38, height: 30)
                        Image(systemName: "play.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .offset(x: 1)
                    }
                    Text("ABTV")
                        .font(.system(size: 28, weight: .heavy, design: .rounded))
                        .tracking(1.2)
                        .foregroundStyle(.white.opacity(0.92))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("ABTV")
            }
            .buttonStyle(BareTVButtonStyle())
            .padding(.horizontal, 90)
            .frame(height: 90)
            .font(.system(size: 28))
            .padding(.top, 20)

            HStack(spacing: 0) {
                ScrollViewReader { scroll in
                    ScrollView(.horizontal) {
                        HStack(spacing: 0) {
                            ForEach(channels) { channel in
                                Button {
                                    if selected.id == .recommended, channel.id == .recommended {
                                        refreshRecommendations()
                                    }
                                    selected = channel
                                    if let index = channel.index { openIndex(channel, index) }
                                } label: {
                                    let state = BiliChannel.TabState(selected: selected.id == channel.id,
                                                                     focused: focus.wrappedValue == .channel(channel.id))
                                    tabLabel(channel, state: state)
                                }
                                .buttonStyle(BareTVButtonStyle())
                                .focused(focus, equals: .channel(channel.id))
                                .focusEffectDisabled()
                                .accessibilityLabel(channel.title)
                                .accessibilityAddTraits(selected.id == channel.id ? .isSelected : [])
                                .accessibilityIdentifier("channel." + channel.title)
                                .id(BrowseFocus.channel(channel.id))
                            }
                            if let managementTitle {
                                Button { directoryChoice = nil; directoryPresented = true } label: {
                                    Label(managementTitle, systemImage: "square.grid.2x2")
                                        .font(.system(size: 28))
                                        .foregroundStyle(focus.wrappedValue == .directory ? Color.black : .white.opacity(0.75))
                                        .frame(width: 202, height: 60)
                                        .background(bubbleColor(.directory), in: Capsule())
                                        .frame(width: 285)
                                }
                                .focused(focus, equals: .directory)
                                .accessibilityIdentifier("browse.directory")
                                .id(BrowseFocus.directory)
                                .buttonStyle(BareTVButtonStyle())
                            }
                        }
                    }.scrollIndicators(.hidden)
                    .onChange(of: focus.wrappedValue) { old, new in
                        if case let .channel(id) = old, new == nil {
                            scroll.scrollTo(BrowseFocus.channel(id), anchor: UnitPoint(x: 0.77, y: 0.5))
                        }
                    }
                    .task(id: focusAfterDirectory) {
                        guard let target = focusAfterDirectory else { return }
                        scroll.scrollTo(target, anchor: .center)
                        // The cover and the horizontal scroll both finish laying out before the tab can take focus.
                        for _ in 0..<6 {
                            do { try await Task.sleep(for: .milliseconds(75)) } catch { return }
                            if focus.wrappedValue == target { break }
                            focus.wrappedValue = target
                        }
                        focusAfterDirectory = nil
                    }
                }
            }
            .padding(.horizontal, 60)
            .frame(height: 110)
        }
        .onChange(of: focus.wrappedValue) { previous, newFocus in
            if case .row = previous, case let .channel(id) = newFocus,
               selected.content == .recommended, id != .recommended {
                focus.wrappedValue = .channel(.recommended)
                return
            }
            guard focusAfterDirectory == nil || focusAfterDirectory == newFocus else { return }
            if case let .channel(id) = newFocus, let channel = channels.first(where: { $0.id == id }) {
                selected = channel
            }
        }
        .fullScreenCover(isPresented: $directoryPresented, onDismiss: {
            if let directoryChoice {
                selected = directoryChoice
                focusAfterDirectory = channels.contains(where: { $0.id == directoryChoice.id }) ? .channel(directoryChoice.id) : .directory
            } else {
                focusAfterDirectory = .directory
            }
        }) {
            ChannelDirectory(title: managementTitle ?? "分区管理", home: channels, selected: selected, auth: auth) { channel in
                directoryChoice = channel
                directoryPresented = false
            }
        }

    }

    private func bubbleColor(_ target: BrowseFocus) -> Color {
        focus.wrappedValue == target ? .white : Color(white: 0.2, opacity: 0.82)
    }

    @ViewBuilder private func tabLabel(_ channel: BiliChannel, state: BiliChannel.TabState) -> some View {
        Group {
            if let artwork = channel.tabImage(in: state), let url = URL(string: artwork) {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFit() }
                    else { Text(channel.title) }
                }.frame(width: 110, height: 48)
            } else {
                Text(channel.title)
            }
        }
        .lineLimit(1)
        .font(.system(size: 40, weight: state == .focused ? .bold : .regular))
        .foregroundStyle(state == .focused ? Color(white: 33 / 255) : .white.opacity(state == .selected ? 1 : 0.7))
        .padding(.horizontal, 30)
        .frame(height: 70)
        .background {
            if state == .focused { Capsule().fill(Color(white: 238 / 255)) }
        }
        .overlay(alignment: .bottom) {
            if state == .selected {
                Capsule().fill(LinearGradient(
                    colors: [Color(red: 254 / 255, green: 79 / 255, blue: 120 / 255),
                             Color(red: 1, green: 100 / 255, blue: 115 / 255)],
                    startPoint: .leading, endPoint: .trailing))
                    .frame(width: 50, height: 5)
            }
        }
    }
}

private struct ChannelDirectory: View {
    private let columnCount = 5
    let title: String
    let home: [BiliChannel]
    let selected: BiliChannel
    let auth: AuthStore
    @State private var server: [BiliChannel] = []
    @State private var draft: [BiliChannel] = []
    @State private var editing = false
    @State private var moving: BiliChannel.Content?
    @State private var saving = false
    @State private var message: String?
    private var channels: [BiliChannel] { editing ? draft : (server.isEmpty ? home : server) }
    let choose: (BiliChannel) -> Void
    @FocusState private var focused: BiliChannel.Content?
    @Namespace private var scope

    var body: some View {
        VStack(alignment: .leading, spacing: 40) {
            HStack(spacing: 28) {
                Text(title).font(.system(size: 44, weight: .medium)).accessibilityAddTraits(.isHeader)
                Spacer()
                if auth.isLoggedIn, !server.isEmpty {
                    if editing {
                        Button("取消") { editing = false; moving = nil; message = nil }
                        Button("保存排序") { Task { await save() } }.disabled(draft == server || saving)
                    } else {
                        Button("调整顺序") { draft = server; editing = true; message = nil }
                    }
                }
            }.buttonStyle(BrowseBubbleStyle())
            if let message { Text(message).font(.system(size: 26)) }
            if editing { Text("按确认拿起分区，用方向键移动，再按确认放下").font(.system(size: 26)) }
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 24), count: columnCount), spacing: 28) {
                    ForEach(channels) { channel in
                        let active = focused == channel.id
                        let held = editing && moving == channel.id
                        Button { activate(channel) } label: {
                            Text(channel.title)
                                .font(.system(size: 34, weight: active ? .medium : .regular))
                                .frame(maxWidth: .infinity).frame(height: 86)
                                .foregroundStyle(active ? Color.black : .white)
                                .background(held ? Color(red: 0.66, green: 0.84, blue: 1) : active ? .white : Color(white: 0.16),
                                            in: RoundedRectangle(cornerRadius: 12))
                                .scaleEffect(active ? 1.04 : 1)
                        }
                        .buttonStyle(BareTVButtonStyle())
                        .disabled(editing && channel.locked)
                        .focused($focused, equals: channel.id)
                        .onMoveCommand(perform: held ? { move($0, channel: channel.id) } : nil)
                        .prefersDefaultFocus(channel.id == selected.id, in: scope)
                        .accessibilityValue(held ? "正在移动" : "")
                        .accessibilityIdentifier("directory." + channel.title)
                    }
                }
                .padding(12)
            }
        }
        .padding(.horizontal, 80).padding(.vertical, 64)
        .focusScope(scope)
        .disabled(saving)
        .onExitCommand(perform: editing ? { if !saving { editing = false; moving = nil; message = nil } } : nil)
        .task(id: auth.mid) {
            editing = false
            moving = nil
            server = []
            do {
                let fetched = try await BiliChannel.managementChannels()
                try Task.checkCancellation()
                server = fetched
            } catch {
                if !Task.isCancelled { message = error.localizedDescription }
            }
        }
        .background(.black)
    }

    private func activate(_ channel: BiliChannel) {
        guard editing else { choose(channel); return }
        guard !channel.locked else { return }
        moving = moving == channel.id ? nil : channel.id
    }

    private func move(_ direction: MoveCommandDirection, channel: BiliChannel.Content) {
        guard moving == channel, let source = draft.firstIndex(where: { $0.id == channel }) else { return }
        switch direction {
        case .left, .right:
            let target = source + (direction == .left ? -1 : 1)
            guard draft.indices.contains(target), !draft[target].locked else { return }
            draft.swapAt(source, target)
        case .up, .down:
            let row = source / columnCount + (direction == .up ? -1 : 1)
            guard row >= 0, row * columnCount < draft.count else { return }
            let start = row * columnCount
            let end = min(start + columnCount, draft.count)
            let preferred = min(start + source % columnCount, end - 1)
            guard let target = draft[preferred].locked
                ? (start..<end).first(where: { !draft[$0].locked }) : preferred else { return }
            let slots = draft.indices.filter { $0 >= min(source, target) && $0 <= max(source, target) && !draft[$0].locked }
            var cards = slots.map { draft[$0] }
            if source < target { cards.append(cards.removeFirst()) }
            else { cards.insert(cards.removeLast(), at: 0) }
            for (slot, card) in zip(slots, cards) { draft[slot] = card }
        @unknown default:
            return
        }
        focused = channel
    }

    @MainActor private func save() async {
        guard !saving, editing, draft != server else { return }
        saving = true
        defer { saving = false }
        let account = auth.mid
        do {
            let current = try await BiliChannel.managementChannels()
            guard auth.mid == account, editing else { return }
            guard current.map(\.realID) == server.map(\.realID) else {
                server = current; draft = current; moving = nil
                message = "分区顺序已更新，请重新调整"
                return
            }
            try await BiliChannel.saveOrder(draft, auth: auth)
            guard auth.mid == account else { return }
            server = draft; editing = false; moving = nil; message = nil
        } catch { if auth.mid == account { message = error.localizedDescription } }
    }
}

struct BareTVButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.8 : 1)
    }
}

struct BrowseBubbleStyle: ButtonStyle {
    @Environment(\.isFocused) private var isFocused

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 28, weight: .medium))
            .padding(.horizontal, 20)
            .frame(height: 60)
            .foregroundStyle(isFocused ? .black : .white)
            .background(isFocused ? Color.white : .white.opacity(0.16), in: Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}
