import SwiftUI

struct SearchKeyboard: View {
    @Binding var query: String
    let submit: (String) -> Void

    private enum Target: Hashable {
        case systemTab, phoneTab, clear, delete, platformKeyboard, letter(String)
    }
    @FocusState private var focused: Target?
    private let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ1234567890").map(String.init)
    private let gray = Color(white: 238 / 255)
    private let ink = Color(white: 33 / 255)
    private let panel = Color(white: 13 / 255)

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button {
                    focused = .letter("R")
                } label: {
                    Text("系统搜索")
                        .font(.system(size: 40, weight: .bold))
                        .foregroundStyle(focused == .systemTab ? ink : gray)
                        .frame(width: 240, height: 70)
                        .background(focused == .systemTab ? .white : .clear, in: Capsule())
                }
                .buttonStyle(BareTVButtonStyle())
                .focusEffectDisabled()
                .focused($focused, equals: .systemTab)
                .overlay(alignment: .bottom) {
                    if focused != .systemTab && focused != .phoneTab {
                        Capsule().fill(Color(red: 1, green: 77 / 255, blue: 131 / 255))
                            .frame(width: 50, height: 8)
                    }
                }
                systemField(title: "手机搜索", target: .phoneTab, width: 240, height: 70)
            }
            .padding(.bottom, 30)
            HStack(spacing: 20) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 24, weight: .medium))
                    .frame(width: 28, height: 28)
                    .opacity(0.4)
                Text(query.isEmpty ? "输入关键字或关键字首字母" : query)
                    .font(.system(size: 32))
                    .foregroundStyle(query.isEmpty ? gray.opacity(0.4) : .white)
                    .lineLimit(1)
                    .truncationMode(query.isEmpty ? .tail : .head)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, 24)
            .frame(width: 480, height: 81)
            .overlay(alignment: .bottom) { Rectangle().fill(gray.opacity(0.4)).frame(height: 1) }

            HStack {
                editButton("清空", symbol: "trash", target: .clear) { query = "" }
                Spacer()
                editButton("退格", symbol: "delete.left", target: .delete) {
                    if !query.isEmpty { query.removeLast() }
                }
            }
            .padding(.vertical, 40)

            VStack(alignment: .leading, spacing: 5) {
                ForEach(0..<6) { row in
                    HStack(spacing: 0) {
                        ForEach(letters[(row * 6)..<((row + 1) * 6)], id: \.self) { letter in
                            let active = focused == .letter(letter)
                            Button {
                                if query.count < 20 { query.append(letter) }
                            } label: {
                                Text(letter)
                                    .font(.system(size: 36))
                                    .frame(width: 75, height: 75)
                                    .foregroundStyle(active ? ink : .white.opacity(0.7))
                                    .background(active ? gray : .clear, in: RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(BareTVButtonStyle())
                            .focusEffectDisabled()
                            .focused($focused, equals: .letter(letter))
                            .accessibilityIdentifier("search.key." + letter)
                            .frame(width: 80, height: 75, alignment: .leading)
                        }
                    }
                }
            }
            .padding(.bottom, 40)
            systemField(title: "系统键盘", target: .platformKeyboard, width: 480, height: 80)
        }
        .frame(width: 480)
        .padding(.top, 90)
        .frame(width: 660, height: 1080, alignment: .top)
        .background(panel)
        .focusSection()
        .defaultFocus($focused, .letter("R"))
    }

    private func systemField(title: String, target: Target, width: CGFloat, height: CGFloat) -> some View {
        let active = focused == target
        let phone = target == .phoneTab
        let limitedQuery = Binding(get: { query }, set: { query = String($0.prefix(20)) })
        return TextField("输入关键字或关键字首字母", text: limitedQuery)
            .textFieldStyle(.plain)
            .focusEffectDisabled()
            .submitLabel(.search)
            .onSubmit { submit(query) }
            .focused($focused, equals: target)
            .frame(width: width, height: height)
            .overlay {
                ZStack {
                    panel
                    Capsule().fill(active ? gray : (phone ? panel : ink))
                    Text(title)
                        .font(.system(size: phone ? 40 : 28))
                        .foregroundStyle(active ? ink : (phone ? Color(white: 0.6) : gray.opacity(0.7)))
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .accessibilityLabel(title)
            .accessibilityIdentifier(phone ? "search.phone" : "search.systemKeyboard")
    }

    private func editButton(_ title: String, symbol: String, target: Target,
                            action: @escaping () -> Void) -> some View {
        let active = focused == target
        return Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 24, weight: .medium))
                    .frame(width: 28, height: 28)
                Text(title).font(.system(size: 28))
            }
            .foregroundStyle(active ? ink : gray.opacity(0.7))
            .frame(width: 160, height: 60)
            .background(active ? gray : ink, in: Capsule())
        }
        .buttonStyle(BareTVButtonStyle())
        .focusEffectDisabled()
        .focused($focused, equals: target)
        .accessibilityLabel(title)
    }
}
