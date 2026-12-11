import Foundation

struct BiliHelp: Decodable {
    let tabs: [Tab]

    struct Tab: Decodable, Identifiable {
        let id: String
        let type: Int
        let name: String
        let list: [Question]?
        let ext: Links?

        struct Links: Decodable {
            let feedLink: String?
            let jumpUrl: String?
        }
    }

    struct Question: Decodable {
        let title: String
        let solution: String?
        let imgs: [String]?
    }

    struct Tip: Decodable, Identifiable {
        let type: String
        let doc: String
        var id: String { type }
        static let subjects = [("483", "播放卡顿"), ("484", "音画不同步"), ("482", "黑屏、花屏"),
                               ("486", "频繁加载失败"), ("487", "闪退、设备响应慢"), ("488", "无法播放")]

        var text: String {
            doc.replacingOccurrences(of: "(?i)<br\\s*/?>", with: "\n", options: .regularExpression)
                .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                .replacingOccurrences(of: "&nbsp;", with: " ")
                .replacingOccurrences(of: "&amp;", with: "&")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}
