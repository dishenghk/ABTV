import SwiftUI

@MainActor
struct AccountView: View {
    let auth: AuthStore
    let openLogin: () -> Void

    @State private var confirmSignOut = false
    @State private var showSignOutError = false
    @FocusState private var actionFocused: Bool
    @FocusState private var profileFocused: Bool

    private var profileName: String {
        if let name = auth.userInfo?.name, !name.isEmpty { return name }
        return auth.mid > 0 ? "UID \(auth.mid)" : "当前账号"
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 2 / 255, green: 9 / 255, blue: 19 / 255),
                         Color(red: 21 / 255, green: 30 / 255, blue: 44 / 255)],
                startPoint: .top, endPoint: .bottom
            )

            HStack(spacing: 60) {
                if auth.isLoggedIn {
                    AccountCard(title: profileName, selected: true, focused: profileFocused) {
                        AsyncImage(url: URL(string: normalizeImageURL(auth.userInfo?.face))) { phase in
                            if let image = phase.image {
                                image.resizable()
                            } else {
                                ZStack {
                                    Color(white: 0.24)
                                    Image(systemName: "person.fill")
                                        .font(.system(size: 74))
                                        .foregroundStyle(.white.opacity(0.68))
                                }
                            }
                        }
                    }
                    .focusable()
                    .focused($profileFocused)
                    .focusEffectDisabled()
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("当前账号，\(profileName)")
                }

                Button(action: performAccountAction) {
                    AccountCard(
                        title: auth.isLoggedIn ? "退出登录" : "添加新账号",
                        selected: false, focused: actionFocused
                    ) {
                        ZStack {
                            Color.white.opacity(actionFocused ? 0.22 : 0.12)
                            Image(systemName: auth.isLoggedIn ? "rectangle.portrait.and.arrow.right" : "plus")
                                .font(.system(size: 62, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                    }
                }
                .buttonStyle(.plain)
                .focused($actionFocused)
                .focusEffectDisabled()
                .accessibilityIdentifier(auth.isLoggedIn ? "account.signOut" : "account.login")
            }
        }
        .overlay(alignment: .topLeading) {
            Text("账号登录")
                .font(.system(size: 44))
                .foregroundStyle(.white)
                .padding(.leading, 90)
                .padding(.top, 60)
                .accessibilityAddTraits(.isHeader)
        }
        .alert("确定退出当前登录账号吗？", isPresented: $confirmSignOut) {
            Button("手滑了", role: .cancel) {}
            Button("确定", role: .destructive, action: signOut)
        }
        .alert("退出登录失败，请重试", isPresented: $showSignOutError) {
            Button("确定", role: .cancel) {}
        }
    }

    private func performAccountAction() {
        if auth.isLoggedIn {
            confirmSignOut = true
        } else {
            openLogin()
        }
    }

    private func signOut() {
        do {
            try auth.signOut()
        } catch {
            showSignOutError = true
        }
    }
}
