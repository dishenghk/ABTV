import SwiftUI

struct PlayerFavoritesPanel: View {
    let aid: Int64
    let auth: AuthStore
    private let loadFolders: (Int64, Int64) async throws -> [BiliFavoriteFolder]
    let didChoose: () -> Void

    init(aid: Int64, auth: AuthStore,
         loadFolders: @escaping (Int64, Int64) async throws -> [BiliFavoriteFolder] = { owner, video in
             try await BiliFavoriteFolder.all(mid: owner, videoID: video)
         }, didChoose: @escaping () -> Void) {
        self.aid = aid
        self.auth = auth
        self.loadFolders = loadFolders
        self.didChoose = didChoose
    }

    @State private var folders: [BiliFavoriteFolder] = []
    @State private var error: String?
    @State private var loading = true
    @State private var retry = 0
    @State private var mutation: Task<Void, Never>?
    @FocusState private var focus: Int64?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                Text("选择收藏夹").font(.system(size: 44)).padding(.top, 68)
                Text("按OK键收藏").font(.system(size: 28)).foregroundStyle(.white.opacity(0.3))
                    .frame(maxWidth: .infinity, alignment: .trailing).padding(.top, 80)
            }
            .padding(.horizontal, 36)
            .frame(height: 120, alignment: .top)
            if loading && folders.isEmpty { ProgressView().padding(36) }
            if let error {
                VStack(alignment: .leading, spacing: 16) {
                    Text(error).font(.system(size: 26))
                    Button("重试") { retry += 1 }
                }.padding(36)
            } else if !loading && folders.isEmpty {
                Text("暂无收藏夹").padding(36)
            }
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(283), spacing: 18), count: 3),
                          alignment: .leading, spacing: 18) {
                    ForEach(folders) { folder in
                        Button { choose(folder) } label: {
                            FolderCard(folder: folder, focused: focus == folder.id)
                        }
                        .buttonStyle(BareTVButtonStyle())
                        .focusEffectDisabled()
                        .focused($focus, equals: folder.id)
                        .accessibilityAddTraits(folder.favState == 1 ? .isSelected : [])
                        .accessibilityIdentifier("player.folder." + String(folder.id))
                    }
                }
                .padding(.horizontal, 27)
                .padding(.top, 18)
                .padding(.bottom, 24)
            }
            .padding(.top, 7)
        }
        .foregroundStyle(.white)
        .frame(width: 939)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(white: 33 / 255))
        .frame(maxWidth: .infinity, alignment: .trailing)
        .background(.black.opacity(0.4))
        .task(id: retry) {
            loading = true
            error = nil
            do {
                // A triple may finish while a folder edit is still being saved.
                await mutation?.value
                try Task.checkCancellation()
                let updated = try await loadFolders(auth.mid, aid)
                try Task.checkCancellation()
                folders = updated.filter(\.isPickerFolder)
                if !folders.contains(where: { $0.id == focus }) { focus = folders.first?.id }
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
            loading = false
        }
        .onReceive(NotificationCenter.default.publisher(for: BiliArchiveLike.InteractionChange.notification)) { notification in
            guard let change = notification.object as? BiliArchiveLike.InteractionChange,
                  case .triple = change.action, change.aid == aid, auth.isLoggedIn, change.mid == auth.mid else { return }
            retry += 1
        }
        .onDisappear { mutation?.cancel() }
    }

    private func choose(_ folder: BiliFavoriteFolder) {
        guard mutation == nil, !loading else { return }
        guard let state = folder.favState else {
            error = "暂时无法读取收藏状态"
            return
        }
        if state == 1 { didChoose(); return }
        error = nil
        let owner = auth.mid
        mutation = Task { @MainActor in
            defer { mutation = nil }
            do {
                try await folder.setContains(true, videoID: aid, auth: auth)
                guard auth.mid == owner else { return }
                let updated = try await loadFolders(owner, aid)
                try Task.checkCancellation()
                guard auth.mid == owner else { return }
                folders = updated.filter(\.isPickerFolder)
                if folders.first(where: { $0.id == folder.id })?.favState == 1 { didChoose() }
                else { error = "收藏状态尚未更新" }
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
}

private struct FolderCard: View {
    let folder: BiliFavoriteFolder
    let focused: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(white: 0.22), Color(white: 0.16)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "play.rectangle.on.rectangle.fill")
                        .font(.system(size: 46))
                        .foregroundStyle(.white.opacity(0.08))
                        .padding(.trailing, 14)
                        .padding(.bottom, 10)
                        .accessibilityHidden(true)
                }
                .frame(width: 265, height: 136)
            VStack(alignment: .leading, spacing: 6) {
                Text(folder.title).font(.system(size: 32, weight: .bold)).lineLimit(1).truncationMode(.tail)
                HStack(spacing: 10) {
                    if let isPublic = folder.isPublic {
                        if !isPublic {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(.white.opacity(0.45))
                                .frame(width: 22, height: 22)
                                .offset(y: 2)
                        }
                        Text(isPublic ? "公开" : "私密").font(.system(size: 24)).foregroundStyle(.white.opacity(0.4))
                    }
                    if let badge = folder.badge?.iconUrl, !badge.isEmpty, let url = URL(string: normalizeImageURL(badge)) {
                        AsyncImage(url: url) { image in image.resizable().scaledToFit() } placeholder: { Color.clear }
                            .frame(width: 82, height: 30)
                    }
                }
            }
            .foregroundStyle(.white)
            .frame(width: 225, alignment: .leading)
            .padding(.leading, 20)
            .padding(.top, 26)
        }
        .frame(width: 283, height: 152)
        .overlay {
            if focused { RoundedRectangle(cornerRadius: 12).strokeBorder(Color(white: 238 / 255), lineWidth: 5) }
        }
        .contentShape(Rectangle())
    }
}
