import SwiftUI

struct HomeHistoryCard: View {
    let isLoggedIn: Bool
    let focused: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(white: 33 / 255))
                .padding(9)
            HStack(spacing: 10) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 32, weight: .semibold))
                    .frame(width: 40, height: 40)
                Text("历史记录")
                    .font(.system(size: 36, weight: .bold))
            }
            .foregroundStyle(.white.opacity(focused ? 1 : 0.7))
            .padding(.leading, 49)
            .padding(.top, 77)
            Text(isLoggedIn ? "点击查看全部观看历史" : "登录账号同步历史记录")
                .font(.system(size: 24))
                .foregroundStyle(.white.opacity(0.7))
                .padding(.leading, 49)
                .padding(.top, 137)
        }
        .frame(width: 426, height: 248)
        .overlay {
            if focused {
                RoundedRectangle(cornerRadius: 12).strokeBorder(.white, lineWidth: 5)
            }
        }
        .contentShape(Rectangle())
    }
}
