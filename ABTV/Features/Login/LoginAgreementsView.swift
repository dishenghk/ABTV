import SwiftUI

struct LoginAgreementsView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 45) {
            Text("用户协议与隐私政策").font(.title.bold())
            Text("使用手机相机扫码阅读").font(.headline)
            HStack(spacing: 80) {
                agreement("哔哩哔哩用户使用协议", path: "protocal/licence.html")
                agreement("哔哩哔哩隐私政策", path: "privacy-pc.html")
            }
            Button("返回") { dismiss() }
        }
        .onExitCommand { dismiss() }
    }

    private func agreement(_ title: String, path: String) -> some View {
        VStack(spacing: 20) {
            if let code = LoginQRCode.render("https://www.bilibili.com/blackboard/" + path) {
                Image(decorative: code, scale: 1).resizable().interpolation(.none)
                    .frame(width: 260, height: 260)
            }
            Text(title)
        }
    }
}
