import SwiftUI

struct PlayerFeedbackPanel: View {
    let item: VideoCardItem
    let cid: Int64
    let login: () -> Void
    let completed: (String) -> Void
    @State private var groups: [BiliFeedbackGroup] = []
    @State private var error: String?
    @State private var retry = 0
    @State private var submission: Task<Void, Never>?
    @FocusState private var focused: String?

    var body: some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width / 1920, proxy.size.height / 1080)
            ZStack {
                Color.black.opacity(0.4)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12 * scale) {
                        if let error {
                            Text(error).font(.system(size: 28 * scale))
                            if groups.isEmpty { Button("重试") { retry += 1 } }
                        }
                        if groups.isEmpty && error == nil { ProgressView() }
                        ForEach(groups) { group in
                            Text(group.type).font(.system(size: 36 * scale, weight: .bold))
                                .padding(.top, 30 * scale)
                            if let subtitle = group.subTitle, !subtitle.isEmpty {
                                Text(subtitle).font(.system(size: 26 * scale)).foregroundStyle(.secondary)
                            }
                            ForEach(group.content) { reason in
                                let key = "\(group.id).\(reason.id)"
                                Button {
                                    guard submission == nil else { return }
                                    guard AuthStore.shared.isLoggedIn else { login(); return }
                                    error = nil
                                    submission = Task { @MainActor in
                                        defer { submission = nil }
                                        do {
                                            try await group.submit(reason, item: item, cid: cid)
                                            try Task.checkCancellation()
                                            completed(group.id == 1 ? "反馈成功，将为你优化推荐效果" : "我们已经收到你的反馈")
                                        } catch {
                                            if !Task.isCancelled { self.error = error.localizedDescription }
                                        }
                                    }
                                } label: {
                                    Text(reason.content)
                                        .font(.system(size: 32 * scale))
                                        .padding(.leading, 60 * scale)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .frame(height: 120 * scale)
                                        .foregroundStyle(focused == key ? Color.black : .white)
                                        .background(focused == key ? Color(white: 238/255) : Color(white: 33/255).opacity(0.6),
                                                    in: RoundedRectangle(cornerRadius: 8 * scale))
                                }
                                .buttonStyle(BareTVButtonStyle())
                                .focused($focused, equals: key)
                                .accessibilityIdentifier("feedback.reason." + key)
                            }
                        }
                    }
                    .padding(.horizontal, 90 * scale).padding(.vertical, 30 * scale)
                }
                .frame(width: 942 * scale)
                .frame(maxHeight: .infinity)
                .background(.black)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .task(id: retry) {
            error = nil
            do {
                groups = try await BiliFeedbackGroup.load(for: item)
                if let group = groups.first, let reason = group.content.first { focused = "\(group.id).\(reason.id)" }
                else { error = "暂无可用的反馈选项" }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
        .onDisappear { submission?.cancel() }
    }
}
