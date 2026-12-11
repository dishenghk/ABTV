import SwiftUI

/// The on-demand variants of yst-booking and yst-ogv-follow share the playback clock.
struct PlayerSubscriptionCard: View {
    let command: TVCommandDanmaku
    let seconds: Int
    @Binding var loginPresented: Bool
    let notify: (String) -> Void
    @State private var completed = false
    @State private var responseToast: String?
    @State private var submitting: Task<Void, Never>?
    @FocusState private var focused: Bool

    private var data: TVCommandDanmaku.Subscription { command.extra.subscription }
    private var booking: Bool { command.style == .booking }
    private var hasCover: Bool { booking && data.coverImg?.isEmpty == false }
    private var booked: Bool { completed || (booking && data.booked) }
    private var needsReminderLogin: Bool { booked && booking && data.needLoginFlag == 2 && !AuthStore.shared.isLoggedIn }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 40) {
                if hasCover, let cover = data.coverImg {
                    AsyncImage(url: URL(string: normalizeImageURL(cover))) { $0.resizable().scaledToFill() }
                        placeholder: { Color.clear }
                        .frame(width: 363, height: 199).clipShape(RoundedRectangle(cornerRadius: 12))
                }
                VStack(alignment: .leading, spacing: 14) {
                    if !booking && completed {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 60))
                        Text(data.toast1 ?? "").font(.system(size: 36, weight: .bold))
                        Text(command.extra.toast2 ?? "").font(.system(size: 24))
                    } else {
                        Text(booking ? (needsReminderLogin ? responseToast ?? data.onlineTime : data.onlineTime) ?? "" : data.subtitle ?? "")
                            .font(.system(size: 24)).foregroundStyle(.white.opacity(0.7))
                        Text(needsReminderLogin ? "登录不错过上线提醒" : command.content)
                            .lineLimit(2).font(.system(size: 36, weight: .bold)).frame(maxWidth: 405, alignment: .leading)
                        HStack(spacing: 16) {
                            if booked && !needsReminderLogin {
                                Label(responseToast ?? data.bookingToast ?? "", systemImage: "checkmark")
                                    .font(.system(size: 28)).focusable().focused($focused)
                            } else {
                                Button { activate() } label: {
                                    HStack(spacing: 12) {
                                        if !needsReminderLogin {
                                            if booking { Image(systemName: "alarm") }
                                            else if let icon = data.buttonIcon {
                                                AsyncImage(url: URL(string: normalizeImageURL(icon))) { $0.resizable() } placeholder: { Color.clear }
                                                    .frame(width: 36, height: 36)
                                            }
                                        }
                                        Text(needsReminderLogin ? "立即登录" : command.extra.buttonText ?? (booking ? "预约" : "追剧"))
                                    }.frame(width: 208, height: 60)
                                }.buttonStyle(BrowseBubbleStyle()).focused($focused)
                                if !needsReminderLogin { Text((booking ? data.bookingToast : data.desc) ?? "").font(.system(size: 24)) }
                            }
                        }
                    }
                }
            }
            Text("\(seconds)s后消失，按【返回键】关闭").font(.system(size: 24)).foregroundStyle(.white.opacity(0.7))
        }
        .padding(30)
        .frame(width: booking ? (hasCover ? 810 : 485) : 461, height: booking ? 325 : nil, alignment: .leading)
        .background(Color(white: 33/255).opacity(0.9), in: RoundedRectangle(cornerRadius: 20))
        .padding(.trailing, hasCover ? 82 : 120).padding(.bottom, booking ? 230 : 200)
        .onAppear { focused = true }
        .onDisappear { submitting?.cancel() }
        .fullScreenCover(isPresented: $loginPresented, onDismiss: {
            focused = true
            if AuthStore.shared.isLoggedIn { submit() }
        }) {
            ZStack(alignment: .trailing) {
                Color.black
                LoginPanel(auth: .shared) { loginPresented = false }
            }
            .onChange(of: AuthStore.shared.isLoggedIn) { _, signedIn in if signedIn { loginPresented = false } }
        }
    }

    private func activate() {
        if !AuthStore.shared.isLoggedIn && (needsReminderLogin || data.needLoginFlag == 1) { loginPresented = true }
        else { submit() }
    }

    private func submit() {
        guard submitting == nil else { return }
        let path = booking ? "/x/tv/dm/booking" : "/x/tv/follow/add"
        let fields = booking ? [URLQueryItem(name: "booking_id", value: data.bookingId), URLQueryItem(name: "booking_tp", value: data.bookingTp)]
            : [URLQueryItem(name: "sid", value: data.sid)]
        submitting = Task { @MainActor in
            defer { submitting = nil }
            do {
                let bytes: Data
                if AuthStore.shared.isLoggedIn {
                    bytes = try await BiliAccountAction.post(path, fields: fields, auth: .shared)
                } else {
                    var request = URLRequest(url: try BiliWebCatalog.requestURL(path, [:]))
                    var form = URLComponents()
                    form.queryItems = fields
                    request.httpMethod = "POST"
                    request.httpShouldHandleCookies = false
                    request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
                    request.httpBody = Data((form.percentEncodedQuery ?? "").utf8)
                    bytes = try await BiliAccountAction.send(request)
                }
                struct Result: Decodable {
                    struct Body: Decodable { let toast: String? }
                    let data: Body?
                }
                try Task.checkCancellation()
                responseToast = (try? JSONDecoder().decode(Result.self, from: bytes))?.data?.toast
                completed = true
            } catch { if !Task.isCancelled { notify("操作失败，请稍后重试") } }
        }
    }
}
