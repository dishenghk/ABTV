import AVFoundation
import SwiftUI

enum ContinuousSpaceSource: Hashable, Identifiable {
    case uploader(FeedRowInfo.UploaderLink)
    case channel(FeedRowInfo.ChannelLink)

    var id: Self { self }
}

struct UploaderPageWindow {
    private(set) var loaded: ClosedRange<Int>?
    private var total = 1

    func adjacent(_ direction: Int) -> Int? {
        guard let loaded else { return nil }
        if direction < 0, loaded.lowerBound > 1 { return loaded.lowerBound - 1 }
        if direction > 0, loaded.upperBound < total { return loaded.upperBound + 1 }
        return nil
    }

    mutating func record(_ page: Int, totalPages: Int) {
        let first = min(loaded?.lowerBound ?? page, page)
        let last = max(loaded?.upperBound ?? page, page)
        loaded = first...last
        total = max(last, totalPages)
    }
}

struct UploaderSpaceView: View {
    let source: ContinuousSpaceSource

    private let close: (() -> Void)?

    init(source: ContinuousSpaceSource, initialCollection: Int64 = 0, close: (() -> Void)? = nil) {
        self.close = close
        self.source = source
        if case .uploader = source, initialCollection > 0 {
            _request = State(initialValue: PageRequest(collection: initialCollection))
            _activeCollection = State(initialValue: initialCollection)
        }
        if case let .channel(tag) = source {
            _request = State(initialValue: PageRequest(collection: tag.id))
            _activeCollection = State(initialValue: tag.id)
            _tags = State(initialValue: [.init(id: tag.id, title: tag.text)])
        }
    }

    init(link: FeedRowInfo.UploaderLink) { self.init(source: .uploader(link)) }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @Environment(\.resetFocus) private var resetFocus
    @Namespace private var spaceFocus
    @FocusState private var focus: Target?
    private enum Target: Hashable { case follow, collection(Int64), video(WorkFocus) }
    private struct WorkFocus: Hashable {
        let collection: Int64
        let id: String
    }
    private struct PageRequest: Hashable {
        var collection: Int64 = 0
        var number = 1
        var attempt = 0
    }

