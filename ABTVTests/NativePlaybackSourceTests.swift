import AVFoundation
import SwiftUI
import UIKit
import XCTest
@testable import ABTV

@MainActor
final class NativePlaybackSourceTests: XCTestCase {
    func testVideoSwitchRecognizersAcceptOnlyDirectionButtonsAndDetachWithTheirView() {
        let window = UIWindow()
        let anchor = PlaybackDirectionButtons.Anchor()
        window.addSubview(anchor)
        let recognizers = window.gestureRecognizers?.compactMap { $0 as? UITapGestureRecognizer } ?? []
        let pressTypes = recognizers.map { $0.allowedPressTypes.map(\.intValue) }
        XCTAssertEqual(Set(pressTypes), [[UIPress.PressType.upArrow.rawValue], [UIPress.PressType.downArrow.rawValue]])
        XCTAssertTrue(recognizers.allSatisfy { $0.allowedTouchTypes.isEmpty })
        anchor.removeFromSuperview()
        XCTAssertTrue(recognizers.allSatisfy { $0.view == nil })
    }

    func testFragmentIndexMatchesBothMediaFragmentsAndRejectsInvalidBoundaries() throws {
        let file = try Data(contentsOf: asset("dash-picture", "mp4").url)
        let range: ClosedRange<Int64> = 778...841
        let bytes = file.subdata(in: 778..<842)
        func index(_ data: Data, total: Int64) -> DASHFragmentIndex? {
            DASHFragmentIndex(sidx: data, range: range, initialization: 0...777, total: total)
        }
        let parsed = try XCTUnwrap(index(bytes, total: Int64(file.count)))
        XCTAssertEqual(parsed.fragments.map(\.bytes), [842...5649, 5650...10062])
        XCTAssertTrue(parsed.fragments.allSatisfy { $0.seconds > 0 })
        XCTAssertTrue(parsed.playlist.contains("#EXT-X-MAP:URI=\"init.mp4\""))
        XCTAssertTrue(parsed.playlist.hasSuffix("1.m4s\n#EXT-X-ENDLIST\n"))
        XCTAssertNil(index(bytes, total: 10062))
        XCTAssertNil(index(Data(bytes.dropLast()), total: Int64(file.count)))
        var nested = bytes
        nested[40] |= 0x80
        XCTAssertNil(index(nested, total: Int64(file.count)))
        XCTAssertNil(DASHFragmentIndex.byteRange("10-9"))
        XCTAssertNil(DASHFragmentIndex.byteRange("-1-9"))
    }

    func testFragmentRangesSupportOpenAndSuffixReadsWithinEachSegment() {
        XCTAssertEqual(IndexedPlaybackSource.requestedRange("bytes=12-", length: 20), 12...19)
        XCTAssertEqual(IndexedPlaybackSource.requestedRange("bytes=-4", length: 20), 16...19)
        XCTAssertEqual(IndexedPlaybackSource.requestedRange("bytes=2-45", length: 20), 2...19)
        XCTAssertNil(IndexedPlaybackSource.requestedRange("bytes=20-", length: 20))
        XCTAssertNil(IndexedPlaybackSource.requestedRange("bytes=2-3,7-8", length: 20))
    }

    func testVideoShotTimestampsSelectRowsAndSheetsAtTheirStartTime() throws {
        let emptyTVPayload = #"{"img_x_len":0,"img_y_len":0,"img_x_size":0,"img_y_size":0,"pvdata":"","image":null}"#
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let empty = try decoder.decode(VideoShotIndex.self, from: Data(emptyTVPayload.utf8))
        XCTAssertNil(empty.tile(at: 0))
        let times = VideoShotIndex.timestamps(in: Data([0,0, 0,0, 0,6, 0,12, 0,18, 1,0]))
        XCTAssertEqual(times, [0,6,12,18,256])
        XCTAssertEqual(VideoShotIndex.timestamps(in: Data([0,7, 0,4, 0,30])), [4,30])
        XCTAssertTrue(VideoShotIndex.timestamps(in: Data([1])).isEmpty)
        let shots = VideoShotIndex(imgXLen: 2, imgYLen: 2, imgXSize: 480, imgYSize: 270,
                                   image: ["//example.com/one", "//example.com/two"], index: times, pvdata: nil)
        XCTAssertEqual(shots.tile(at: 0)?.rect.origin, .zero)
        XCTAssertEqual(shots.tile(at: 11)?.rect.origin, CGPoint(x: 480, y: 0))
        XCTAssertEqual(shots.tile(at: 12)?.rect.origin, CGPoint(x: 0, y: 270))
        XCTAssertEqual(shots.tile(at: 255)?.rect.origin, CGPoint(x: 480, y: 270))
        XCTAssertEqual(shots.tile(at: 256)?.url.lastPathComponent, "two")
        XCTAssertEqual(shots.tile(at: 500)?.rect.origin, .zero)
    }

