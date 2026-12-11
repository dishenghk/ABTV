import Foundation
import Observation

struct TVQRCodeAuthData: Equatable {
    let url: String
    let authCode: String
}

enum QRCodePollStatus: Equatable {
    case waiting, scanned, expired, authenticated
}

struct BiliUserInfo: Codable, Equatable {
    let mid: Int64
    let name: String
    let face: String
    let level: Int?
    let vipStatus: Int?
    let vipLabelText: String?
}

@MainActor
@Observable
final class AuthStore {
    static let shared = AuthStore(client: BiliWebLoginClient(), storage: KeychainBiliSessionStorage())

    private let client: BiliWebLoginClient
    private let storage: any BiliSessionStorage
    private var session: BiliWebSession?
    @ObservationIgnored private var requestID = UUID()
    @ObservationIgnored private var activeCode: String?

    var isLoggedIn: Bool { session != nil }
    var userInfo: BiliUserInfo? { session?.profile }
    var mid: Int64 { userInfo?.mid ?? Int64(session?.cookies["DedeUserID"] ?? "") ?? 0 }

    init(client: BiliWebLoginClient, storage: any BiliSessionStorage) {
        self.client = client
        self.storage = storage
        if let saved = try? storage.load(), saved.hasCredential {
            session = saved
        }
    }

    func requestTVQRCode() async throws -> TVQRCodeAuthData {
        let id = UUID()
        requestID = id
        activeCode = nil
        let challenge = try await client.generateCode()
        try Task.checkCancellation()
        guard requestID == id else { throw CancellationError() }
        activeCode = challenge.authCode
        return challenge
    }

    func pollTVQRCode(authCode: String) async throws -> QRCodePollStatus {
        let id = requestID
        guard activeCode == authCode else { throw CancellationError() }
        let status = try await client.poll(code: authCode)
        try Task.checkCancellation()
        guard requestID == id, activeCode == authCode else { throw CancellationError() }
        switch status {
        case .waiting: return .waiting
        case .scanned: return .scanned
        case .expired:
            activeCode = nil
            return .expired
        case let .confirmed(newSession):
            try storage.save(newSession)
            session = newSession
            activeCode = nil
            return .authenticated
        }
    }

    func fetchUserProfile() async throws {
        guard var current = session else { return }
        do {
            let profile = try await client.profile(for: current)
            try Task.checkCancellation()
            guard session?.id == current.id else { return }
            current.profile = profile
            try storage.save(current)
            session = current
        } catch BiliAPIError.apiError(code: -101, message: _) {
            try Task.checkCancellation()
            guard session?.id == current.id else { return }
            try signOut()
        }
    }

    func cookieHeader(for url: URL) -> String? {
        session?.cookieHeader(for: url)
    }

    func signOut() throws {
        try storage.remove()
        requestID = UUID()
        activeCode = nil
        session = nil
    }
}

func normalizeImageURL(_ raw: String?) -> String {
    guard let raw, !raw.isEmpty else { return "" }
    if raw.hasPrefix("//") { return "https:\(raw)" }
    if raw.hasPrefix("http://") { return "https://" + raw.dropFirst("http://".count) }
    return raw
}
