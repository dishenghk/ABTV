import AVFoundation
import OSLog

@MainActor
final class FeedPreviewPreloader {
    private static let log = Logger(subsystem: "com.abtv.appletv", category: "FeedPreviewPreload")

    private struct Entry {
        let quality: Int
        let created: ContinuousClock.Instant
        let task: Task<VideoPlaybackModel.Prepared, Error>

        func isReusable(quality: Int) -> Bool {
            self.quality == quality && created.duration(to: .now) < .seconds(90)
        }
    }

    private var entries: [String: Entry] = [:]

    func update(current: VideoPlaybackSelection?, following: [VideoPlaybackSelection], quality: Int, player: AVPlayer?) async {
        var retained = Set(following.map(\.id))
        if let current { retained.insert(current.id) }
        for id in Array(entries.keys) where !retained.contains(id) || entries[id]?.isReusable(quality: quality) != true {
            entries.removeValue(forKey: id)?.task.cancel()
        }
        guard following.contains(where: { entries[$0.id] == nil }), let player, let item = player.currentItem else { return }
        // The default TV feed policy waits until the current video has two seconds ready ahead.
        while !Task.isCancelled && player.currentItem === item && item.status != .failed {
            if Self.hasPlayableBuffer(item.loadedTimeRanges.map(\.timeRangeValue), at: player.currentTime()) { break }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
        }
        guard !Task.isCancelled, player.currentItem === item, item.status != .failed else { return }
        for selection in following where entries[selection.id] == nil {
            let id = selection.id
            let task = Task(priority: .utility) {
                Self.log.debug("Preparing feed preview \(id, privacy: .public)")
                let result = try await VideoPlaybackModel.prepare(selection: selection, quality: quality)
                try Task.checkCancellation()
                IndexedPlaybackSource.preloadBeginning(of: result.item)
                Self.log.debug("Prepared feed preview \(id, privacy: .public)")
                return result
            }
            entries[id] = Entry(quality: quality, created: .now, task: task)
        }
    }

    static func hasPlayableBuffer(_ ranges: [CMTimeRange], at time: CMTime) -> Bool {
        guard time.isNumeric else { return false }
        let threshold = time + CMTime(value: 2, timescale: 1)
        var end = time
        for range in ranges.sorted(by: { $0.start < $1.start }) {
            guard range.start <= end else { break }
            end = max(end, range.end)
            if end >= threshold { return true }
        }
        return false
    }

    func take(_ selection: VideoPlaybackSelection, quality: Int) -> Task<VideoPlaybackModel.Prepared, Error>? {
        guard let entry = entries.removeValue(forKey: selection.id) else { return nil }
        guard entry.isReusable(quality: quality) else {
            entry.task.cancel()
            return nil
        }
        Self.log.debug("Reusing feed preview preparation \(selection.id, privacy: .public)")
        return entry.task
    }

    func stop() {
        for entry in entries.values { entry.task.cancel() }
        entries.removeAll()
    }
}
