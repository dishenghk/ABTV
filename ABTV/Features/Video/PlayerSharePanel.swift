import SwiftUI

struct PlayerShareInfo: Decodable {
    var title: String?
    var qrTitle: String?
    var qrImg: String?
    var qrUrl: String?
    var userFace: String?
    var userName: String?
    var shareStyle: Int?
    var loginTitle: String?
    var text: String?

    var offersSending: Bool { shareStyle == 1 || shareStyle == 3 }
    var hasCooldown: Bool { shareStyle == 1 }
    var qrImageURL: URL? {
        guard let qrImg, !qrImg.isEmpty else { return nil }
        return URL(string: normalizeImageURL(qrImg) + "@410w_410h.png")
    }

    func pushFields(item: VideoCardItem, afterLogin: Bool) -> [URLQueryItem] {
        let seasonKey = hasCooldown && !afterLogin ? "seasonid" : "sid"
        return [URLQueryItem(name: seasonKey, value: item.seasonId.map(String.init) ?? ""),
                URLQueryItem(name: "epid", value: item.epId.map(String.init) ?? "")]
    }
}

struct PlayerSharePanel: View {
    let item: VideoCardItem
    let publicURL: URL?
    let notify: (String) -> Void
    @State private var info: PlayerShareInfo?
    @State private var code: CGImage?
    @State private var focusedLogin = false
    @State private var sendTask: Task<Void, Never>?
    @State private var deadline: Date?
    @FocusState private var focus: Target?
    private enum Target { case phone, qr }

