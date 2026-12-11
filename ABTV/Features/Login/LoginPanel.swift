import SwiftUI

struct LoginPanel: View {
    let auth: AuthStore
    let dismiss: () -> Void

    private enum Field { case qr, agreement, skip }
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = LoginModel()
    @State private var refresh = 0
    @State private var showingAgreement = false
    @FocusState private var focus: Field?

    private let titles = ["随时随地看", "多设备同步", "追更更及时", "免费看高清"]
    private let icons = ["play.tv", "arrow.triangle.2.circlepath", "bell.badge", "4k.tv"]
    private let ink = Color(white: 33 / 255)
    private let light = Color(white: 238 / 255)

    var body: some View {
        VStack(spacing: 0) {
            Text("手机登录，观看更随心")
                .font(.system(size: 48, weight: .bold))
                .frame(height: 58)
                .padding(.top, 92)

            HStack(spacing: 0) {
                ForEach(titles.indices, id: \.self) { index in
                    VStack(spacing: 20) {
                        Image(systemName: icons[index])
                            .font(.system(size: 40, weight: .medium))
                            .foregroundStyle(light)
                            .frame(width: 60, height: 60)
                            .accessibilityHidden(true)
                        Text(titles[index])
                            .font(.system(size: 24))
                            .foregroundStyle(light.opacity(0.7))
                            .frame(height: 30)
                    }
                    .frame(width: 204)
                }
            }
            .padding(.top, 60)

            Button { refresh += 1 } label: {
                VStack(spacing: 20) {
                    codeContent.frame(width: 390, height: 390)
                    Text("哔哩哔哩扫码登录 · 按确定键刷新")
                        .font(.system(size: 22))
                        .foregroundStyle(ink)
                }
                .padding(.top, 20)
                .frame(width: 430, height: 480, alignment: .top)
                .background(.white, in: RoundedRectangle(cornerRadius: 20))
                .padding(9)
                .overlay {
                    if focus == .qr {
                        RoundedRectangle(cornerRadius: 24).strokeBorder(light, lineWidth: 5)
                    }
                }
            }
            .buttonStyle(LoginButtonStyle())
            .focused($focus, equals: .qr)
            .accessibilityLabel(codeAccessibilityLabel)
            .accessibilityHint("按确定键刷新二维码")
            .accessibilityIdentifier("login.qr")
            .padding(.top, 21)

            Button { showingAgreement = true } label: {
                Text("登录即代表您同意《用户协议》和《隐私协议》")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(focus == .agreement ? ink : light.opacity(0.7))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 11)
                    .background(focus == .agreement ? light : Color.white.opacity(0.1), in: Capsule())
            }
            .buttonStyle(LoginButtonStyle())
            .focused($focus, equals: .agreement)
            .padding(.top, 41)

            Button(action: dismiss) {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 24, weight: .semibold))
                        .frame(width: 35, height: 30)
                    Text("跳过登录")
                }
                .font(.system(size: 24))
                .foregroundStyle(focus == .skip ? ink : light)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(focus == .skip ? light : .clear, in: Capsule())
            }
            .buttonStyle(LoginButtonStyle())
            .focused($focus, equals: .skip)
            .accessibilityLabel("跳过登录")
            .accessibilityIdentifier("login.skip")
            .padding(.top, 28)
            Spacer(minLength: 0)
        }
        .frame(width: 943, height: 1080)
        .foregroundStyle(light)
        .background(ink)
        .onAppear { focus = .qr }
        .onExitCommand(perform: dismiss)
        .sheet(isPresented: $showingAgreement) { LoginAgreementsView() }
        .task(id: RequestKey(refresh: refresh, active: scenePhase != .background)) {
            if scenePhase != .background { await model.run(with: auth) }
        }
    }

    @ViewBuilder private var codeContent: some View {
        switch model.phase {
        case .waiting(let image):
            Image(decorative: image, scale: 1).resizable().interpolation(.none)
        case .loading:
            ProgressView().tint(ink)
        case .scanned:
            VStack(spacing: 22) {
                Image(systemName: "checkmark.circle").font(.system(size: 62))
                Text("请在手机上确认登录").font(.system(size: 28))
            }.foregroundStyle(ink)
        case .failed(let reason):
            VStack(spacing: 18) {
                Image(systemName: "arrow.clockwise").font(.system(size: 50))
                Text(reason).font(.system(size: 28)).multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
                Text("按确定键刷新").font(.system(size: 22))
            }.foregroundStyle(ink)
        }
    }

    private var codeAccessibilityLabel: String {
        switch model.phase {
        case .waiting: "哔哩哔哩登录二维码"
        case .loading: "正在加载二维码"
        case .scanned: "已扫码，请在手机上确认登录"
        case .failed(let reason): "二维码加载失败，\(reason)，按确定键刷新"
        }
    }

    private struct RequestKey: Equatable {
        let refresh: Int
        let active: Bool
    }
}

private struct LoginButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.85 : 1)
    }
}