    func testSeekArtworkIgnoresStalePartAndSheetResponses() async throws {
        let old = PlayerSeekArtwork.Part(aid: 1, cid: 10)
        let next = PlayerSeekArtwork.Part(aid: 2, cid: 10)
        let starts = AsyncStream<Int>.makeStream()
        var started = starts.stream.makeAsyncIterator()
        let oldIndex = AsyncStream<Void>.makeStream()
        let oldSheet = AsyncStream<Void>.makeStream()
        let png = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 1)).pngData { _ in }
        var requests = 0
        let artwork = PlayerSeekArtwork(fetchIndex: { aid, _ in
            requests += 1
            if aid == old.aid {
                starts.continuation.yield(1)
                for await _ in oldIndex.stream { break }
            }
            return VideoShotIndex(imgXLen: 1, imgYLen: 1, imgXSize: 2, imgYSize: 1,
                                  image: ["https://example.com/\(aid)-first", "https://example.com/\(aid)-last"],
                                  index: [0, 10], pvdata: nil)
        }, fetchData: { url in
            if url.lastPathComponent.hasSuffix("first") {
                starts.continuation.yield(2)
                for await _ in oldSheet.stream { break }
            }
            return png
        })
        let pending = Task { await artwork.prepare(aid: old.aid, cid: old.cid) }
        _ = await started.next()
        await artwork.prepare(aid: next.aid, cid: next.cid)
        XCTAssertNil(artwork.tile(at: 0, for: old))
        oldIndex.continuation.yield(())
        await pending.value

        let first = try XCTUnwrap(artwork.tile(at: 0, for: next)?.url)
        let last = try XCTUnwrap(artwork.tile(at: 10, for: next)?.url)
        XCTAssertEqual(first.lastPathComponent, "2-first")
        let previousSheet = Task { await artwork.loadSheet(first, for: next) }
        _ = await started.next()
        await artwork.loadSheet(last, for: next)
        oldSheet.continuation.yield(())
        await previousSheet.value
        XCTAssertEqual(artwork.sheet?.url, last)
        await artwork.prepare(aid: next.aid, cid: next.cid)
        XCTAssertEqual(requests, 2)
        await artwork.prepare(aid: 0, cid: 0)
        XCTAssertNil(artwork.sheet)
        XCTAssertNil(artwork.tile(at: 10, for: next))
    }

    func testSeekArtworkFetchesBinaryTimesOnlyWhenTheInlineIndexIsMissing() async throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let inline = """
        {"img_x_len":2,"img_y_len":1,"img_x_size":10,"img_y_size":10,
         "image":["https://example.com/sheet"],"index":[9,0,12],"pvdata":"https://example.com/times"}
        """
        let info = try decoder.decode(VideoShotIndex.self, from: Data(inline.utf8))
        var fetches = 0
        let artwork = PlayerSeekArtwork(fetchIndex: { _, cid in
            var result = info
            if cid == 2 { result.index = nil }
            return result
        }, fetchData: { _ in
            fetches += 1
            return Data([0, 7, 0, 4, 0, 12])
        })
        for cid: Int64 in [1, 2] {
            let part = PlayerSeekArtwork.Part(aid: 1, cid: cid)
            await artwork.prepare(aid: part.aid, cid: part.cid)
            XCTAssertEqual(artwork.tile(at: 0, for: part)?.rect.minX, 0)
            XCTAssertEqual(artwork.tile(at: 11, for: part)?.rect.minX, 0)
            XCTAssertEqual(artwork.tile(at: 12, for: part)?.rect.minX, 10)
            XCTAssertEqual(fetches, Int(cid - 1))
        }
    }

    func testSeekArtworkReusesSheetWhenMovingBackAcrossItsBoundary() async throws {
        let shots = VideoShotIndex(imgXLen: 1, imgYLen: 1, imgXSize: 2, imgYSize: 1,
                                   image: ["https://example.com/first", "https://example.com/second"],
                                   index: [0, 10], pvdata: nil)
        let png = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 1)).pngData { _ in }
        var fetched: [URL] = []
        let artwork = PlayerSeekArtwork(fetchIndex: { _, _ in shots }, fetchData: { url in
            fetched.append(url)
            return png
        })
        let part = PlayerSeekArtwork.Part(aid: 1, cid: 10)
        await artwork.prepare(aid: part.aid, cid: part.cid)
        for time in [0, 10, 0] {
            let url = try XCTUnwrap(artwork.tile(at: time, for: part)?.url)
            await artwork.loadSheet(url, for: part)
            XCTAssertEqual(artwork.sheet?.url, url)
        }
        XCTAssertEqual(fetched.map(\.lastPathComponent), ["first", "second"])
    }

    func testRapidSeekAndHeldSeekUseSelectedPositionAndPreservePause() async throws {
        let clip = try asset("muxed-part", "mp4")
        let duration = try await clip.load(.duration)
        let composition = AVMutableComposition()
        for _ in 0..<60 {
            try await composition.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: clip, at: composition.duration)
        }
        let player = AVPlayer(playerItem: AVPlayerItem(asset: composition))
        let session = PlayerSeekSession()
        defer { session.reset() }
        try await wait { player.currentItem?.status == .readyToPlay }
        for _ in 0..<3 { session.step(1, player: player) }
        session.step(-1, player: player)
        XCTAssertEqual(session.target, 20)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(player.currentTime().seconds, 0, accuracy: 0.05)
        try await wait { session.pendingTarget == nil && abs(player.currentTime().seconds - 20) < 0.1 }
        XCTAssertEqual(player.currentTime().seconds, 20, accuracy: 0.1)
        session.hold(1, player: player)
        try await Task.sleep(for: .milliseconds(800))
        let target = try XCTUnwrap(session.target)
        XCTAssertGreaterThan(target, 31)
        XCTAssertEqual(player.currentTime().seconds, 20, accuracy: 0.1)
        session.finishHold(-1, player: player)
        session.cancelHold(-1)
        XCTAssertTrue(session.holding)
        XCTAssertEqual(player.currentTime().seconds, 20, accuracy: 0.1)
        session.finishHold(1, player: player)
        XCTAssertNil(session.pendingTarget)
        XCTAssertEqual(player.currentTime().seconds, 20, accuracy: 0.1)
        try await wait { session.pendingTarget == nil && abs(player.currentTime().seconds - Double(target)) < 0.1 }
        XCTAssertEqual(player.currentTime().seconds, Double(target), accuracy: 0.1)
        XCTAssertEqual(player.rate, 0)
        session.hold(-1, player: player)
        session.reset()
        session.finishHold(-1, player: player)
        XCTAssertNil(session.target)
        XCTAssertEqual(player.currentTime().seconds, Double(target), accuracy: 0.1)
    }

    func testCloudSeekConfigurationControlsStepAndCommitDelay() async throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let data = Data(#"{"delay_ms":500,"options":[{"duration_from":0,"duration_to":60,"interval":3},{"duration_from":60,"duration_to":-1,"interval":5}]}"#.utf8)
        let configuration = try decoder.decode(TVSeekConfiguration.self, from: data)
        XCTAssertEqual(configuration.step(for: 59), 3)
        XCTAssertEqual(configuration.step(for: 60), 5)
        XCTAssertEqual(configuration.commitDelay, .milliseconds(500))

        let clip = try asset("muxed-part", "mp4")
        let duration = try await clip.load(.duration)
        let composition = AVMutableComposition()
        while composition.duration.seconds < 12 {
            try await composition.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: clip, at: composition.duration)
        }
        let player = AVPlayer(playerItem: AVPlayerItem(asset: composition))
        let session = PlayerSeekSession()
        defer { session.reset() }
        session.configuration = configuration
        try await wait { player.currentItem?.status == .readyToPlay }
        session.step(1, player: player)
        XCTAssertEqual(session.target, 3)
        XCTAssertEqual(player.currentTime().seconds, 0, accuracy: 0.05)
        try await Task.sleep(for: .milliseconds(1500))
        XCTAssertEqual(player.currentTime().seconds, 3, accuracy: 0.1)
        XCTAssertNil(session.target)
    }

    func testSeekCancellationPreservesCommittedPositionAndClampsAtFractionalEnd() async throws {
        let clip = try asset("muxed-part", "mp4")
        let composition = AVMutableComposition()
        let duration = CMTime(seconds: 25.5, preferredTimescale: 600)
        let clipDuration = try await clip.load(.duration)
        while composition.duration < duration {
            let length = min(clipDuration, duration - composition.duration)
            try await composition.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: clip, at: composition.duration)
        }
        let item = AVPlayerItem(asset: composition)
        let player = AVPlayer(playerItem: item)
        let session = PlayerSeekSession()
        defer { session.reset() }
        try await wait { item.status == .readyToPlay }

        session.step(1, player: player)
        session.hold(-1, player: player)
        XCTAssertNil(session.pendingTarget)
        XCTAssertEqual(session.target, 0)
        session.cancelHold(-1)
        XCTAssertNil(session.target)
        XCTAssertEqual(session.pendingTarget, 10)
        try await wait { session.pendingTarget == nil && abs(player.currentTime().seconds - 10) < 0.05 }

        session.step(1, player: player)
        XCTAssertTrue(session.closePreview())
        XCTAssertNil(session.target)
        try await wait { session.pendingTarget == nil && abs(player.currentTime().seconds - 20) < 0.05 }
        XCTAssertNil(session.target)

        session.hold(1, player: player)
        XCTAssertEqual(session.target, 25)
        XCTAssertEqual(player.currentTime().seconds, 20, accuracy: 0.05)
        session.finishHold(1, player: player)
        try await wait { session.pendingTarget == nil && abs(player.currentTime().seconds - 25.5) < 0.05 }
        session.step(1, player: player)
        XCTAssertNil(session.pendingTarget)
        XCTAssertEqual(player.currentTime().seconds, 25.5, accuracy: 0.05)
        XCTAssertEqual(player.rate, 0)
    }

    func testQualityMenuUsesActualTrackAndServerTitles() throws {
        let payload = """
        {"acceptQuality":[80,64,32,64,16],"acceptDescription":["旧名称","720P","480P"],
         "supportFormats":[{"quality":32,"displayDesc":"清晰 480P"},{"quality":80,"newDescription":"高清 1080P"}]}
        """
        let response = try JSONDecoder().decode(TVPlayURLResponse.self, from: Data(payload.utf8))
        let menu = PlaybackQualityMenu(response: response, current: 32)
        XCTAssertEqual(menu.current, 32)
        XCTAssertEqual(menu.choices.map(\.id), [80, 64, 32])
        XCTAssertEqual(menu.choices.map(\.title), ["高清 1080P", "720P", "清晰 480P"])
    }

    func testQualityReplacementKeepsPositionPauseAndPreferredSpeed() async throws {
        let model = VideoPlaybackModel()
        defer { model.stop() }
        let item = AVPlayerItem(asset: try asset("muxed-part", "mp4"))
        model.replaceItem(item, title: "视频", at: CMTime(seconds: 0.5, preferredTimescale: 600), play: false) {}
        let player = try XCTUnwrap(model.player)
        try await wait { item.status == .readyToPlay && abs(player.currentTime().seconds - 0.5) < 0.05 }
        TVPlaybackSpeed.apply(1.25, to: player)
        XCTAssertEqual(player.timeControlStatus, .paused)
        XCTAssertEqual(player.defaultRate, 1.25)
        player.play()
        try await wait { player.rate == 1.25 }
        TVPlaybackSpeed.apply(1.5, to: player)
        TVPlaybackSpeed.apply(10, to: player)
        XCTAssertEqual(player.rate, 1.5)
        XCTAssertEqual(TVPlaybackSpeed.values.map(TVPlaybackSpeed.title), ["0.5x", "0.75x", "1.0x", "1.25x", "1.5x", "2.0x"])
    }

    func testStartingAFeedPreviewConsumesThePreparedPlayerItem() async throws {
        let card = VideoCardItem(id: "prepared-feed", aid: 1, bvid: "", cid: 10, title: "推荐",
                                 coverURL: "", authorName: "", authorFace: "", durationText: "",
                                 durationSeconds: 2, viewCountText: "", danmakuCountText: "",
                                 badgeText: nil, seasonId: nil, epId: nil, idx: nil)
        let selection = try XCTUnwrap(VideoPlaybackSelection.fromCard(card))
        let item = AVPlayerItem(asset: try asset("muxed-part", "mp4"))
        let task = Task<VideoPlaybackModel.Prepared, Error> {
            VideoPlaybackModel.Prepared(loudnessMix: nil, volumeGain: nil, item: item,
                                        preview: false, quality: PlaybackQualityMenu())
        }
        let model = VideoPlaybackModel()
        defer { model.stop() }
        await model.start(selection: selection, preloaded: task)
        let player = try XCTUnwrap(model.player)
        XCTAssertTrue(player.currentItem === item)
        XCTAssertEqual(model.currentSelection?.id, selection.id)
        try await wait { player.currentTime().seconds > 0.1 }
    }

    func testRecommendationPreloadRequiresTwoContiguousSecondsAhead() {
        func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 1_000) }
        func range(_ start: Double, _ end: Double) -> CMTimeRange {
            CMTimeRange(start: seconds(start), end: seconds(end))
        }
        let playhead = seconds(10)
        XCTAssertFalse(FeedPreviewPreloader.hasPlayableBuffer([], at: playhead))
        XCTAssertFalse(FeedPreviewPreloader.hasPlayableBuffer([range(0, 11.999)], at: playhead))
        XCTAssertFalse(FeedPreviewPreloader.hasPlayableBuffer([range(9, 11), range(11.1, 20)], at: playhead))
        XCTAssertTrue(FeedPreviewPreloader.hasPlayableBuffer([range(11, 12), range(9, 11)], at: playhead))
    }

    func testLoopReplaysSameItemAndCanReturnToAutoAdvance() async throws {
        let model = VideoPlaybackModel()
        defer { model.stop() }
        let item = AVPlayerItem(asset: try asset("muxed-part", "mp4"))
        model.loopsCurrentItem = true
        var advances = 0
        model.replaceItem(item, title: "循环") { advances += 1 }
        let player = try XCTUnwrap(model.player)
        try await wait { player.currentTime().seconds > 0.3 }
        NotificationCenter.default.post(name: AVPlayerItem.didPlayToEndTimeNotification, object: item)
        try await wait { player.currentTime().seconds < 0.25 && player.rate > 0 }
        XCTAssertEqual(advances, 0)
        model.loopsCurrentItem = false
        try await wait { advances == 1 }
    }

    func testEndOfAdoptedFeedVideoAdvancesFeedDespiteAdditionalDetailPages() async throws {
        try await verifyFeedHandoff(muted: false)
    }

    func testIdleFeedHandoffKeepsTheCurrentPlayerItemTimeAndMute() async throws {
        try await verifyFeedHandoff(muted: true)
    }

    private func verifyFeedHandoff(muted: Bool) async throws {
        let first = UGCVideoDetail.VideoPage(cid: 10, page: 1, part: "第一分P", duration: 2)
        let other = UGCVideoDetail.VideoPage(cid: 20, page: 2, part: "第二分P", duration: 2)
        let card = VideoCardItem(id: "feed", aid: 1, bvid: "", cid: first.cid, title: "推荐",
                                 coverURL: "", authorName: "", authorFace: "", durationText: "",
                                 durationSeconds: 2, viewCountText: "", danmakuCountText: "",
                                 badgeText: nil, seasonId: nil, epId: nil, idx: nil)
        let selection = VideoPlaybackSelection.forPage(first, item: card, title: first.part)
        let model = VideoPlaybackModel()
        model.isMuted = true
        defer { model.stop() }
        model.replaceItem(AVPlayerItem(asset: try asset("muxed-part", "mp4")), title: card.title, play: false) {
            XCTFail("全屏接管后不应继续使用预览回调")
        }
        let player = try XCTUnwrap(model.player)
        let originalItem = try XCTUnwrap(player.currentItem)
        try await wait { originalItem.status == .readyToPlay }
        let target = CMTime(seconds: 0.75, preferredTimescale: 600)
        let sought = await player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        XCTAssertTrue(sought)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let original = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true; original?.makeKeyAndVisible() }
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: "danmaku_switch")
        var steps: [Int] = []
        let view = VideoPlaybackView(selection: selection, pages: .constant([first, other]), transferred: model,
                                     advance: { steps.append($0) }, muted: muted, onPageChanged: { _ in XCTFail("推荐模式不应切换分P") })
        window.rootViewController = UIHostingController(rootView: view.defaultAppStorage(defaults).environment(\.scenePhase, .active))
        window.makeKeyAndVisible()
        try await wait { window.rootViewController?.viewIfLoaded?.window === window && model.isMuted == muted }
        XCTAssertTrue(model.player === player)
        XCTAssertTrue(player.currentItem === originalItem)
        XCTAssertEqual(player.currentTime().seconds, target.seconds, accuracy: 0.1)
        XCTAssertEqual(player.isMuted, muted)
        model.player?.play()
        try await wait { !steps.isEmpty }
        XCTAssertEqual(steps, [1])
    }

    func testSeekingBackFromTheEndRearmsAutomaticAdvance() async throws {
        let model = VideoPlaybackModel()
        defer { model.stop() }
        var ends = 0
        let item = AVPlayerItem(asset: try asset("muxed-part", "mp4"))
        model.replaceItem(item, title: "片尾") { ends += 1 }
        let player = try XCTUnwrap(model.player)
        try await wait { ends == 1 }
        XCTAssertEqual(ends, 1)
        let rewound = await player.seek(to: CMTime(seconds: 0.8, preferredTimescale: 600),
                                        toleranceBefore: .zero, toleranceAfter: .zero)
        XCTAssertTrue(rewound)
        player.play()
        try await wait { ends == 2 }
        XCTAssertEqual(ends, 2)
        model.togglePlayback()
        try await wait { player.rate > 0 && player.currentTime().seconds < 1 }
        XCTAssertGreaterThan(player.rate, 0)
        try await wait { ends == 3 }
        XCTAssertEqual(ends, 3)
    }

    func testResumingAtTheEndRestartsEvenBeforeTheEndEvent() async throws {
        let model = VideoPlaybackModel()
        defer { model.stop() }
        let part = try asset("muxed-part", "mp4")
        let item = AVPlayerItem(asset: part)
        model.replaceItem(item, title: "片尾", play: false) {}
        let player = try XCTUnwrap(model.player)
        try await wait { item.status == .readyToPlay }
        let reachedEnd = await player.seek(to: item.duration, toleranceBefore: .zero, toleranceAfter: .zero)
        XCTAssertTrue(reachedEnd)
        XCTAssertEqual(player.currentTime().seconds, item.duration.seconds, accuracy: 0.02)
        XCTAssertEqual(player.timeControlStatus, .paused)
        model.togglePlayback()
        try await wait { player.rate > 0 && player.currentTime().seconds < 0.5 }
        XCTAssertLessThan(player.currentTime().seconds, 0.5)
    }

    func testFeedReplaysAfterCompletionAndCanAdvanceOnTheFollowingEnd() async throws {
        let model = VideoPlaybackModel()
        defer { model.stop() }
        let clip = AVPlayerItem(asset: try asset("muxed-part", "mp4"))
        var ends = 0
        model.replaceItem(clip, title: "片尾") {
            ends += 1
            if ends == 1 { model.replay() }
        }
        try await wait { ends == 2 }
        XCTAssertTrue(model.player?.currentItem === clip)
    }

    func testAudioMixScalesDecodedSamplesInBothDirections() async throws {
        let asset = try asset("muxed-part", "mp4")
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let track = try XCTUnwrap(tracks.first)
        func peak(_ gain: Float?) throws -> Float {
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsNonInterleaved: false
            ])
            if let gain { output.audioMix = try XCTUnwrap(PlaybackLoudness.mix(gain: gain, track: track)) }
            reader.add(output)
            XCTAssertTrue(reader.startReading())
            var maximum: Float = 0
            while let sample = output.copyNextSampleBuffer() {
                let block = try XCTUnwrap(CMSampleBufferGetDataBuffer(sample))
                let length = CMBlockBufferGetDataLength(block)
                var values = [Float](repeating: 0, count: length / MemoryLayout<Float>.stride)
                let status = values.withUnsafeMutableBytes { bytes in
                    CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes.count, destination: bytes.baseAddress!)
                }
                XCTAssertEqual(status, noErr)
                maximum = max(maximum, values.map(abs).max() ?? 0)
            }
            XCTAssertEqual(reader.status, .completed)
            return maximum
        }
        let original = try peak(nil)
        XCTAssertGreaterThan(original, 0.001)
        XCTAssertEqual(try peak(0.5), original * 0.5, accuracy: 0.001)
        XCTAssertEqual(try peak(1.5), min(1, original * 1.5), accuracy: 0.001)
    }

    func testSeparateFragmentedMP4TracksDecodeTogetherAndSeek() async throws {
        let picture = try asset("dash-picture", "mp4")
        let sound = try asset("dash-sound", "m4a")
        let item = try await NativePlaybackSource.paired(video: picture, audio: sound)
        let video = try await item.asset.loadTracks(withMediaType: .video)
        let audio = try await item.asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(video.count, 1)
        XCTAssertEqual(audio.count, 1)
        try await Self.checkDecodedSamples(in: item.asset, video: XCTUnwrap(video.first), audio: XCTUnwrap(audio.first))

        let player = AVPlayer(playerItem: item)
        defer { player.pause() }
        player.play()
        try await wait { item.status == .failed || player.currentTime().seconds > 0.15 }
        XCTAssertEqual(item.status, .readyToPlay)
        XCTAssertGreaterThan(player.currentTime().seconds, 0.15)
        player.pause()
        let sought = await player.seek(to: CMTime(seconds: 1, preferredTimescale: 600),
                                       toleranceBefore: .zero, toleranceAfter: .zero)
        XCTAssertTrue(sought)
        XCTAssertEqual(player.currentTime().seconds, 1, accuracy: 0.1)
    }

    func testPortraitPreviewKeepsEntirePictureAndResetsOnLandscape() async throws {
        let clip = try asset("muxed-part", "mp4")
        let tracks = try await clip.loadTracks(withMediaType: .video)
        let source = try XCTUnwrap(tracks.first)
        let rotated = AVMutableComposition()
        let track = try XCTUnwrap(rotated.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
        try track.insertTimeRange(try await source.load(.timeRange), of: source, at: .zero)
        let size = try await source.load(.naturalSize)
        track.preferredTransform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: size.height, ty: 0)
        let view = VideoPictureView(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        let portrait = AVPlayer(playerItem: AVPlayerItem(asset: rotated))
        let landscape = AVPlayer(playerItem: AVPlayerItem(asset: clip))
        defer { view.detachPicture(); portrait.pause(); landscape.pause() }
        let url = try XCTUnwrap(URL(string: "https://portrait.invalid/\(UUID().uuidString).png"))
        var request = URLRequest(url: url)
        request.httpShouldHandleCookies = false
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                                     headerFields: ["Cache-Control": "public, max-age=3600", "Content-Type": "image/png"]))
        let artwork = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).pngData { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
        URLCache.shared.storeCachedResponse(CachedURLResponse(response: response, data: artwork), for: request)
        defer { URLCache.shared.removeCachedResponse(for: request) }
        let backdrop = try XCTUnwrap(view.subviews.compactMap { $0 as? UIImageView }.first)
        view.attachPicture(portrait, backdropURL: url, landscapeGravity: .resizeAspectFill)
        portrait.play()
        try await wait { portrait.currentItem?.presentationSize.height == size.width }
        view.layoutIfNeeded()
        try await wait { backdrop.image != nil }
        XCTAssertNotNil(backdrop.image)
        XCTAssertEqual(backdrop.frame, view.bounds)
        XCTAssertEqual(view.video.videoGravity, .resizeAspect)
        XCTAssertEqual(view.video.bounds.width, 1080 * size.height / size.width, accuracy: 0.1)
        XCTAssertEqual(view.video.bounds.height, 1080, accuracy: 0.1)
        XCTAssertEqual(view.video.position.x, view.bounds.midX)
        view.attachPicture(landscape, backdropURL: nil, landscapeGravity: .resizeAspectFill)
        landscape.play()
        try await wait { landscape.currentItem?.presentationSize.width == size.width }
        view.layoutIfNeeded()
        XCTAssertNil(backdrop.image)
        XCTAssertEqual(view.video.videoGravity, .resizeAspectFill)
        XCTAssertEqual(view.video.frame, view.bounds)
    }

    func testDASHRejectsVideoOnlyAndAudioOnlyPairs() async throws {
        let video = try asset("dash-picture", "mp4")
        let audio = try asset("dash-sound", "m4a")
        for wrongPair in [(video, video), (audio, audio)] {
            do {
                _ = try await NativePlaybackSource.paired(video: wrongPair.0, audio: wrongPair.1)
                XCTFail("缺少音轨或画面时不应创建播放器")
            } catch NativePlaybackSource.SourceError.missingTracks {
                continue
            }
        }
    }

    func testProgressiveSegmentsShareOneContinuousTimeline() async throws {
        let part = try asset("muxed-part", "mp4")
        let duration = try await part.load(.duration)
        let item = try await NativePlaybackSource.progressive([part, part])
        let combined = try await item.asset.load(.duration)
        XCTAssertEqual(combined.seconds, duration.seconds * 2, accuracy: 0.02)
        for type: AVMediaType in [.video, .audio] {
            let sources = try await item.asset.loadTracks(withMediaType: type)
            let track = try XCTUnwrap(sources.first)
            let segments = try await track.load(.segments).filter { !$0.isEmpty }
            XCTAssertEqual(segments.count, 2)
            XCTAssertEqual(segments.last?.timeMapping.target.start.seconds ?? 0, duration.seconds, accuracy: 0.05)
        }
        let player = AVPlayer(playerItem: item)
        defer { player.pause() }
        let target = CMTime(seconds: duration.seconds - 0.2, preferredTimescale: 600)
        let sought = await player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        XCTAssertTrue(sought)
        player.play()
        try await wait { item.status == .failed || player.currentTime().seconds > duration.seconds + 0.1 }
        XCTAssertEqual(item.status, .readyToPlay)
        XCTAssertGreaterThan(player.currentTime().seconds, duration.seconds + 0.1)
    }

    func testEndOnlyAppliesToTheCurrentItemAndRespectsManualPause() async throws {
        let model = VideoPlaybackModel()
        defer { model.stop() }
        let part = try asset("muxed-part", "mp4")
        var ended = 0
        let previous = AVPlayerItem(asset: part)
        model.replaceItem(previous, title: "一") { ended += 100 }
        let current = AVPlayerItem(asset: part)
        model.isMuted = true
        model.replaceItem(current, title: "二", at: CMTime(seconds: 0.6, preferredTimescale: 600)) { ended += 1 }
        NotificationCenter.default.post(name: AVPlayerItem.didPlayToEndTimeNotification, object: previous)
        let player = try XCTUnwrap(model.player)
        try await wait { current.status == .readyToPlay && player.currentTime().seconds >= 0.6 }
        XCTAssertEqual(ended, 0)
        XCTAssertTrue(player.isMuted)
        model.isMuted = false
        XCTAssertFalse(player.isMuted)
        model.setActive(false)
        XCTAssertEqual(player.rate, 0)
        model.setActive(true)
        try await wait { player.rate > 0 }
        XCTAssertGreaterThan(player.rate, 0)
        player.pause()
        model.setActive(false)
        model.setActive(true)
        XCTAssertEqual(player.rate, 0)
        player.play()
        try await wait { ended == 1 }
        XCTAssertEqual(ended, 1)
        NotificationCenter.default.post(name: AVPlayerItem.didPlayToEndTimeNotification, object: current)
        await Task.yield()
        XCTAssertEqual(ended, 1)
    }

    func testHistorySeeksWhenReadyWhileInactiveAndIgnoresPositionsBeyondTheAvailableClip() async throws {
        let model = VideoPlaybackModel()
        defer { model.stop() }
        model.setActive(false)
        let part = try asset("muxed-part", "mp4")
        let item = AVPlayerItem(asset: part)
        model.replaceItem(item, title: "续播", at: CMTime(value: 1, timescale: 1)) {}
        let player = try XCTUnwrap(model.player)
        try await wait { item.status == .readyToPlay && abs(player.currentTime().seconds - 1) < 0.05 }
        XCTAssertEqual(player.currentTime().seconds, 1, accuracy: 0.05)
        XCTAssertEqual(player.rate, 0)
        model.replay()
        try await wait { abs(player.currentTime().seconds) < 0.05 }
        XCTAssertEqual(player.currentTime().seconds, 0, accuracy: 0.05)
        model.setActive(true)
        try await wait { player.currentTime().seconds > 0.05 }
        XCTAssertGreaterThan(player.currentTime().seconds, 0.05)

        model.setActive(false)
        let shorter = AVPlayerItem(asset: part)
        model.replaceItem(shorter, title: "试看", at: CMTime(value: 300, timescale: 1)) {}
        let shorterPlayer = try XCTUnwrap(model.player)
        try await wait { shorter.status == .readyToPlay }
        XCTAssertEqual(shorter.status, .readyToPlay)
        XCTAssertEqual(shorterPlayer.currentTime().seconds, 0, accuracy: 0.05)
        model.setActive(true)
        try await wait { shorterPlayer.currentTime().seconds > 0.05 }
        XCTAssertGreaterThan(shorterPlayer.currentTime().seconds, 0.05)
    }

    func testPauseDuringPositionRestorationSurvivesMediaReadyAndActivation() async throws {
        let model = VideoPlaybackModel()
        defer { model.stop() }
        let item = AVPlayerItem(asset: try asset("muxed-part", "mp4"))
        let position = CMTime(seconds: 0.6, preferredTimescale: 600)
        model.replaceItem(item, title: "续播", at: position) {}
        let player = try XCTUnwrap(model.player)
        TVPlaybackSpeed.apply(1.25, to: player)
        XCTAssertEqual(model.restorationPosition, position)
        XCTAssertEqual(model.restorationShouldPlay, true)
        model.togglePlayback()
        XCTAssertEqual(model.restorationShouldPlay, false)
        model.setActive(false)
        try await wait { model.restorationPosition == nil && abs(player.currentTime().seconds - position.seconds) < 0.05 }
        XCTAssertNil(model.restorationShouldPlay)
        model.setActive(true)
        XCTAssertEqual(player.rate, 0)
        XCTAssertEqual(player.currentTime().seconds, position.seconds, accuracy: 0.05)
        model.togglePlayback()
        try await wait { player.rate == 1.25 && player.currentTime().seconds > position.seconds }
        XCTAssertEqual(player.rate, 1.25)
    }

    private func asset(_ name: String, _ ext: String) throws -> AVURLAsset {
        let bundle = Bundle(for: Self.self)
        return AVURLAsset(url: try XCTUnwrap(bundle.url(forResource: name, withExtension: ext)))
    }

    private nonisolated static func checkDecodedSamples(in asset: AVAsset, video: AVAssetTrack,
                                                       audio: AVAssetTrack) async throws {
        let reader = try AVAssetReader(asset: asset)
        let frames = AVAssetReaderTrackOutput(track: video, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        let samples = AVAssetReaderTrackOutput(track: audio, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
        reader.add(frames)
        reader.add(samples)
        XCTAssertTrue(reader.startReading())
        defer { reader.cancelReading() }
        let frame = try XCTUnwrap(frames.copyNextSampleBuffer())
        XCTAssertNotNil(CMSampleBufferGetImageBuffer(frame))
        let pcm = try XCTUnwrap(samples.copyNextSampleBuffer())
        XCTAssertGreaterThan(CMSampleBufferGetNumSamples(pcm), 1)
    }

    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(8)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
    }
}
