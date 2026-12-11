import AVFoundation
import CoreImage
import SwiftUI
import UIKit
import XCTest
@testable import ABTV

final class LivePlaybackTests: XCTestCase {
    @MainActor func testEmptyUploaderCollectionKeepsRemoteFocusInTheSidebar() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ABTV_LIVE_PLAYBACK"] == "1")
        let mid: Int64 = 386869863, album: Int64 = 38765416
        let page = try await BiliWebCatalog.uploaderPage(mid: mid, number: 1, collection: album, pageSize: 12)
        try XCTSkipUnless(page.result?.isEmpty != false && page.collections.dropFirst().first?.id == album)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let original = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true; original?.makeKeyAndVisible() }
        let space = UploaderSpaceView(source: .uploader(.init(id: mid, text: "", iconURL: "")), initialCollection: album)
        window.rootViewController = UIHostingController(rootView: space.environment(\.scenePhase, .active))
        window.makeKeyAndVisible()
        let scale = min(window.bounds.width / 1920, window.bounds.height / 1080)
        let top = (window.bounds.height - 1080 * scale) / 2 + 230 * scale
        var focusedFrame = CGRect.null
        for _ in 0..<60 {
            if let item = UIFocusSystem(for: window)?.focusedItem {
                focusedFrame = item.parentFocusEnvironment?.focusItemContainer?.coordinateSpace.convert(item.frame, to: window) ?? item.frame
                if focusedFrame.midX < window.bounds.midX,
                   (top + 76 * scale..<top + 152 * scale).contains(focusedFrame.midY) {
                    return
                }
            }
            try await Task.sleep(for: .milliseconds(150))
        }
        XCTFail("进入空合集后应聚焦左侧第二项，实际焦点区域为 \(focusedFrame)")
    }

    @MainActor func testChangingQualityKeepsPausedPositionOnLiveVideo() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ABTV_LIVE_PLAYBACK"] == "1")
        let model = VideoPlaybackModel()
        defer { model.stop() }
        var checked = 0
        for page in 1...3 {
            for card in try await BiliWebCatalog.autoplayFeed(page: page).items where !card.isBangumi {
                guard let selection = VideoPlaybackSelection.fromCard(card) else { continue }
                checked += 1
                await model.start(selection: selection)
                if let original = model.quality.current,
                   let lower = model.quality.choices.first(where: { $0.id < original }) {
                    let position = CMTime(seconds: 2, preferredTimescale: 600)
                    await model.start(selection: selection, at: position, quality: lower.id, play: false)
                    let player = try XCTUnwrap(model.player, model.errorMessage ?? "播放器未就绪")
                    for _ in 0..<60 {
                        if abs(player.currentTime().seconds - 2) < 0.1 { break }
                        try await Task.sleep(for: .milliseconds(150))
                    }
                    XCTAssertEqual(model.quality.current, lower.id)
                    XCTAssertEqual(player.currentTime().seconds, 2, accuracy: 0.1)
                    XCTAssertEqual(player.timeControlStatus, .paused)
                    print("清晰度切换", original, lower.id, "实际", model.quality.current ?? 0, "进度", player.currentTime().seconds)
                    return
                }
                if checked >= 5 { throw XCTSkip("本轮推荐样本没有可降低的清晰度") }
            }
        }
        throw XCTSkip("本轮没有多清晰度投稿")
    }

    @MainActor func testRecommendationWithOnlyACoverOpensTheRealPlayer() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ABTV_LIVE_PLAYBACK"] == "1")
        let aid: Int64 = 117678882692916
        let detail = try await BiliWebCatalog.detail(aid: aid)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        XCTAssertEqual(scene.activationState, .foregroundActive)
        let originalWindow = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true; originalWindow?.makeKeyAndVisible() }
        var previewStarted = false
        var destination: VideoCardItem?
        for cover in [try XCTUnwrap(detail.pic), ""] {
            let data = try JSONSerialization.data(withJSONObject: [
                "card_type": 1, "card_id": aid, "title": detail.title, "horizontal_url": cover
            ])
            let card = try XCTUnwrap(decoder.decode(BiliWebCatalog.AutoplayEntry.self, from: data).card)
            destination = card
            window.rootViewController = UIHostingController(rootView: BrowsePreviewBackground(item: card, position: .constant(nil), repeatsAtEnd: false, onPlayer: {
                if $0 != nil { previewStarted = true }
            }).environment(\.scenePhase, .active))
            window.makeKeyAndVisible()
            let ctx = CIContext()
            var visible = false
            for _ in 0..<40 {
                try await Task.sleep(for: .milliseconds(200))
                let image = UIGraphicsImageRenderer(size: CGSize(width: 96, height: 54)).image { _ in
                    window.drawHierarchy(in: CGRect(x: 0, y: 0, width: 96, height: 54), afterScreenUpdates: true)
                }
                guard let rendered = CIImage(image: image) else { continue }
                let average = rendered.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: rendered.extent)])
                var pixel = [UInt8](repeating: 0, count: 4)
                ctx.render(average, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                           format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
                if pixel.prefix(3).max() ?? 0 > 16 { visible = true; break }
            }
            XCTAssertTrue(visible, cover.isEmpty ? "详情封面应补全推荐图" : "缺预览时应显示卡片封面")
            XCTAssertFalse(previewStarted)
        }
        let card = try XCTUnwrap(destination)
        window.rootViewController = UIHostingController(rootView: VideoPlayerEntry(item: card).environment(\.scenePhase, .active))
        func displayedLayer(_ layer: CALayer) -> AVPlayerLayer? {
            if let video = layer as? AVPlayerLayer, video.player?.currentTime().seconds ?? 0 > 0.1,
               video.displayedPixelBuffer() != nil { return video }
            return layer.sublayers?.lazy.compactMap { displayedLayer($0) }.first
        }
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(200))
            if displayedLayer(window.layer) != nil { return }
        }
        XCTFail("确认打开后未显示真实视频帧")
    }

    @MainActor func testPreviewAdvancesWithinOneCardAndFullscreenFinishesItsLastClip() async throws {
        try await verifyClipHandoff(returningFromFullscreen: false)
    }

    @MainActor func testReturnedPlayerFinishesTheRemainingClipsBeforeLeavingItsCard() async throws {
        try await verifyClipHandoff(returningFromFullscreen: true)
    }

    @MainActor private func verifyClipHandoff(returningFromFullscreen: Bool) async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ABTV_LIVE_PLAYBACK"] == "1")
        let aids: [Int64] = [976148468, 117678882692916]
        var clips = [[String: Any]]()
        for aid in aids {
            let detail = try await BiliWebCatalog.detail(aid: aid)
            let page = try XCTUnwrap(detail.pages?.first)
            clips.append(["title": detail.title, "duration": page.duration,
                          "playurl_args": ["playurl_type": 1, "object_id": aid, "cid": page.cid]])
        }
        let data = try JSONSerialization.data(withJSONObject: ["card_type": 1, "title": "精选", "auto_play": ["cid_list": clips]])
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let row = try XCTUnwrap(decoder.decode(BiliWebCatalog.AutoplayEntry.self, from: data).card)
        let first = try XCTUnwrap(VideoPlaybackSelection.fromCard(row))
        let second = try XCTUnwrap(first.adjacentFeedClip(1))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let original = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true; original?.makeKeyAndVisible() }
        var preview: VideoPlaybackModel?
        var previewEnds = 0
        var outerSteps = [Int]()
        var returnedPosition: FeedPlaybackPosition?
        let start = FeedPlaybackPosition(selection: first, time: CMTime(seconds: Double(first.page.duration - 1), preferredTimescale: 600))
        var adopted: VideoPlaybackModel?
        if returningFromFullscreen {
            let model = VideoPlaybackModel()
            await model.start(selection: first, at: start.time, play: false)
            XCTAssertNotNil(model.player, model.errorMessage ?? "")
            model.loopsCurrentItem = true
            model.transferredToFullscreen = true
            adopted = model
        }
        window.rootViewController = UIHostingController(rootView: BrowsePreviewBackground(
            item: row, position: .constant(start), repeatsAtEnd: false, adopted: adopted, onPlayer: { preview = $0 },
            onEnded: { _ in previewEnds += 1 }
        ).environment(\.scenePhase, .active))
        window.makeKeyAndVisible()
        for _ in 0..<120 {
            if let position = preview?.feedPosition, position.selection.page.cid == second.page.cid, position.time.seconds > 0.15 { break }
            try await Task.sleep(for: .milliseconds(150))
        }
        let model = try XCTUnwrap(preview)
        if let adopted { XCTAssertTrue(model === adopted) }
        let saved = try XCTUnwrap(model.feedPosition?.forItem(row), model.errorMessage ?? "")
        XCTAssertEqual(saved.selection.contentItem.aid, aids[1])
        XCTAssertEqual(saved.selection.page.cid, second.page.cid)
        XCTAssertEqual(previewEnds, 0)
        model.transferredToFullscreen = true
        window.rootViewController = UIHostingController(rootView: VideoPlayerEntry(
            item: row, transferred: model, advance: { outerSteps.append($0) }, resume: saved,
            savePosition: { returnedPosition = $0 }
        ).environment(\.scenePhase, .active))
        window.rootViewController?.view.layoutIfNeeded()
        let player = try XCTUnwrap(model.player)
        let duration = try XCTUnwrap(player.currentItem).duration.seconds
        XCTAssertTrue(duration.isFinite && duration > 2)
        await player.seek(to: CMTime(seconds: duration - 1, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        player.play()
        for _ in 0..<90 {
            if !outerSteps.isEmpty { break }
            try await Task.sleep(for: .milliseconds(150))
        }
        XCTAssertEqual(outerSteps, [1])
        XCTAssertEqual(previewEnds, 0)
        window.rootViewController = UIViewController()
        for _ in 0..<20 where returnedPosition == nil { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(returnedPosition?.forItem(row)?.selection.contentItem.aid, aids[1])
    }

    @MainActor func testPreviewResumesTheFullScreenPartAndTime() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ABTV_LIVE_PLAYBACK"] == "1")
        let aid: Int64 = 976148468
        let detail = try await BiliWebCatalog.detail(aid: aid)
        let pages = try XCTUnwrap(detail.pages)
        let first = try XCTUnwrap(pages.first)
        let second = try XCTUnwrap(pages.dropFirst().first)
        let card = VideoCardItem(id: "av\(aid)", aid: aid, bvid: "", cid: first.cid, title: detail.title,
                                 coverURL: detail.pic ?? "", authorName: "", authorFace: "", durationText: "",
                                 durationSeconds: first.duration, viewCountText: "", danmakuCountText: "",
                                 badgeText: nil, seasonId: nil, epId: nil, idx: nil)
        let resume = FeedPlaybackPosition(selection: .forPage(second, item: card, title: second.part),
                                          time: CMTime(seconds: 12, preferredTimescale: 600))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let original = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true; original?.makeKeyAndVisible() }
        var preview: VideoPlaybackModel?
        window.rootViewController = UIHostingController(rootView: BrowsePreviewBackground(
            item: card, position: .constant(resume), repeatsAtEnd: false, onPlayer: { preview = $0 }
        ).environment(\.scenePhase, .active))
        window.makeKeyAndVisible()
        for _ in 0..<120 {
            if let position = preview?.feedPosition, position.time.seconds >= 12,
               preview?.player?.timeControlStatus == .playing {
                XCTAssertEqual(position.selection.page.cid, second.cid)
                XCTAssertNotEqual(position.selection.page.cid, first.cid)
                return
            }
            try await Task.sleep(for: .milliseconds(250))
        }
        XCTFail("第二分P未从指定进度继续播放")
    }

    @MainActor func testSeekPreviewWithoutAStoryboardShowsCoverAboveTimestamp() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ABTV_LIVE_PLAYBACK"] == "1")
        let detail = try await BiliWebCatalog.detail(aid: 976148468)
        let cover = try XCTUnwrap(detail.pic)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let original = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true; original?.makeKeyAndVisible() }
        let artwork = PlayerSeekArtwork()
        window.rootViewController = UIHostingController(rootView: ZStack(alignment: .topLeading) {
            Color.purple
            PlayerSeekPreview(aid: 0, cid: 0, seconds: 45, duration: 100, width: 320, cover: cover, artwork: artwork)
                .offset(y: 250)
        }.ignoresSafeArea())
        window.makeKeyAndVisible()
        let context = CIContext()
        // This samples the top of the cover, above the gradient and timestamp.
        for _ in 0..<50 {
            try await Task.sleep(for: .milliseconds(150))
            let image = UIGraphicsImageRenderer(size: CGSize(width: 240, height: 30)).image { _ in
                window.drawHierarchy(in: window.bounds.offsetBy(dx: -20, dy: -12), afterScreenUpdates: true)
            }
            guard let ci = CIImage(image: image) else { continue }
            func rgb(_ name: String) -> [UInt8] {
                let pixel = ci.applyingFilter(name, parameters: [kCIInputExtentKey: CIVector(cgRect: ci.extent)])
                var bytes = [UInt8](repeating: 0, count: 4)
                context.render(pixel, toBitmap: &bytes, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                               format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
                return bytes
            }
            let highs = rgb("CIAreaMaximum"), lows = rgb("CIAreaMinimum")
            if (0..<3).contains(where: { Int(highs[$0]) - Int(lows[$0]) > 25 }) {
                XCTAssertNil(artwork.index)
                return
            }
        }
        XCTFail("缺少缩略图时封面没有显示")
    }

    @MainActor func testPlayingPartHasASeekPreviewFromItsStoryboard() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ABTV_LIVE_PLAYBACK"] == "1")
        let aid: Int64 = 976148468
        let detail = try await BiliWebCatalog.detail(aid: aid)
        let pages = try XCTUnwrap(detail.pages)
        let artwork = PlayerSeekArtwork()
        for page in pages.prefix(2) {
            await artwork.prepare(aid: aid, cid: page.cid)
            let tile = try XCTUnwrap(artwork.index?.tile(at: 72))
            await artwork.loadSheet(tile.url, for: .init(aid: aid, cid: page.cid))
            let sheet = try XCTUnwrap(artwork.sheet)
            XCTAssertEqual(sheet.url, tile.url)
            XCTAssertLessThanOrEqual(tile.rect.maxY, CGFloat(sheet.image.height))
            let crop = try XCTUnwrap(sheet.image.cropping(to: tile.rect))
            XCTAssertEqual(crop.width, Int(tile.rect.width))
            XCTAssertEqual(crop.height, Int(tile.rect.height))
        }
    }

    @MainActor func testReferenceArchiveKeepsColorBetweenKeyframes() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ABTV_LIVE_PLAYBACK"] == "1")
        let aid: Int64 = 117678882692916
        let detail = try await BiliWebCatalog.detail(aid: aid)
        let page = try XCTUnwrap(detail.pages?.first)
        let card = VideoCardItem(id: String(aid), aid: aid, bvid: detail.bvid ?? "", cid: page.cid, title: detail.title,
                                 coverURL: detail.pic ?? "", authorName: detail.owner?.name ?? "", authorFace: "",
                                 durationText: "", durationSeconds: page.duration, viewCountText: "", danmakuCountText: "",
                                 badgeText: nil, seasonId: nil, epId: nil, idx: nil)
        let model = VideoPlaybackModel()
        defer { model.stop() }
        await model.start(selection: .forPage(page, item: card, title: card.title))
        let player = try XCTUnwrap(model.player, model.errorMessage ?? "")
        let item = try XCTUnwrap(player.currentItem)
        let formats = try await item.asset.loadTracks(withMediaType: .video).first?.load(.formatDescriptions) ?? []
        print("显示帧输入", type(of: item.asset), formats.map(CMFormatDescriptionGetMediaSubType), item.videoComposition != nil)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let originalWindow = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        let screen = TVFullscreenPlayer(player: player, title: card.title, item: card, page: page, fromFeed: false, moveVideo: { _ in false }, toggle: model.togglePlayback,
                                        login: {}, triple: nil, tripleAnimating: false, pages: [page], select: { _ in }, restart: nil, dismiss: {},
                                        quality: model.quality, changeQuality: { _ in }, speed: 1, changeSpeed: { _ in },
                                        danmaku: .constant(false), loop: .constant(false), hasLoudness: false,
                                        loudness: .constant(false))
        window.rootViewController = UIHostingController(rootView: screen.ignoresSafeArea())
        window.makeKeyAndVisible()
        defer { window.isHidden = true; originalWindow?.makeKeyAndVisible() }
        func videoLayer(in layer: CALayer) -> AVPlayerLayer? {
            if let video = layer as? AVPlayerLayer, video.player === player { return video }
            return layer.sublayers?.lazy.compactMap { videoLayer(in: $0) }.first
        }
        let context = CIContext()
        var second = 1
        for _ in 0..<150 {
            try await Task.sleep(for: .milliseconds(120))
            guard item.currentTime().seconds >= Double(second),
                  let layer = videoLayer(in: window.layer), let frame = layer.displayedPixelBuffer() else { continue }
            let image = CIImage(cvPixelBuffer: frame)
            if second == 5 {
                let picture = try XCTUnwrap(context.createCGImage(image, from: image.extent))
                let shot = XCTAttachment(image: UIImage(cgImage: picture))
                shot.name = "同一投稿第五秒播放器显示帧"
                shot.lifetime = .keepAlways
                add(shot)
            }
            let average = image.applyingFilter("CIAreaAverage", parameters: ["inputExtent": CIVector(cgRect: image.extent)])
            var pixel = [UInt8](repeating: 0, count: 4)
            context.render(average, toBitmap: &pixel, rowBytes: 4, bounds: average.extent,
                           format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            // The first six seconds show neutral walls and pavement, including frames between keyframes.
            XCTAssertGreaterThan(Int(pixel[0]), Int(pixel[1]) / 2, "第 \(second) 秒红色通道异常 \(pixel)")
            XCTAssertGreaterThan(Int(pixel[2]), Int(pixel[1]) / 3, "第 \(second) 秒蓝色通道异常 \(pixel)")
            XCTAssertGreaterThan(pixel[0], 32, "第 \(second) 秒亮度异常 \(pixel)")
            second += 1
            if second > 6 { return }
        }
        XCTFail("第 \(second) 秒未取得解码画面")
    }

    @MainActor func testRecommendedArchiveDecodesVideoFrame() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ABTV_LIVE_PLAYBACK"] == "1")
        var checked = 0
        for page in 1...5 {
            let items = try await BiliWebCatalog.autoplayFeed(page: page).items
            for item in items where !item.isBangumi {
                guard let selection = VideoPlaybackSelection.fromCard(item) else { continue }
                checked += 1
                let model = VideoPlaybackModel()
                await model.start(selection: selection)
                defer { model.stop() }
                if let current = model.player?.currentItem {
                    let output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
                    current.add(output)
                    for _ in 0..<40 {
                        try await Task.sleep(for: .milliseconds(200))
                        let time = current.currentTime()
                        if time.seconds > 0.1 && output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) != nil { return }
                        if model.errorMessage != nil { break }
                    }
                }
                print("取流诊断", item.aid, model.errorMessage ?? "尚未解码")
                if checked == 4 { XCTFail("四条真实投稿均未解码"); return }
            }
        }
        XCTAssertGreaterThan(checked, 0, "本轮未返回普通投稿")
        XCTFail("未观察到视频解码帧")
    }
}