    @State private var profile: BiliWebCatalog.UploaderPage?
    @State private var request = PageRequest()
    @State private var initialFocusSet = false
    @State private var tags: [BiliWebCatalog.UploaderPage.Collection] = []
    @State private var tagPage = 1
    @State private var moreTags = false
    @State private var configurations: [Int64: BiliWebCatalog.AutoplaySettings] = [:]
    private var isChannel: Bool {
        if case .channel = source { return true }
        return false
    }
    private var groupWidth: CGFloat { isChannel ? 445 : 360 }
    private var groups: [BiliWebCatalog.UploaderPage.Collection] {
        if case .channel = source { return tags }
        return profile?.collections ?? []
    }
    @State private var pages = UploaderPageWindow()
    @State private var cards: [VideoCardItem] = []
    private struct CachedCollection {
        let cards: [VideoCardItem]
        let pages: UploaderPageWindow
    }
    @State private var cache: [Int64: CachedCollection] = [:]
    @State private var selected: VideoCardItem?
    @State private var selectedWorks: [Int64: String] = [:]
    @State private var activeCollection: Int64 = 0
    @State private var enterWhenLoaded = false
    @State private var loading = true
    @State private var error: String?
    @State private var fullscreen = false
    @State private var restoring = false
    @State private var requestedWorkFocus: WorkFocus?
    @State private var position: FeedPlaybackPosition?
    @State private var preview: VideoPlaybackModel?
    @State private var transferred: VideoPlaybackModel?
    @State private var returnedPreview: VideoPlaybackModel?
    @State private var following: Bool?
    @State private var followPending = false
    @State private var followMessage: String?
    @State private var showLogin = false
    @State private var playingID: String?
    @State private var input = 0
    @State private var advanceAfterPage: (work: String, offset: Int, remember: Bool)?
    private var selectedID: String? { selected?.id }
    private var hasWorkFocus: Bool {
        guard case let .video(work) = focus else { return false }
        return work.collection == activeCollection
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                Color.black
                if let selected {
                    BrowsePreviewBackground(item: selected, isActive: !fullscreen && !showLogin && configurations[activeCollection]?.previewsOnFocus != false,
                                            isMuted: configurations[activeCollection]?.muted == true, position: $position,
                                            repeatsAtEnd: configurations[activeCollection]?.advancesAtEnd == false, uploaderShade: true,
                                            adopted: returnedPreview,
                                            onPlayer: { model in
                        if selected.id == selectedID { preview = model }
                    }, onPlayingChanged: { playing in
                        if playing, selected.id == selectedID { playingID = selected.id }
                        else if !playing, playingID == selected.id { playingID = nil }
                    }, onEnded: { card in
                        if !fullscreen, card.id == selectedID { advancePreview() }
                    })
                }
                if case let .uploader(link) = source { header(link).offset(x: 90, y: 90) }
                HStack(alignment: .top, spacing: isChannel ? 0 : 20) {
                    collections.padding(.top, isChannel ? 9 : 0)
                    videos
                }
                .frame(height: isChannel ? 999 : 850)
                .offset(y: isChannel ? 81 : 230)
            }
            .frame(width: 1920, height: 1080)
            .scaleEffect(min(geometry.size.width / 1920, geometry.size.height / 1080))
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .ignoresSafeArea()
        .focusScope(spaceFocus)
        .onExitCommand { if let close { close() } else { dismiss() } }
        .background {
            if !fullscreen, playingID != nil {
                FeedRemoteActivity { input += 1 }.allowsHitTesting(false)
            }
        }
        .task(id: idleDeadline) {
            guard let deadline = idleDeadline else { return }
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            if idleDeadline == deadline, preview?.player?.timeControlStatus == .playing { openPlayer() }
        }
        .task(id: request) { await load(request) }
        .task(id: tagPage) {
            guard case let .channel(tag) = source,
                  let batch = try? await BiliWebCatalog.smartChannelTags(tag: tag.id, page: tagPage), !Task.isCancelled else { return }
            var known = Set(tags.map(\.id))
            let additions = (batch.data ?? []).compactMap { entry -> BiliWebCatalog.UploaderPage.Collection? in
                guard let id = Int64(entry.tid), id > 0, !entry.name.isEmpty else { return nil }
                if id == tag.id { tags[0] = .init(id: id, title: entry.name) }
                guard known.insert(id).inserted else { return nil }
                return .init(id: id, title: entry.name)
            }
            tags.append(contentsOf: additions)
            moreTags = batch.hasMore == true && !additions.isEmpty
        }
        .task(id: AuthStore.shared.mid) {
            following = nil
            followMessage = nil
            guard case let .uploader(link) = source, AuthStore.shared.isLoggedIn else { return }
            let value = try? await BiliArchiveLike.isFollowing(mid: link.id, auth: .shared)
            if !Task.isCancelled, following == nil { following = value }
        }
        .fullScreenCover(isPresented: $showLogin, onDismiss: { focus = .follow }) {
            ZStack(alignment: .trailing) {
                Color.black
                LoginPanel(auth: .shared) { showLogin = false }
            }
            .ignoresSafeArea()
            .onChange(of: AuthStore.shared.isLoggedIn) { _, loggedIn in
                if loggedIn { showLogin = false }
            }
        }
        .onChange(of: focus) { previous, next in
            guard !fullscreen, !restoring else { return }
            switch next {
            case let .video(work):
                guard work.collection == request.collection,
                      requestedWorkFocus == nil || requestedWorkFocus == work,
                      let index = cards.firstIndex(where: { $0.id == work.id }) else { return }
                initialFocusSet = true
                if case let .collection(id) = previous, requestedWorkFocus == nil {
                    enterCollection(id)
                    return
                }
                activeCollection = request.collection
                selectVideo(cards[index])
                prefetch(around: index)
            case let .collection(id):
                // The first system focus proposal must not change the collection being opened.
                guard initialFocusSet || id == emptyCollectionFocus else { return }
                initialFocusSet = true
                // tvOS can propose the vertically nearest group when crossing columns.
                if case .video = previous, id != activeCollection {
                    focus = .collection(activeCollection)
                    return
                }
                if moreTags, tags.suffix(2).contains(where: { $0.id == id }) {
                    moreTags = false
                    tagPage += 1
                }
                if id != request.collection { changeCollection(id) }
            default: break
            }
        }
        .fullScreenCover(isPresented: $fullscreen, onDismiss: {
            transferred = nil
            if let selectedID { requestFocusInWorks(selectedID) }
            else { restoring = false }
        }) {
            if let selected {
                VideoPlayerEntry(item: selected, close: { fullscreen = false }, transferred: transferred, advance: moveVideo, resume: position,
                                 repeatsAtEnd: configurations[activeCollection]?.advancesAtEnd == false,
                                 savePosition: { saved in
                    if saved.selection.item.id == selectedID { position = saved }
                }, onReturnPlayer: { model in
                    returnedPreview = model
                })
                .id(selected.id)
            }
        }
    }

    private struct Deadline: Equatable { let id: String; let input: Int; let focus: Target }
    private var idleDeadline: Deadline? {
        guard !showLogin, !fullscreen, !restoring, scene == .active, let focus, let playingID, playingID == selectedID else { return nil }
        return Deadline(id: playingID, input: input, focus: focus)
    }

    private func header(_ link: FeedRowInfo.UploaderLink) -> some View {
        HStack(alignment: .center, spacing: 32) {
            Color(white: 0.15).frame(width: 100, height: 100)
                .overlay {
                    if let face = profile?.face, let url = URL(string: normalizeImageURL(face)) {
                        AsyncImage(url: url) { image in image.resizable().scaledToFill() } placeholder: { Color.clear }
                    }
                }
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: 12) {
                Text(profile?.name ?? link.text).font(.system(size: 36, weight: .bold))
                    .foregroundStyle(Color(white: 238 / 255))
                if let count = profile?.archiveCountText { Text(count).font(.system(size: 24)).foregroundStyle(.white.opacity(0.7)) }
            }
            if let profile, profile.canFollow != false {
                followButton(for: link)
                if let followMessage {
                    Text(followMessage).font(.system(size: 24)).lineLimit(2)
                }
            }
        }
    }

    private func followButton(for link: FeedRowInfo.UploaderLink) -> some View {
        let isFollowing = following ?? profile?.isFollowing ?? false
        let isFocused = focus == .follow
        return Button {
            guard AuthStore.shared.isLoggedIn else { showLogin = true; return }
            guard !followPending else { return }
            followPending = true
            followMessage = nil
            let account = AuthStore.shared.mid
            let desired = !isFollowing
            Task { @MainActor in
                defer { followPending = false }
                do {
                    try await BiliArchiveLike.setFollowing(mid: link.id, follow: desired, auth: .shared)
                    if account == AuthStore.shared.mid { following = desired }
                } catch {
                    if account == AuthStore.shared.mid { followMessage = error.localizedDescription }
                }
            }
        } label: {
            Text(isFollowing ? "已关注" : "+ 关注")
                .font(.system(size: 26, weight: .semibold))
                .padding(.horizontal, 24).padding(.vertical, 12)
                .foregroundStyle(isFocused ? Color(white: 33 / 255) : .white)
                .background(isFocused ? Color(white: 238 / 255) : (isFollowing ? .white.opacity(0.16) : Color(red: 1, green: 97 / 255, blue: 134 / 255)), in: Capsule())
        }
        .buttonStyle(BareTVButtonStyle())
        .accessibilityIdentifier("space.follow")
        .focused($focus, equals: .follow)
        .onMoveCommand { direction in
            if direction == .down {
                if let selectedID { requestFocusInWorks(selectedID) }
                else { focus = .collection(request.collection) }
            }
        }
    }

    private var emptyCollectionFocus: Int64? {
        guard !loading, cards.isEmpty else { return nil }
        return groups.first(where: { $0.id == request.collection })?.id ?? groups.first?.id
    }

    private var collections: some View {
        ScrollViewReader { scroll in
            collectionList
                .task(id: emptyCollectionFocus) {
                    guard let id = emptyCollectionFocus else { return }
                    scroll.scrollTo(id, anchor: .center)
                    for _ in 0..<5 {
                        do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
                        guard emptyCollectionFocus == id, focus != .collection(id) else { return }
                        resetFocus(in: spaceFocus)
                        focus = .collection(id)
                    }
                }
        }
    }

    private var collectionList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: isChannel ? 28 : 0) {
                ForEach(groups) { group in
                    let current = group.id == activeCollection
                    let highlighted = focus == .collection(group.id)
                    Button {
                        enterCollection(group.id)
                    } label: {
                        HStack(spacing: 20) {
                            Text(group.title).font(.system(size: isChannel ? 32 : 30, weight: current || highlighted ? .bold : .regular))
                                .lineLimit(1).frame(width: 260, alignment: .trailing)
                            Capsule().fill(LinearGradient(colors: [Color(red: 1, green: 100 / 255, blue: 115 / 255),
                                                                  Color(red: 254 / 255, green: 79 / 255, blue: 120 / 255)],
                                                        startPoint: .top, endPoint: .bottom))
                                .opacity(current && !highlighted ? 1 : 0)
                                .frame(width: 8, height: isChannel ? 36 : 40)
                        }
                        .frame(width: isChannel ? 368 : groupWidth, height: isChannel ? 80 : 76, alignment: .trailing)
                        .foregroundStyle(highlighted ? Color(white: 33 / 255) : Color(white: 238 / 255).opacity(current ? 1 : 0.7))
                        .background(highlighted ? Color(white: 238 / 255) : .clear,
                                    in: UnevenRoundedRectangle(bottomTrailingRadius: 8, topTrailingRadius: 8))
                    }
                    .buttonStyle(BareTVButtonStyle())
                    .focused($focus, equals: .collection(group.id))
                    .prefersDefaultFocus(emptyCollectionFocus == group.id, in: spaceFocus)
                    .id(group.id)
                    .accessibilityAddTraits(current ? .isSelected : [])
                    .accessibilityIdentifier("space.collection." + String(group.id))
                    .onMoveCommand { direction in
                        switch direction {
                        case .right: enterCollection(group.id)
                        case .up, .down:
                            if let index = groups.firstIndex(of: group) {
                                let next = index + (direction == .down ? 1 : -1)
                                if groups.indices.contains(next) { focus = .collection(groups[next].id) }
                            }
                        default: break
                        }
                    }
                }
            }
        }
        .scrollIndicators(.hidden).frame(width: groupWidth, alignment: .leading)
    }

    private var videos: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(cards) { card in
                        let work = WorkFocus(collection: request.collection, id: card.id)
                        Button {
                            activeCollection = request.collection
                            selectVideo(card)
                            openPlayer()
                        } label: {
                            FeedRow(item: card, selected: selectedID == card.id, focused: focus == .video(work), playing: playingID == card.id)
                        }
                        .buttonStyle(BareTVButtonStyle())
                        .focused($focus, equals: .video(work))
                        .accessibilityIdentifier("space.video." + card.id)
                        .accessibilityLabel(card.title)
                        .onMoveCommand { direction in
                            switch direction {
                            case .left:
                                if work.collection == activeCollection { selectedWorks[work.collection] = work.id }
                                requestedWorkFocus = nil
                                restoring = false
                                focus = .collection(request.collection)
                            case .up: moveFromWork(work, by: -1)
                            case .down: moveFromWork(work, by: 1)
                            default: break
                            }
                        }
                        .id(card.id)
                    }
                    if let error {
                        Text(error)
                        Button("重试") { request.attempt += 1 }
                    } else if loading { ProgressView() }
                    else if cards.isEmpty { Text("暂无作品") }
                }
                .padding(.horizontal, 30)
            }
            .scrollIndicators(.hidden)
            .task(id: requestedWorkFocus) {
                guard let work = requestedWorkFocus else { return }
                scroll.scrollTo(work.id, anchor: .center)
                for _ in 0..<(restoring ? 6 : 2) {
                    do { try await Task.sleep(for: .milliseconds(75)) } catch { return }
                    guard requestedWorkFocus == work, request.collection == work.collection else { return }
                    if focus != .video(work) { focus = .video(work) }
                }
                requestedWorkFocus = nil
                restoring = false
            }
            .onChange(of: selectedID) { _, id in
                if let id, activeCollection == request.collection { scroll.scrollTo(id, anchor: .center) }
            }
            .onChange(of: request.collection) { _, id in
                if let saved = selectedWorks[id], cards.contains(where: { $0.id == saved }) {
                    scroll.scrollTo(saved, anchor: .center)
                } else if let first = cards.first {
                    scroll.scrollTo(first.id, anchor: .top)
                }
            }
        }
        .frame(width: 708)
    }

    private func openPlayer() {
        guard !fullscreen, let selected else { return }
        returnedPreview = nil
        if request.collection != activeCollection { changeCollection(activeCollection) }
        if let preview, preview.currentSelection?.item.id == selected.id, preview.player?.currentItem?.status == .readyToPlay {
            position = preview.feedPosition
            transferred = preview
            preview.transferredToFullscreen = true
        }
        restoring = true
        fullscreen = true
    }

    private func moveVideo(_ offset: Int) {
        guard let selectedID else { return }
        advanceVideo(from: selectedID, by: offset, remember: true)
    }

    private func moveFromWork(_ work: WorkFocus, by offset: Int) {
        guard activeCollection == work.collection, request.collection == work.collection else { return }
        advanceVideo(from: work.id, by: offset, remember: true)
    }

    private func advancePreview() {
        guard let selectedID else { return }
        advanceVideo(from: selectedID, by: 1, remember: hasWorkFocus)
    }

    private func advanceVideo(from id: String, by offset: Int, remember: Bool) {
        let queue = request.collection == activeCollection ? cards : cache[activeCollection]?.cards ?? []
        guard let index = queue.firstIndex(where: { $0.id == id }) else { return }
        let next = index + offset
        if queue.indices.contains(next) {
            transferred = nil
            selectVideo(queue[next], remember: remember)
            if !fullscreen, case .video = focus { requestFocusInWorks(queue[next].id) }
            if request.collection == activeCollection { prefetch(around: next) }
        } else if request.collection == activeCollection, pages.adjacent(offset) != nil {
            advanceAfterPage = (id, offset, remember)
            loadMore(offset)
        }
    }

    private func prefetch(around index: Int) {
        if index == 0, pages.adjacent(-1) != nil { loadMore(-1) }
        else if index >= cards.count - 2 { loadMore(1) }
    }

    private func loadMore(_ direction: Int) {
        guard !loading, error == nil, let next = pages.adjacent(direction) else { return }
        loading = true
        if request.number == next { request.attempt += 1 }
        else { request.number = next }
    }

    private func enterCollection(_ id: Int64) {
        if id != request.collection { changeCollection(id) }
        guard let first = cards.first else { enterWhenLoaded = loading; return }
        let restored = cards.first { $0.id == selectedWorks[id] } ?? first
        activeCollection = id
        selectVideo(restored)
        requestFocusInWorks(restored.id)
    }

    private func requestFocusInWorks(_ id: String) {
        requestedWorkFocus = WorkFocus(collection: activeCollection, id: id)
    }

    private func selectVideo(_ card: VideoCardItem, remember: Bool = true) {
        selected = card
        if remember { selectedWorks[activeCollection] = card.id }
    }

    private func changeCollection(_ id: Int64) {
        if !cards.isEmpty {
            cache[request.collection] = CachedCollection(cards: cards, pages: pages)
        }
        advanceAfterPage = nil
        enterWhenLoaded = false
        requestedWorkFocus = nil
        let previous = cache[id]
        cards = previous?.cards ?? []
        pages = previous?.pages ?? UploaderPageWindow()
        loading = previous == nil
        error = nil
        request = PageRequest(collection: id, number: pages.loaded?.upperBound ?? 1)
    }

    private func load(_ page: PageRequest) async {
        guard pages.loaded?.contains(page.number) != true else { return }
        loading = true
        error = nil
        defer { if request == page, !Task.isCancelled { loading = false } }
        do {
            let works: [VideoCardItem]
            let finalPage: Int
            var servedPage = page.number
            var servedCollection = page.collection
            switch source {
            case let .uploader(link):
                let enteringSpace = profile == nil && page.collection == 0
                let startAid = enteringSpace ? link.startAid.flatMap { $0 > 0 ? $0 : nil } : nil
                let resumeHistory = enteringSpace && startAid == nil
                let data = try await BiliWebCatalog.uploaderPage(mid: link.id, number: page.number, collection: page.collection, pageSize: 12,
                                                                startAid: startAid, useHistory: enteringSpace && !link.fromUpperSpace,
                                                                useSeasonHistory: resumeHistory)
                try Task.checkCancellation()
                guard request == page else { return }
                if profile == nil || (page.collection == 0 && page.number == 1) { profile = data }
                works = (data.result ?? []).compactMap(\.uploaderSpaceCard)
                if enteringSpace {
                    let start = data.initialSelection(collection: page.collection, startAid: startAid, resumeHistory: resumeHistory, works: works)
                    servedCollection = start.collection
                    if let workID = start.workID { selectedWorks[servedCollection] = workID }
                }
                if pages.loaded == nil, let num = data.page?.num, num > 0 { servedPage = num }
                finalPage = data.page?.pageNum ?? servedPage
            case .channel:
                let data = try await BiliWebCatalog.smartChannelPage(tag: page.collection, page: page.number)
                try Task.checkCancellation()
                guard request == page else { return }
                if let configuration = data.conf { configurations[page.collection] = configuration }
                works = (data.items ?? []).compactMap(\.card)
                finalPage = data.hasMore == true ? page.number + 1 : page.number
            }
            var known = Set(cards.map(\.id))
            let added = works.filter { known.insert($0.id).inserted }
            if let loaded = pages.loaded, servedPage < loaded.lowerBound { cards.insert(contentsOf: added, at: 0) }
            else { cards.append(contentsOf: added) }
            pages.record(servedPage, totalPages: finalPage)
            if servedCollection != page.collection {
                activeCollection = servedCollection
                request = PageRequest(collection: servedCollection, number: servedPage)
            }
            loading = false
            let pending = advanceAfterPage
            advanceAfterPage = nil
            if enterWhenLoaded || (selected == nil && request.collection == activeCollection) {
                enterWhenLoaded = false
                if !cards.isEmpty { enterCollection(servedCollection) }
            } else if let pending, pending.work == selectedID {
                advanceVideo(from: pending.work, by: pending.offset, remember: pending.remember)
            }
        } catch {
            if !Task.isCancelled, request == page { self.error = error.localizedDescription }
        }
    }
}
