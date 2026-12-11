import Foundation

struct TVCommandDanmaku: Identifiable {
    enum Style: String {
        case sharePrompt = "#YST_INCREASE_ATTENTION#"
        case booking = "#YST_BOOKING#"
        case seasonFollow = "#YST_OGV_FOLLOW#"
        case follow = "#YST_FOLLOW#"
        case feedback = "#YST_FEEDBACK_FEED#"
        case question = "#YST_QUESTION_FEED#"
        case horizontalQuestion = "#YST_QUESTION_HORIZONAL#"
    }

    struct Option: Decodable {
        let id: String
        let content: String
        let toast: String?
        let image: String?
        let selected: Bool?
        private enum CodingKeys: String, CodingKey { case id, content, image, selected, toast }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            if let number = try? fields.decode(Int64.self, forKey: .id) { id = String(number) }
            else { id = try fields.decodeIfPresent(String.self, forKey: .id) ?? "" }
            toast = try fields.decodeIfPresent(String.self, forKey: .toast)
            content = try fields.decode(String.self, forKey: .content)
            image = try fields.decodeIfPresent(String.self, forKey: .image)
            selected = (try? fields.decode(Bool.self, forKey: .selected)) ?? ((try? fields.decode(Int.self, forKey: .selected)) == 1)
        }
    }

    struct Subscription: Decodable {
        let sid, bookingId, bookingTp: String?
        let needLoginFlag, appearType: Int?
        let booked: Bool
        let coverImg, bookingToast, onlineTime, toast1, desc, buttonIcon, subtitle: String?

        private enum CodingKeys: String, CodingKey {
            case sid, bookingId, bookingTp, needLoginFlag, appearType, booked, coverImg, bookingToast, onlineTime, toast1, desc, buttonIcon, subtitle
        }
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            func value(_ key: CodingKeys) -> String? {
                (try? fields.decode(String.self, forKey: key)) ?? (try? fields.decode(Int64.self, forKey: key)).map(String.init)
            }
            sid = value(.sid)
            bookingId = value(.bookingId)
            bookingTp = value(.bookingTp)
            needLoginFlag = value(.needLoginFlag).flatMap(Int.init)
            appearType = value(.appearType).flatMap(Int.init)
            booked = (try? fields.decode(Bool.self, forKey: .booked)) ?? (value(.booked) == "1")
            coverImg = value(.coverImg)
            bookingToast = value(.bookingToast)
            onlineTime = value(.onlineTime)
            toast1 = value(.toast1)
            desc = value(.desc)
            buttonIcon = value(.buttonIcon)
            subtitle = value(.subtitle)
        }
    }

    struct Extra: Decodable {
        let subscription: Subscription
        let duration: Int?
        struct Source: Decodable {
            let fid: Int64?
            let aid: Int64?
            private enum CodingKeys: String, CodingKey { case fid, aid }
            init(from decoder: Decoder) throws {
                let fields = try decoder.container(keyedBy: CodingKeys.self)
                func value(_ key: CodingKeys) -> Int64? {
                    (try? fields.decode(Int64.self, forKey: key)) ?? (try? fields.decode(String.self, forKey: key)).flatMap(Int64.init)
                }
                fid = value(.fid)
                aid = value(.aid)
            }
        }
        let infocExt: Source?
        let clickDuration: Int?
        let toast: String?
        let toast2: String?
        let buttonText: String?
        let dynamicText: [String]?
        let icon: String?
        let cover: String?
        let options: [Option]?
        let qid: String?

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            subscription = try Subscription(from: decoder)
            duration = try fields.decodeIfPresent(Int.self, forKey: .duration)
            infocExt = try fields.decodeIfPresent(Source.self, forKey: .infocExt)
            clickDuration = try fields.decodeIfPresent(Int.self, forKey: .clickDuration)
            toast = try fields.decodeIfPresent(String.self, forKey: .toast)
            toast2 = try fields.decodeIfPresent(String.self, forKey: .toast2)
            buttonText = try fields.decodeIfPresent(String.self, forKey: .buttonText)
            dynamicText = try fields.decodeIfPresent([String].self, forKey: .dynamicText)
            icon = try fields.decodeIfPresent(String.self, forKey: .icon)
            cover = try fields.decodeIfPresent(String.self, forKey: .cover)
            options = try fields.decodeIfPresent([Option].self, forKey: .options)
            qid = (try? fields.decode(String.self, forKey: .qid)) ?? (try? fields.decode(Int64.self, forKey: .qid)).map(String.init)
        }

        private enum CodingKeys: String, CodingKey {
            case duration, infocExt, clickDuration, toast, toast2, buttonText, dynamicText, icon, cover, options, qid
        }
    }

    let id: String
    let style: Style
    let progress: Int
    let content: String
    let extra: Extra

    func canAppear(at milliseconds: Double) -> Bool {
        guard milliseconds.isFinite else { return false }
        guard let duration = extra.duration, duration > 0 else { return milliseconds > Double(progress) }
        return milliseconds >= Double(progress) && milliseconds <= Double(progress) + Double(duration)
    }

    static func load(item: VideoCardItem, cid: Int64) async throws -> [Self] {
        guard item.aid > 0 || (item.epId ?? 0) > 0, cid > 0 else { return [] }
        var body = Data()
        func appendVarint(_ value: UInt64) {
            var n = value
            while n >= 128 { body.append(UInt8(n & 127) | 128); n >>= 7 }
            body.append(UInt8(n))
        }
        func number(_ field: UInt64, _ value: Int64) {
            guard value > 0 else { return }
            appendVarint(field << 3)
            appendVarint(UInt64(value))
        }
        func string(_ field: UInt64, _ value: String) {
            let bytes = value.utf8
            appendVarint((field << 3) | 2)
            appendVarint(UInt64(bytes.count))
            body.append(contentsOf: bytes)
        }
        number(1, item.aid)
        number(2, cid)
        number(3, item.uploaderID ?? 0)
        string(5, "0.0.1")
        string(6, "service_danmaku")
        number(7, item.seasonId ?? 0)
        number(11, item.epId ?? 0)
        var length = UInt32(body.count).bigEndian
        var frame = Data([0])
        withUnsafeBytes(of: &length) { frame.append(contentsOf: $0) }
        frame.append(body)
        let url = URL(string: "https://grpc.biliapi.net/bilibili.tv.interface.v1.DM/TvViewProgress")!
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.httpBody = frame
        request.setValue("application/grpc", forHTTPHeaderField: "Content-Type")
        request.setValue("trailers", forHTTPHeaderField: "TE")
        let (data, response) = try await URLSession.shared.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.mimeType?.hasPrefix("application/grpc") == true else { return [] }
        return try decode(frame: data)
    }

    static func decode(frame: Data) throws -> [Self] {
        guard frame.count >= 5, frame.first == 0 else { throw CocoaError(.fileReadCorruptFile) }
        let size = frame.dropFirst().prefix(4).reduce(0) { ($0 << 8) | Int($1) }
        guard size == frame.count - 5 else { throw CocoaError(.fileReadCorruptFile) }
        var reply = ProtobufFields(data: frame.dropFirst(5))
        var commands: [Self] = []
        while let tag = try reply.next() {
            guard tag == 10 else { try reply.skip(tag); continue }
            var guide = ProtobufFields(data: try reply.bytes())
            while let field = try guide.next() {
                guard field == 18 else { try guide.skip(field); continue }
                let message = try guide.bytes()
                if let entry = try? command(message) { commands.append(entry) }
            }
        }
        return commands.sorted { $0.progress < $1.progress }
    }

    private static func command(_ data: Data) throws -> Self? {
        var fields = ProtobufFields(data: data)
        var name = "", content = "", id = "", progress = 0
        var numericID = 0
        var payload = Data()
        while let tag = try fields.next() {
            switch tag {
            case 8: numericID = try fields.integer()
            case 34: name = String(decoding: try fields.bytes(), as: UTF8.self)
            case 42: content = String(decoding: try fields.bytes(), as: UTF8.self)
            case 48: progress = try fields.integer()
            case 74: payload = try fields.bytes()
            case 82: id = String(decoding: try fields.bytes(), as: UTF8.self)
            default: try fields.skip(tag)
            }
        }
        let tag = name.uppercased()
        guard let style = tag == "#YST_FOLLOW_CUSTOM#" ? .follow : Style(rawValue: tag), progress >= 0 else { return nil }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let extra = try decoder.decode(Extra.self, from: payload)
        switch style {
        case .booking:
            guard extra.subscription.appearType != 1, extra.subscription.bookingId?.isEmpty == false,
                  extra.subscription.bookingTp?.isEmpty == false else { return nil }
        case .seasonFollow: guard extra.subscription.appearType != 1, extra.subscription.sid?.isEmpty == false else { return nil }
        case .follow: guard (extra.infocExt?.fid ?? 0) > 0 else { return nil }
        case .feedback: guard extra.options?.isEmpty == false else { return nil }
        case .question, .horizontalQuestion:
            guard extra.options?.isEmpty == false, extra.qid != nil else { return nil }
        case .sharePrompt: break
        }
        return Self(id: id.isEmpty ? "\(numericID):\(name):\(progress)" : id, style: style, progress: progress, content: content, extra: extra)
    }
}
