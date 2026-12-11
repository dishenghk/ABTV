import AVFoundation

struct PlaybackLoudness: Decodable {
    let measuredI, measuredTp, measuredLra, measuredThreshold, targetI, targetTp: Double?
    let multiSceneArgs: [String: Level]?

    private enum CodingKeys: String, CodingKey {
        case measuredI, measuredTp, measuredLra, measuredThreshold, targetI, targetTp, multiSceneArgs
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        func level(_ key: CodingKeys) -> Double? { (try? fields.decode(Level.self, forKey: key))?.value }
        measuredI = level(.measuredI)
        measuredTp = level(.measuredTp)
        measuredLra = level(.measuredLra)
        measuredThreshold = level(.measuredThreshold)
        targetI = level(.targetI)
        targetTp = level(.targetTp)
        multiSceneArgs = try? fields.decode([String: Level].self, forKey: .multiSceneArgs)
    }

    struct Level: Decodable {
        let value: Double?
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            value = (try? container.decode(Double.self)) ?? (try? container.decode(String.self)).flatMap(Double.init)
        }
    }

    var linearGain: Float? {
        guard let measuredI, (-99...0).contains(measuredI),
              let measuredTp, (-99...99).contains(measuredTp),
              let measuredLra, (0...99).contains(measuredLra),
              let measuredThreshold, (-99...0).contains(measuredThreshold),
              let targetI, let targetTp, targetTp <= 0 else { return nil }
        if let threshold = multiSceneArgs?["undersized_target_i"]?.value, measuredI < threshold { return nil }
        let normal = multiSceneArgs?["normal_target_i"]?.value
        let target = normal.flatMap { $0 == 0 ? nil : $0 } ?? targetI
        guard (-99...0).contains(target) else { return nil }
        // A single gain preserves dynamics and must leave room for the measured true peak.
        return Float(pow(10, min(target - measuredI, targetTp - measuredTp) / 20))
    }

    static func mix(gain: Float, track: AVAssetTrack) -> AVAudioMix? {
        guard let tap = BiliCreatePlaybackGain(gain) else { return nil }
        let input = AVMutableAudioMixInputParameters(track: track)
        input.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [input]
        return mix
    }
}
