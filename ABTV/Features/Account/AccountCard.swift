import SwiftUI

struct AccountCard<Avatar: View>: View {
    let title: String
    let selected: Bool
    let focused: Bool
    @ViewBuilder let avatar: () -> Avatar

    var body: some View {
        VStack(spacing: 0) {
            avatar()
                .scaledToFill()
                .frame(width: 180, height: 180)
                .clipShape(Circle())
                .accessibilityHidden(true)
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 36, weight: .semibold))
                .foregroundStyle(focused ? .white : Color(red: 1, green: 97 / 255, blue: 134 / 255))
                .frame(width: 65, height: 70)
                .opacity(selected ? 1 : 0)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 32))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 20)
                .padding(.top, 5)
        }
        .frame(width: 260, height: 381)
        .background {
            let shape = RoundedRectangle(cornerRadius: 8)
            if focused {
                shape.fill(LinearGradient(
                    colors: [Color(red: 254 / 255, green: 79 / 255, blue: 120 / 255),
                             Color(red: 1, green: 100 / 255, blue: 115 / 255)],
                    startPoint: .bottomTrailing, endPoint: .topLeading
                ))
            } else {
                shape.fill(Color(white: 33 / 255))
            }
        }
    }
}
