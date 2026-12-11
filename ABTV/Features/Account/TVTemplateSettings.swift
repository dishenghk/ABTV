import SwiftUI

enum PlayerLab {
    static let speedKey = "player.lab.speed"
    static let fourKKey = "player.lab.4k"
    static let interactionKey = "player.lab.interaction"

    static var fourKState: Int { UserDefaults.standard.object(forKey: fourKKey) as? Int ?? -1 }
    static func requestedQuality(_ requested: Int, fourKState: Int) -> Int {
        requested == 120 && fourKState == 0 ? 80 : requested
    }
}

struct TVSettingsResponse: Decodable {
    struct Group: Decodable {
        struct Radio: Decodable {
            let labels: [String]?
            var selected: Int?
        }
        let name: String?
        let label: String?
        let desc: String?
        var radio: Radio?
    }
    var list: [Group]?
    var logoffQrCodeUrl: String?
    var logoffTitle: String?

    @MainActor static func submit(name: String, index: Int, lab: Bool) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["settings": [["name": name, "radio_selected": index]]])
        let path = "/x/tv/setting/privacy_submit"
        if lab {
            _ = try await BiliAccountAction.post(path, fields: [URLQueryItem(name: "body", value: String(decoding: body, as: UTF8.self))], auth: .shared)
        } else {
            let url = try BiliWebCatalog.requestURL(path, [:])
            var request = try BiliAccountAction.request(for: url, auth: .shared)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.httpBody = body
            _ = try await BiliAccountAction.send(request)
        }
    }
}

