import SwiftUI

struct TransportActionLabel: View {
    let title: String
    enum Icon {
        case symbol(String, active: Bool = false)
    }

    let icon: Icon
    let focused: Bool

    private static let activeAccent = Color(red: 1, green: 97 / 255, blue: 134 / 255)

    private var symbolName: String {
        switch icon {
        case .symbol(let name, _): name
        }
    }

    private var isActive: Bool {
        switch icon {
        case .symbol(_, let active): active
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbolName)
                .font(.system(size: 26, weight: .semibold))
                .frame(width: 36, height: 36)
                .foregroundStyle(
                    focused ? Color(white: 33 / 255) :
                        (isActive ? Self.activeAccent : .white.opacity(0.78))
                )
                .accessibilityHidden(true)
            if focused {
                Text(title).font(.system(size: 28, weight: .bold)).lineLimit(1)
            }
        }
        .foregroundStyle(Color(white: 33 / 255))
        .padding(.leading, focused ? 30 : 18)
        .padding(.trailing, focused ? 35 : 18)
        .frame(height: 72).fixedSize()
        .background(focused ? .white : Color(white: 33 / 255), in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }
}
