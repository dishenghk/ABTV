import SwiftUI

struct PlaybackHelpView: View {
    let close: () -> Void
    @State private var tabs: [BiliHelp.Tab] = []
    @State private var tabID: String?
    @State private var tips: [BiliHelp.Tip] = []
    @State private var tip: String?
    @State private var expanded: Int?
    @State private var error: String?
    @State private var tipError: String?
    @State private var attempt = 0
    @State private var tipAttempt = 0
    private enum Focus: Hashable { case tab(String), tip(String), question(Int), back }
    @FocusState private var focus: Focus?

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 31) {
                Text("帮助与反馈").font(.system(size: 48, weight: .bold)).foregroundStyle(.white.opacity(0.4))
                    .padding(.leading, 85).padding(.top, 82)
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(tabs) { tab in
                            Button { select(tab.id); enter(tab) } label: {
                                Text(tab.name).frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.leading, 85).frame(height: 88)
                                    .foregroundStyle(focus == .tab(tab.id) ? .black : .white)
                                    .background(focus == .tab(tab.id) ? Color(white: 0.93) :
                                                (tabID == tab.id ? Color(white: 0.20) : .clear))
                            }
                            .buttonStyle(BareTVButtonStyle())
                            .focused($focus, equals: .tab(tab.id))
                            .accessibilityIdentifier("help.tab." + tab.id)
                        }
                    }
                }
            }
            .frame(width: 363).frame(maxHeight: .infinity)
            .background(Color(white: 33/255).opacity(0.4))
            .focusSection()
            VStack(alignment: .leading, spacing: 32) {
                if let tab = tabs.first(where: { $0.id == tabID }) {
                    Text(tab.name).font(.system(size: 48, weight: .bold))
                    switch tab.type {
                    case 1: quickHelp.task(id: tipAttempt) { await loadTips() }
                    case 2:
                        if let url = tab.ext?.jumpUrl, let qr = LoginQRCode.render(url) {
                            Image(decorative: qr, scale: 1).interpolation(.none).resizable().frame(width: 320, height: 320)
                            Text("使用手机扫码打开").font(.system(size: 28))
                        }
                    case 3:
                        if let link = tab.ext?.feedLink, !link.isEmpty {
                            AsyncImage(url: URL(string: normalizeImageURL(link))) { image in
                                image.resizable().interpolation(.none).scaledToFit()
                            } placeholder: { ProgressView() }
                            .frame(width: 380, height: 380)
                        }
                        Text("扫码反馈问题").font(.system(size: 28))
                    default: questions(tab.list ?? [])
                    }
                } else if let error {
                    Text(error)
                    Button("重试") { attempt += 1 }
                } else { ProgressView() }
            }
            .padding(.horizontal, 60).padding(.top, 82)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .focusSection()
        }
        .foregroundStyle(.white).background(.black).ignoresSafeArea()
        .onChange(of: focus) { _, new in if case let .tab(id) = new { select(id) } }
        .onExitCommand {
            if let tip { self.tip = nil; focus = .tip(tip) }
            else if let expanded { self.expanded = nil; focus = .question(expanded) }
            else { close() }
        }
        .task(id: attempt) {
            error = nil
            do {
                let result: BiliHelp = try await BiliWebCatalog.get("/x/tv/personal_center/help_self")
                tabs = result.tabs
                if let first = tabs.first {
                    select(first.id)
                    focus = .tab(first.id)
                } else { error = "暂无帮助内容" }
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }

    private func enter(_ tab: BiliHelp.Tab) {
        if tab.type == 1, let first = BiliHelp.Tip.subjects.first { focus = .tip(first.0) }
        else if tab.type == 0, tab.list?.isEmpty == false { focus = .question(0) }
    }

    private func select(_ id: String) {
        guard id != tabID else { return }
        tabID = id
        expanded = nil
        tip = nil
    }

    @ViewBuilder private var quickHelp: some View {
        if let tip {
            if let text = tips.first(where: { $0.id == tip })?.text { Text(text).font(.system(size: 32)) }
            else if let tipError { Text(tipError); Button("重试") { tipAttempt += 1 } }
            else if tips.isEmpty { ProgressView() }
            else { Text("暂无处理建议") }
            Button("返回") { self.tip = nil; focus = .tip(tip) }
                .focused($focus, equals: .back)
                .accessibilityIdentifier("help.tip.back")
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 20), count: 3), spacing: 20) {
                ForEach(BiliHelp.Tip.subjects, id: \.0) { id, name in
                    Button { tip = id; focus = .back } label: {
                        Text(name).font(.system(size: 32)).frame(maxWidth: .infinity).frame(height: 120)
                    }
                    .buttonStyle(HelpTileStyle())
                    .focused($focus, equals: .tip(id))
                    .accessibilityIdentifier("help.tip." + id)
                }
            }
        }
    }

    @ViewBuilder private func questions(_ items: [BiliHelp.Question]) -> some View {
        ScrollView {
            VStack(spacing: 12) {
                ForEach(items.indices, id: \.self) { index in
                    let question = items[index]
                    Button {
                        expanded = expanded == index ? nil : index
                    } label: {
                        VStack(alignment: .leading, spacing: 20) {
                            Text(question.title).font(.system(size: 32, weight: .medium))
                            if expanded == index {
                                if let answer = question.solution { Text(answer).font(.system(size: 28)) }
                                ForEach(question.imgs ?? [], id: \.self) { link in
                                    AsyncImage(url: URL(string: normalizeImageURL(link))) { image in
                                        image.resizable().scaledToFit().frame(maxHeight: 320)
                                    } placeholder: { ProgressView() }
                                }
                            }
                        }.padding(30).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(HelpTileStyle())
                    .focused($focus, equals: .question(index))
                    .accessibilityIdentifier("help.question." + String(index))
                }
            }
        }
    }

    private func loadTips() async {
        guard tips.isEmpty else { return }
        tipError = nil
        do { tips = try await BiliWebCatalog.get("/x/tv/short_feedback_docs") }
        catch { if !Task.isCancelled { tipError = error.localizedDescription } }
    }
}

private struct HelpTileStyle: ButtonStyle {
    @Environment(\.isFocused) private var focused
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(focused ? .black : .white)
            .background(focused ? Color(white: 0.93) : Color(white: 0.13), in: RoundedRectangle(cornerRadius: 8))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}
