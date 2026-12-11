import Foundation

enum BiliAPIError: LocalizedError {
    case invalidURL
    case network(Error)
    case httpStatus(Int)
    case apiError(code: Int, message: String)
    case decoding(Error)
    case emptyData

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "无效的请求地址"
        case .network(let err):
            return "网络错误: \(err.localizedDescription)"
        case .httpStatus(let code):
            return "HTTP 错误 (\(code))"
        case .apiError(let code, let message):
            return "接口错误 (\(code)): \(message)"
        case .decoding(let err):
            return "数据解析失败: \(err.localizedDescription)"
        case .emptyData:
            return "服务器返回空数据"
        }
    }
}

struct BiliResponse<T: Decodable>: Decodable {
    let code: Int
    let displayMessage: String
    let payload: T?

    private enum CodingKeys: String, CodingKey { case code, message, msg, data, result }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        code = try fields.decode(Int.self, forKey: .code)
        displayMessage = try fields.decodeIfPresent(String.self, forKey: .message)
            ?? fields.decodeIfPresent(String.self, forKey: .msg) ?? "未知错误"
        guard code == 0 else {
            payload = nil
            return
        }
        payload = try fields.decodeIfPresent(T.self, forKey: .data)
            ?? fields.decodeIfPresent(T.self, forKey: .result)
    }
}