struct TVTemplateSettings: View {
    let lab: Bool
    @AppStorage(PlayerLab.speedKey) private var speed = -1
    @AppStorage(PlayerLab.fourKKey) private var fourK = -1
    @AppStorage(PlayerLab.interactionKey) private var interaction = 0
    @State private var data: TVSettingsResponse?
    @State private var loadFailed = false
    @State private var revision = 0
    @State private var message: String?
    @State private var saving: Task<Void, Never>?
    @State private var confirmLogoff = false
    @State private var showLogoff = false
    @FocusState private var focused: String?
    private let titleChoices = ["自动", "开启", "关闭"]
    private let values = [-1, 1, 0]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: lab ? 40 : 76) {
                Text(lab ? "播放实验室" : "隐私设置").font(.system(size: 44, weight: .bold))
                if lab {
                    Text("ABTV 致力于打造便捷、流畅、沉浸的大屏观看体验。\n为保证观看的流畅，部分能力已为你默认关闭。你可以依据设备实际表现对以下功能进行自定义更改。")
                        .font(.system(size: 28))
                    Text("自定义设置").font(.system(size: 28))
                    choices("倍速", id: "speed", labels: titleChoices, selected: values.firstIndex(of: speed), desc: nil) { speed = values[$0] }
                    choices("4K", id: "4k", labels: titleChoices, selected: values.firstIndex(of: fourK),
                            desc: "4K清晰度仅在当前视频支持该清晰度时展示") { fourK = values[$0] }
                }
                if let groups = data?.list {
                    ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                        if (!lab || index == 0), let labels = group.radio?.labels, !labels.isEmpty {
                            choices(group.label ?? "", id: "group.\(index)", labels: labels,
                                    selected: lab ? interaction : group.radio?.selected, desc: group.desc) { option in
                                save(group: group, index: index, option: option)
                            }
                        }
                    }
                    if !lab && groups.isEmpty { Text("什么都还没有呢 (￣▽￣)") }
                    if !lab && !groups.isEmpty {
                        button("注销账号", id: "logoff") {
                            if !AuthStore.shared.isLoggedIn { message = "游客账号不支持注销哦~" }
                            else { confirmLogoff = true }
                        }
                    }
                } else if !lab {
                    if loadFailed { button("重新加载", id: "retry") { revision += 1 } }
                    else { ProgressView() }
                }
                if lab {
                    button("恢复默认配置", id: "reset") {
                        guard saving == nil else { return }
                        speed = -1
                        fourK = -1
                        interaction = 0
                    }
                }
                if let message { Text(message).font(.system(size: 24)) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 82).padding(.top, 60).padding(.bottom, 106)
        }
        .foregroundStyle(.white)
        .task(id: revision) {
            loadFailed = false
            do {
                let result: TVSettingsResponse = try await BiliWebCatalog.get(lab ? "/x/tv/setting/player" : "/x/tv/setting/privacy")
                try Task.checkCancellation()
                data = result
            } catch { if !Task.isCancelled { loadFailed = true } }
        }
        .onDisappear { saving?.cancel() }
        .alert("注销账号", isPresented: $confirmLogoff) {
            Button("再想想", role: .cancel) {}
            Button("继续注销") { showLogoff = true }
        } message: {
            Text("注销后该账号的个人信息将被删除，请谨慎操作！")
        }
        .fullScreenCover(isPresented: $showLogoff) {
            VStack(spacing: 28) {
                Text(data?.logoffTitle ?? "注销账号")
                if let payload = data?.logoffQrCodeUrl, let image = LoginQRCode.render(payload) {
                    Image(decorative: image, scale: 1).interpolation(.none).resizable()
                        .frame(width: 400, height: 400)
                    Text("请用手机APP扫码")
                } else { Text("二维码暂不可用") }
                Button("返回") { showLogoff = false }
            }
        }
    }

    private func choices(_ title: String, id: String, labels: [String], selected: Int?, desc: String?,
                         choose: @escaping (Int) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !title.isEmpty { Text(title).font(.system(size: 28, weight: .bold)).foregroundStyle(.white.opacity(0.7)) }
            let row = HStack(spacing: 12) {
                ForEach(labels.indices, id: \.self) { index in
                    button(labels[index], id: "\(id).\(index)", selected: selected == index) {
                        if index != selected { choose(index) }
                    }
                    .onMoveCommand { direction in
                        move(direction, from: id, column: index)
                    }
                }
            }
            if labels.count <= (lab ? 4 : 7) {
                row
            } else {
                ScrollView(.horizontal) { row }.scrollIndicators(.hidden)
            }
            if let desc, !desc.isEmpty {
                Text(desc).font(.system(size: 24)).foregroundStyle(.white.opacity(0.4)).padding(.top, 10)
            }
        }
    }

    private func move(_ direction: MoveCommandDirection, from row: String, column: Int) {
        var rows: [(id: String, count: Int)] = lab ? [("speed", 3), ("4k", 3)] : []
        for (index, group) in (data?.list ?? []).enumerated() where !lab || index == 0 {
            if let count = group.radio?.labels?.count, count > 0 { rows.append(("group.\(index)", count)) }
        }
        guard let index = rows.firstIndex(where: { $0.id == row }) else { return }
        switch direction {
        case .left: focused = "\(row).\(max(0, column - 1))"
        case .right: focused = "\(row).\(min(column + 1, rows[index].count - 1))"
        case .up, .down:
            let next = index + (direction == .up ? -1 : 1)
            if rows.indices.contains(next) {
                focused = "\(rows[next].id).\(min(column, rows[next].count - 1))"
            } else if direction == .down { focused = lab ? "reset" : "logoff" }
        default: break
        }
    }

    private func button(_ label: String, id: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        let active = focused == id
        return Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark").font(.system(size: 20, weight: .bold))
                    .frame(width: selected ? 20 : 0).opacity(selected ? 1 : 0).accessibilityHidden(true)
                Text(label).font(.system(size: 28, weight: active ? .bold : .regular))
            }
            .frame(width: lab ? 337 : 240, height: 80)
            .foregroundStyle(active ? Color(white: 33/255) : selected ? Color(red: 1, green: 97/255, blue: 134/255) : .white.opacity(0.7))
            .background(active ? .white : Color(white: 33/255), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(BareTVButtonStyle()).focused($focused, equals: id)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("template.setting." + id)
    }

    private func save(group: TVSettingsResponse.Group, index: Int, option: Int) {
        guard saving == nil, let name = lab ? "dm_command" : group.name else { return }
        message = nil
        saving = Task { @MainActor in
            defer { saving = nil }
            do {
                try await TVSettingsResponse.submit(name: name, index: option, lab: lab)
                try Task.checkCancellation()
                if lab { interaction = option }
                else { data?.list?[index].radio?.selected = option }
                message = "修改成功"
            } catch { if !Task.isCancelled { message = "修改失败" } }
        }
    }
}
