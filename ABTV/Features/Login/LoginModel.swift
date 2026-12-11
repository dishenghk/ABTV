import CoreGraphics
import Foundation
import Observation
import OSLog

@MainActor
@Observable
final class LoginModel {
    enum Phase {
        case loading
        case waiting(CGImage)
        case scanned
        case failed(String)
    }

    private static let log = Logger(subsystem: "com.abtv.appletv", category: "Login")
    private(set) var phase = Phase.loading

    func run(with auth: AuthStore) async {
        var stage = "request"
        do {
            while !Task.isCancelled {
                stage = "request"
                phase = .loading
                Self.log.notice("stage=request")
                let ticket = try await auth.requestTVQRCode()
                try Task.checkCancellation()
                guard let image = LoginQRCode.render(ticket.url) else {
                    Self.log.error("stage=render_failed")
                    phase = .failed("Apple TV 无法显示二维码")
                    return
                }
                phase = .waiting(image)
                Self.log.notice("stage=ready")
                stage = "poll"
                var retriedPoll = false
                poll: while true {
                    try await Task.sleep(for: .seconds(2))
                    do {
                        let result = try await auth.pollTVQRCode(authCode: ticket.authCode)
                        try Task.checkCancellation()
                        switch result {
                        case .waiting: break
                        case .scanned:
                            if case .waiting = phase {
                                phase = .scanned
                                Self.log.notice("stage=scanned")
                            }
                        case .expired:
                            Self.log.notice("stage=expired")
                            break poll
                        case .authenticated:
                            Self.log.notice("stage=authenticated")
                            return
                        }
                        retriedPoll = false
                    } catch let error as URLError where
                        !retriedPoll && (error.code == .networkConnectionLost || error.code == .timedOut) {
                        try Task.checkCancellation()
                        retriedPoll = true
                    }
                }
            }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            let failure = Self.failure(for: error, polling: stage == "poll")
            Self.log.error("stage=\(stage, privacy: .public) code=\(failure.code, privacy: .public)")
            phase = .failed(failure.message)
        }
    }

    static func failure(for error: Error, polling: Bool) -> (message: String, code: Int) {
        if let api = error as? BiliAPIError {
            switch api {
            case .network(let underlying):
                return failure(for: underlying, polling: polling)
            case .apiError(let code, _):
                return ("哔哩哔哩登录服务返回错误（\(code)）", code)
            case .httpStatus(let status):
                return ("哔哩哔哩登录服务返回 HTTP \(status)", status)
            case .invalidURL, .emptyData, .decoding:
                return (polling ? "登录服务返回的扫码结果无效" : "登录服务返回的二维码数据无效", 0)
            }
        }
        if error is KeychainBiliSessionStorage.StorageError {
            return ("Apple TV 无法保存登录状态", 0)
        }
        guard let network = error as? URLError else {
            return (polling ? "无法获取扫码状态" : "无法获取登录二维码", 0)
        }
        let message: String
        switch network.code {
        case .notConnectedToInternet:
            message = "Apple TV 未连接到互联网"
        case .networkConnectionLost:
            message = "Apple TV 的网络连接已中断"
        case .dnsLookupFailed, .cannotFindHost:
            message = "无法解析登录服务器域名，请检查网络或 DNS"
        case .cannotConnectToHost:
            message = "无法连接到哔哩哔哩登录服务器"
        case .timedOut:
            message = "连接哔哩哔哩登录服务超时"
        case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRejected,
             .clientCertificateRequired, .appTransportSecurityRequiresSecureConnection:
            message = "无法建立安全连接，请检查 Apple TV 的日期与网络"
        default:
            message = "登录服务网络错误（\(network.errorCode)）"
        }
        return (message, network.errorCode)
    }
}