    var body: some View {
        GeometryReader { geometry in
            let scale = min(geometry.size.width / 1920, geometry.size.height / 1080)
            ZStack(alignment: .topTrailing) {
                Color.black.opacity(0.4)
                VStack(spacing: 0) {
                    if let info {
                        if info.offersSending {
                            phone(info)
                            qrCard(compact: true, info: info).padding(.top, 22)
                        } else {
                            Text("扫码分享").font(.system(size: 48, weight: .heavy))
                            qrCard(compact: false, info: info).padding(.top, 45)
                        }
                    } else { ProgressView().focusable() }
                }
                .padding(.top, info?.offersSending == true ? 81 : 90)
                .frame(width: 942, height: 1080, alignment: .top)
                .background(Color(white: 33/255))
            }
            .foregroundStyle(Color(white: 238/255))
            .frame(width: 1920, height: 1080)
            .scaleEffect(scale)
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .task(id: item.id) {
            var result = PlayerShareInfo()
            if item.aid > 0 {
                do { result = try await BiliWebCatalog.get("/x/tv/share/qr", ["aid": String(item.aid)]) }
                catch { if Task.isCancelled { return } }
            }
            guard !Task.isCancelled else { return }
            code = LoginQRCode.render(result.qrUrl.flatMap { $0.isEmpty ? nil : $0 } ?? publicURL?.absoluteString ?? "")
            info = result
            await Task.yield()
            focus = result.offersSending ? .phone : .qr
        }
        .onDisappear { sendTask?.cancel() }
        .fullScreenCover(isPresented: $focusedLogin, onDismiss: {
            focus = .phone
            if AuthStore.shared.isLoggedIn, let info { send(info, afterLogin: true) }
        }) {
            ZStack(alignment: .trailing) {
                Color.black
                LoginPanel(auth: .shared) { focusedLogin = false }
            }
            .onChange(of: AuthStore.shared.isLoggedIn) { _, loggedIn in
                if loggedIn { focusedLogin = false }
            }
        }
    }

    private func phone(_ info: PlayerShareInfo) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let remaining = max(0, Int(ceil(deadline?.timeIntervalSince(timeline.date) ?? 0)))
            Button {
                guard remaining == 0, sendTask == nil else { return }
                if AuthStore.shared.isLoggedIn { send(info, afterLogin: false) }
                else { focusedLogin = true }
            } label: {
                HStack(alignment: .top, spacing: 25) {
                    ZStack {
                        Circle()
                            .fill(remaining > 0 ? Color(red: 1, green: 97 / 255, blue: 134 / 255).opacity(0.22) : Color.white.opacity(0.1))
                        Image(systemName: remaining > 0 ? "checkmark.circle.fill" : "iphone.and.arrow.forward")
                            .font(.system(size: 36, weight: .semibold))
                            .foregroundStyle(remaining > 0 ? Color(red: 1, green: 97 / 255, blue: 134 / 255) : .white)
                    }
                    .frame(width: 80, height: 80)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(remaining > 0 ? "已发送到手机App" : "一键发送到手机").font(.system(size: 36, weight: .heavy))
                        Text(remaining > 0 ? "\(remaining)秒后可以重新发送" :
                             (info.shareStyle == 3 && AuthStore.shared.isLoggedIn ? info.loginTitle ?? info.title ?? "" : info.title ?? ""))
                        Spacer()
                        if remaining > 0 || info.shareStyle == 3 {
                            Text(info.text ?? "打开手机版App或查看手机系统通知，可收到视频推送")
                        } else {
                            HStack(spacing: 11) {
                                Text("当前登录账号：")
                                AsyncImage(url: URL(string: normalizeImageURL(info.userFace))) { image in
                                    image.resizable()
                                } placeholder: { Color.clear }
                                .frame(width: 42, height: 42).clipShape(Circle())
                                Text(info.userName ?? "")
                            }
                        }
                    }.font(.system(size: 24)).lineLimit(1)
                }
                .padding(.horizontal, 45).padding(.vertical, 38)
                .frame(width: 762, height: 248, alignment: .leading)
                .background(Color(white: 49/255), in: RoundedRectangle(cornerRadius: 8))
                .padding(9)
                .overlay { outline(.phone, radius: 12) }
            }
            .buttonStyle(BareTVButtonStyle()).focused($focus, equals: .phone)
            .onMoveCommand { if $0 == .down { focus = .qr } }
            .accessibilityIdentifier("share.phone")
        }
    }

    private func qrCard(compact: Bool, info: PlayerShareInfo) -> some View {
        Button {} label: {
            Group {
                if compact {
                    HStack(alignment: .top, spacing: 25) {
                        ZStack {
                            Circle().fill(Color.white.opacity(0.1))
                            Image(systemName: "qrcode.viewfinder")
                                .font(.system(size: 36, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                        .frame(width: 80, height: 80)
                        VStack(alignment: .leading, spacing: 12) {
                            Text("扫码分享").font(.system(size: 36, weight: .heavy))
                            Text(info.qrTitle ?? "").font(.system(size: 24))
                            qr(info).frame(width: 410, height: 410).padding(.top, 24)
                        }
                    }
                    .padding(.horizontal, 45).padding(.top, 40)
                    .frame(width: 762, height: 612, alignment: .topLeading)
                    .background(Color(white: 49/255), in: RoundedRectangle(cornerRadius: 8))
                } else {
                    VStack(spacing: 12) {
                        qr(info).frame(width: 593, height: 593)
                        Text("手机扫码分享或观看视频").foregroundStyle(Color(white: 33/255)).font(.system(size: 36))
                    }
                    .frame(width: 600, height: 690, alignment: .top)
                    .background(.white, in: RoundedRectangle(cornerRadius: 12))
                }
            }.padding(9)
            .overlay { outline(.qr, radius: compact ? 12 : 18) }
        }
        .buttonStyle(BareTVButtonStyle()).focused($focus, equals: .qr).focusEffectDisabled()
        .onMoveCommand { if $0 == .up && compact { focus = .phone } }
        .accessibilityLabel("扫码分享").accessibilityIdentifier("share.qr")
    }

    private func outline(_ target: Target, radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius).strokeBorder(focus == target ? Color.white : .clear, lineWidth: 5)
    }

    private func qr(_ info: PlayerShareInfo) -> some View {
        AsyncImage(url: info.qrImageURL) { phase in
            if let image = phase.image {
                image.interpolation(.none).resizable().scaledToFit()
            } else if let code {
                Image(decorative: code, scale: 1).interpolation(.none).resizable().scaledToFit()
            } else {
                Text("二维码暂不可用").foregroundStyle(.black)
            }
        }.padding(12).background(.white)
    }

    private func send(_ info: PlayerShareInfo, afterLogin: Bool) {
        guard sendTask == nil else { return }
        sendTask = Task { @MainActor in
            defer { sendTask = nil }
            do {
                _ = try await BiliAccountAction.post("/x/tv/share/push", aid: item.aid,
                    fields: info.pushFields(item: item, afterLogin: afterLogin), auth: .shared)
                try Task.checkCancellation()
                if info.hasCooldown && !afterLogin { deadline = Date().addingTimeInterval(60) }
                notify("视频已分享到手机App，立刻打开即可查看")
            } catch {
                if !Task.isCancelled { notify("操作失败，请稍后重试") }
            }
        }
    }
}
