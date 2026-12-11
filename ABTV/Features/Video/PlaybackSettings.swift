import AVFoundation

struct PlaybackQualityMenu: Equatable {
    struct Choice: Identifiable, Equatable {
        let id: Int
        let title: String
    }
    var current: Int?
    var choices: [Choice] = []

    init() {}

    init(response: TVPlayURLResponse, current: Int?) {
        self.current = current
        let accepted = response.acceptQuality ?? []
        let descriptions = response.acceptDescription ?? []
        let formats = response.supportFormats ?? []
        let ids = Set(accepted + formats.map(\.quality) + [current].compactMap { $0 })
        choices = ids.filter { $0 > 0 && ($0 != 120 || PlayerLab.fourKState != 0) }.sorted(by: >).compactMap { level in
            let format = formats.first { $0.quality == level }
            let index = accepted.firstIndex(of: level)
            let legacy = index.flatMap { descriptions.indices.contains($0) ? descriptions[$0] : nil }
            guard let title = [format?.newDescription, format?.displayDesc, legacy].compactMap({ $0 }).first(where: { !$0.isEmpty })
            else { return nil }
            return Choice(id: level, title: title)
        }
    }
}

enum TVPlaybackSpeed {
    static let values: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]
    static func title(_ speed: Float) -> String { "\(String(speed))x" }
    static func apply(_ speed: Float, to player: AVPlayer) {
        guard values.contains(speed) else { return }
        let playing = player.rate > 0
        player.defaultRate = speed
        if playing { player.rate = speed }
    }
}
