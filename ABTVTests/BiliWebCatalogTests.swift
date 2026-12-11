import UIKit
import SwiftUI
import XCTest
@testable import ABTV

final class BiliWebCatalogTests: XCTestCase {
    @MainActor func testFourFavoriteCardsWrapAfterTheThirdColumn() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let original = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true; original?.makeKeyAndVisible() }
        let folders = (1...4).map {
            BiliFavoriteFolder(id: Int64($0), title: "片单" + String($0), mediaCount: 0, favState: 0, attr: $0 % 2)
        }
        let panel = PlayerFavoritesPanel(aid: 1, auth: .shared, loadFolders: { _, _ in folders }, didChoose: { XCTFail() })
        let host = UIHostingController(rootView: panel.ignoresSafeArea())
        window.rootViewController = host
        window.makeKeyAndVisible()
        let firstCardX = window.bounds.width - 939 + 27
        let samples = [(0, 0), (1, 0), (2, 0), (0, 1), (1, 1)]
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        // Sample the solid gray part of each folder, away from labels and focus outlines.
        func samplesMatch() -> Bool {
            let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: format)
            let image = renderer.image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
            guard let cgImage = image.cgImage else { return false }
            for (index, cell) in samples.enumerated() {
                let x = firstCardX + CGFloat(cell.0 * 301) + 50
                let y = CGFloat(145 + cell.1 * 170 + 122)
                guard let sample = cgImage.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)),
                      let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                                              bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
                      let data = context.data else { return false }
                context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                let expected = index == 4 ? 33 : 49
                if abs(Int(data.load(as: UInt8.self)) - expected) > 2 { return false }
            }
            return true
        }
        for _ in 0..<15 {
            try await Task.sleep(for: .milliseconds(100))
            if samplesMatch() { return }
        }
        let screenshot = XCTAttachment(image: UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        })
        add(screenshot)
        XCTFail("收藏夹未按三列换行")
    }

    func testPlayerFavoriteStatusAndFolderVisibility() throws {
        let saved = try decode(BiliFavoriteFolder.self, #"{"id":4,"title":"私藏","attr":5,"fav_state":1,"badge":{"icon_url":"https://example.com/icon.png"}}"#)
        let empty = try decode(BiliFavoriteFolder.self, #"{"id":8,"title":"片单","attr":4,"fav_state":0}"#)
        let unknown = try decode(BiliFavoriteFolder.self, #"{"id":9,"title":"片单"}"#)
        let later = try decode(BiliFavoriteFolder.self, #"{"id":10,"fid":-8,"title":"稍后再看","fav_state":1}"#)
        XCTAssertEqual(saved.isPublic, false)
        XCTAssertEqual(empty.isPublic, true)
        XCTAssertNil(unknown.isPublic)
        XCTAssertEqual(saved.badge?.iconUrl, "https://example.com/icon.png")
        XCTAssertFalse(later.isPickerFolder)
        XCTAssertEqual(BiliFavoriteFolder.containsVideo(in: [empty, unknown, saved]), true)
        XCTAssertEqual(BiliFavoriteFolder.containsVideo(in: [later, empty]), false)
        XCTAssertNil(BiliFavoriteFolder.containsVideo(in: [later, unknown]))
    }

    func testCancelFavoriteOnlyRemovesConfirmedMembershipsInEditableFolders() throws {
        let first = BiliFavoriteFolder(id: 401, title: "动漫", mediaCount: 1, favState: 1)
        let second = BiliFavoriteFolder(id: 502, title: "音乐", mediaCount: 1, favState: 1)
        let other = BiliFavoriteFolder(id: 603, title: "电影", mediaCount: 0, favState: 0)
        let later = BiliFavoriteFolder(id: 704, title: "稍后再看", mediaCount: 0, favState: 1)
        let unknown = BiliFavoriteFolder(id: 805, title: "历史", mediaCount: 1)
        let fields = try XCTUnwrap(BiliFavoriteFolder.removalFields(videoID: 99, folders: [other, second, later, first]))
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: fields.map { ($0.name, $0.value) }),
                       ["rid": "99", "type": "2", "del_media_ids": "502,401"])
        XCTAssertNil(BiliFavoriteFolder.removalFields(videoID: 99, folders: [unknown, first]))
        XCTAssertNil(BiliFavoriteFolder.removalFields(videoID: 99, folders: [other, later]))
    }

    func testFeedFocusPreviewAndAutomaticAdvanceHaveIndependentSwitches() throws {
        let config = BiliWebCatalog.AutoplaySettings.self
        let lazy = try decode(config, #"{"lazy_play":1,"auto_play":1,"auto_next":true,"default_sound":0}"#)
        XCTAssertFalse(lazy.previewsOnFocus)
        XCTAssertTrue(lazy.advancesAtEnd)
        XCTAssertTrue(lazy.muted)
        let manual = try decode(config, #"{"lazy_play":false,"auto_next":0,"default_sound":true}"#)
        XCTAssertTrue(manual.previewsOnFocus)
        XCTAssertFalse(manual.advancesAtEnd)
        XCTAssertFalse(manual.muted)
        XCTAssertFalse(try decode(config, #"{"auto_play":0}"#).previewsOnFocus)
        XCTAssertTrue(try decode(config, "{}").previewsOnFocus)
    }

    func testRecommendationPaginationUsesServerOffsetWithinEachBatch() throws {
        let type = BiliWebCatalog.AutoplaySettings.self
        XCTAssertEqual(try decode(type, #"{"pre_load_num":3}"#).nextPageOffset(count: 5), 3)
        XCTAssertEqual(try decode(type, #"{"pre_load_num":5}"#).nextPageOffset(count: 5), 1)
        XCTAssertEqual(try decode(type, #"{"pre_load_num":-1}"#).nextPageOffset(count: 5), 1)
        XCTAssertEqual(try decode(type, "{}").nextPageOffset(count: 5), 0)
    }

    func testDirectionalPlaybackUsesTheFeedUntilAnEpisodeIsSelected() throws {
        let entry = #"{"title":"分P投稿","auto_play":{"cid_list":[{"playurl_args":{"playurl_type":1,"object_id":8,"cid":71}}]}}"#
        let card = try XCTUnwrap(decode(BiliWebCatalog.AutoplayEntry.self, entry).card)
        let first = UGCVideoDetail.VideoPage(cid: 71, page: 1, part: "上", duration: 80)
        let second = UGCVideoDetail.VideoPage(cid: 98, page: 2, part: "下", duration: 65)
        let pages = [first, second]
        var selection = try XCTUnwrap(VideoPlaybackSelection.fromCard(card))
        XCTAssertNil(selection.adjacentPart(1, in: pages, fromFeed: true))
        XCTAssertEqual(selection.adjacentPart(1, in: pages, fromFeed: false)?.cid, second.cid)
        selection = VideoPlaybackSelection(item: card, page: second, title: second.part, followsParts: true)
        XCTAssertEqual(selection.adjacentPart(-1, in: pages, fromFeed: true)?.cid, first.cid)
        XCTAssertNil(selection.adjacentPart(1, in: pages, fromFeed: true))
        XCTAssertNil(selection.adjacentPart(-1, in: [first], fromFeed: true))
        selection.historyPosition = .resume(12)
        XCTAssertTrue(selection.fromBeginning.followsParts)
    }

    func testVolumeUsesNormalSceneTargetAndRespectsPeakAndQuietCutoff() throws {
        let metadata = #"""
        {"measured_i":-20,"measured_tp":-2,"measured_lra":8,"measured_threshold":-30,"target_i":-24,
         "target_tp":-1,"multi_scene_args":{"normal_target_i":"-14","undersized_target_i":-28}}
        """#
        let gain = try XCTUnwrap(decode(PlaybackLoudness.self, metadata).linearGain)
        XCTAssertEqual(gain, Float(pow(10.0, 1.0/20)), accuracy: 0.0001)
        XCTAssertNil(try decode(PlaybackLoudness.self, metadata.replacingOccurrences(of: "-20", with: "-40")).linearGain)
    }

    func testFeedbackKeepsReasonSeparateFromCategoryAndUsesCurrentPart() throws {
        let group = try decode(BiliFeedbackGroup.self, #"{"id":2,"type":"投诉内容","content":[{"id":12,"content":"广告内容"}]}"#)
        let archive = try decode(BiliWebCatalog.AutoplayEntry.self, #"""
        {"title":"投稿","uploader":{"up_mid":32},"auto_play":{"cid_list":[{"playurl_args":{"playurl_type":1,"object_id":12,"cid":14}}]}}
        """#)
        let fields = group.fields(for: try XCTUnwrap(group.content.first), item: try XCTUnwrap(archive.card), cid: 22)
        XCTAssertEqual(fields["type_id"], "2")
        XCTAssertEqual(fields["content"], "12")
        XCTAssertEqual(fields["cid"], "22")
        XCTAssertEqual(fields["upid"], "32")
        XCTAssertEqual(fields["ep_type"], "2")
    }

    func testShareTemplateUsesServiceStyleAndTheCurrentWorkIDs() throws {
        let item = VideoCardItem(id: "season", aid: 12, bvid: "", cid: 1, title: "", coverURL: "", authorName: "",
                                 authorFace: "", durationText: "", durationSeconds: 0, viewCountText: "", danmakuCountText: "",
                                 badgeText: nil, seasonId: 13, epId: 14, idx: nil)
        for style in [0, 1, 2, 3] {
            let info = try decode(PlayerShareInfo.self, "{\"share_style\":\(style),\"qr_img\":\"//i0.hdslb.com/demo.png\"}")
            XCTAssertEqual(info.offersSending, style == 1 || style == 3)
            XCTAssertEqual(info.hasCooldown, style == 1)
            XCTAssertEqual(info.qrImageURL?.absoluteString, "https://i0.hdslb.com/demo.png@410w_410h.png")
            XCTAssertEqual(info.pushFields(item: item, afterLogin: false).first, URLQueryItem(name: style == 1 ? "seasonid" : "sid", value: "13"))
            XCTAssertEqual(info.pushFields(item: item, afterLogin: true), [URLQueryItem(name: "sid", value: "13"), URLQueryItem(name: "epid", value: "14")])
        }
    }

    func testPlayerTopMenuUsesPageLineAndServerOrder() throws {
        let fixture = #"[{"page":"no_detail_common_v159_ugc","list":[{"tab":[{"type":26,"line":1},{"type":8,"line":2},{"type":44,"line":1},{"type":26,"line":1}]},{"tab":[{"type":7}]}]}]"#
        let pages = try decode([TVPlaybackMenuPage].self, fixture)
        XCTAssertEqual(TVPlaybackMenuPage.topActions(pages: pages, fromFeed: true), [26, 44])
        XCTAssertEqual(TVPlaybackMenuPage.topActions(pages: [], fromFeed: true), [35, 26, 34, 28, 27, 44])
    }

    func testChannelTabArtworkUsesTheServerVariantForItsFocusState() throws {
        let channel = try decode(BiliChannel.Region.self, #"{"id":472,"type":16,"name":"漫剧","image":"//example.org/plain.png","image_focus_v2":"//example.org/selected.png","image_selected_v2":"//example.org/focused.png"}"#).channel
        XCTAssertEqual(channel.tabImage(in: .init(selected: false, focused: false)), "https://example.org/plain.png")
        XCTAssertEqual(channel.tabImage(in: .init(selected: true, focused: false)), "https://example.org/selected.png")
        XCTAssertEqual(channel.tabImage(in: .init(selected: true, focused: true)), "https://example.org/focused.png")
        XCTAssertEqual(channel.tabImage(in: .init(selected: false, focused: true)), "https://example.org/focused.png")

        let children = try decode(BiliChannel.Region.self, #"{"id":57,"type":32,"name":"少儿","image":"//example.org/kids.png","image_focus_v2":"//example.org/kids-selected.png","image_selected_v2":"//example.org/kids-focused.png"}"#).channel
        XCTAssertEqual(children.tabImage(in: .regular), "https://example.org/kids.png")
        XCTAssertEqual(children.tabImage(in: .selected), "https://example.org/kids-selected.png")
        XCTAssertEqual(children.tabImage(in: .focused), "https://example.org/kids-focused.png")

        var incomplete = children
        incomplete.focusedImage = nil
        XCTAssertNil(incomplete.tabImage(in: .regular))
        XCTAssertNil(incomplete.tabImage(in: .selected))
        XCTAssertNil(incomplete.tabImage(in: .focused))
    }

    func testHomeDirectoryUsesServerManagementAvailabilityAndTitle() throws {
        let enabled = try decode(BiliChannel.HomeDirectory.Settings.self, #"{"allow_sort":true,"setting_name":"导航设置"}"#)
        let unnamed = try decode(BiliChannel.HomeDirectory.Settings.self, #"{"allow_sort":true,"setting_name":" "}"#)
        let disabled = try decode(BiliChannel.HomeDirectory.Settings.self, #"{"allow_sort":false,"setting_name":"导航设置"}"#)
        let unspecified = try decode(BiliChannel.HomeDirectory.Settings.self, #"{}"#)
        XCTAssertEqual(enabled.managementTitle, "导航设置")
        XCTAssertEqual(unnamed.managementTitle, "分区管理")
        XCTAssertNil(disabled.managementTitle)
        XCTAssertNil(unspecified.managementTitle)
    }

    func testHomeDirectoryCacheKeepsTheLastNonemptyOrderForEachAccount() throws {
        let suite = "HomeDirectoryTests.\(UUID())"
        let storage = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { storage.removePersistentDomain(forName: suite) }
        let regions = try decode([BiliChannel.Region].self, #"[{"id":197,"name":"风起岭南","type":19},{"id":38,"name":"推荐","type":5}]"#)
        let settings = BiliChannel.HomeDirectory.Settings(allowSort: true, settingName: nil)
        BiliChannel.cacheHomeDirectory(.init(regions: regions, settings: settings), account: 23, storage: storage)
        BiliChannel.cacheHomeDirectory(.init(regions: [], settings: settings), account: 23, storage: storage)

        let restored = try XCTUnwrap(BiliChannel.cachedHomeDirectory(account: 23, storage: storage))
        XCTAssertEqual(BiliChannel.channels(from: restored.regions).map(\.id), [.page(197), .recommended])
        XCTAssertEqual(restored.settings.managementTitle, "分区管理")
        XCTAssertNil(BiliChannel.cachedHomeDirectory(account: 0, storage: storage))
        XCTAssertNil(BiliChannel.cachedHomeDirectory(account: 42, storage: storage))
    }

    func testEditorialRegionWithoutIndexRoutesByPageIDAndPreservesTopic() throws {
        let region = try decode(BiliChannel.Region.self, #"{"id":197,"type":19,"name":"风起岭南","image_background":"https://example.org/bg.jpg"}"#)
        XCTAssertEqual(region.channel.id, .page(197))
        XCTAssertEqual(region.channel.backgroundURL, "https://example.org/bg.jpg")
        XCTAssertNil(region.channel.index)
        let module = try decode(BiliWebCatalog.EditorialModule.self, #"{"type":9,"name":"首屏","title":"","data":[{"type":3,"title":" ","topic":{"id":4302,"name":"风起岭南 领潮向新"}}]}"#)
        XCTAssertEqual(module.data?.first?.topic?.id, 4302)
        XCTAssertTrue(module.cards.isEmpty)
    }

    func testPlayerRowUsesTheFirstEpisodeCoverForListsSevenAndNine() throws {
        let entry = try decode(BiliWebCatalog.AutoplayEntry.self, #"{"card_type":1,"card_id":17,"title":"视频","horizontal_url":"https://example.org/card.jpg","auto_play":{"cid_list":[{"horizontal_url":"https://example.org/episode.jpg"}]}}"#)
        XCTAssertEqual(entry.card(listType: 7)?.coverURL, "https://example.org/episode.jpg")
        XCTAssertEqual(entry.card(listType: 9)?.coverURL, "https://example.org/episode.jpg")
        XCTAssertEqual(entry.card(listType: 11)?.coverURL, "https://example.org/card.jpg")
        XCTAssertEqual(entry.card?.coverURL, "https://example.org/card.jpg")
    }

    func testStandalonePlayerListSurvivesWithoutTabMetadata() throws {
        let response = try decode(PlayerCardResponse.self, #"{"play_list":[{"list_name":"相关推荐","group_id":-1,"list_type":7,"list_cards":[{"card_type":1,"card_id":99,"title":"视频"}]}]}"#)
        XCTAssertEqual(response.modules.first?.title, "相关推荐")
        XCTAssertEqual(response.modules.first?.entries.first?.id, "autoplay-post-99")
    }

    func testPlayerWorksFocusUsesCurrentVideoAndRestoresOnlyExistingCards() throws {
        let response = try decode(PlayerCardResponse.self, #"{"play_list":[{"list_name":"Ta的作品","list_type":11,"list_cards":[{"card_type":1,"card_id":41,"title":"一"},{"card_type":1,"card_id":42,"title":"二"}]},{"list_name":"榜单","list_type":15,"list_cards":[{"card_type":1,"card_id":43,"title":"三"}]}]}"#)
        XCTAssertEqual(response.modules.count, 1)
        let works = try XCTUnwrap(response.modules.first)
        let current = try XCTUnwrap(decode(BiliWebCatalog.AutoplayEntry.self, #"{"card_type":1,"card_id":42,"title":"二"}"#).card)
        XCTAssertEqual(works.focusID(playing: current, remembered: nil), "autoplay-post-42")
        XCTAssertEqual(works.focusID(playing: current, remembered: "autoplay-post-41"), "autoplay-post-41")
        XCTAssertEqual(works.focusID(playing: current, remembered: "removed"), "autoplay-post-42")
    }

    func testPlayerCardUsesTabOrderAndKeepsEachListsCardsSeparate() throws {
        let json = #"""
        {
          "title":"播放页标题","ugc_ext":{"archive_view":"20万+"},
          "playlist_tab":[{"title":"Ta的作品","group_id":3,"list_type":11},{"title":"合集","group_id":3,"list_type":4},{"title":"相关推荐","group_id":5,"list_type":4}],
          "play_list":[
            {"group_id":5,"list_type":4,"list_cards":[{"card_type":1,"card_id":301,"title":"推荐视频"}]},
            {"group_id":3,"list_type":11,"list_cards":[{"card_type":1,"card_id":101,"title":"作品一"},{"card_type":1,"card_id":101,"title":"作品一"}]},
            {"group_id":3,"list_type":4,"list_cards":[{"card_type":1,"card_id":201,"title":"合集中的视频"}]}
          ]
        }
        """#
        let response = try decode(PlayerCardResponse.self, json)
        XCTAssertEqual(response.title, "播放页标题")
        XCTAssertEqual(response.ugcExt?.archiveView, "20万+")
        XCTAssertEqual(response.modules.map(\.title), ["Ta的作品", "Ta的合集", "相关推荐"])
        XCTAssertEqual(response.modules.map { $0.entries.map(\.id) },
                       [["autoplay-post-101"], ["autoplay-post-201"], ["autoplay-post-301"]])
    }

    func testPlayerDrawerKeepsTVCollectionCardsAndUpdateSubtitles() throws {
        let json = #"""
        {"playlist_tab":[{"title":"Ta的作品","group_id":3,"list_type":11},{"title":"Ta的合集","group_id":6,"list_type":13},{"title":"相关推荐","group_id":7,"list_type":2}],
         "play_list":[
          {"group_id":3,"list_type":11,"list_cards":[{"card_type":1,"card_id":12,"title":"作品","ugc_ext":{"list_subtitle":{"text":"12.02 更新"}}}]},
          {"group_id":6,"list_type":13,"list_cards":[{"card_type":17,"card_id":208153,"title":"合集","subtitle2":"2023.10.04更新","horizontal_url":"//example.com/album.jpg","serial_ext":{"show_new_style":true,"total_desc":"10个视频"}}]},
          {"group_id":7,"list_type":2,"list_cards":[{"card_type":1,"card_id":13,"title":"推荐","subtitle2":"11.26更新","ugc_ext":{"list_subtitle":{"text":"其他列表描述"}}}]}
         ]}
        """#
        let modules = try decode(PlayerCardResponse.self, json).modules
        XCTAssertEqual(modules.count, 3)
        XCTAssertEqual(modules.map { $0.entries.first?.subtitle }, ["12.02 更新", "2023.10.04更新", "11.26更新"])
        XCTAssertEqual(modules[1].entries[0].collectionBadge, "10个视频")
        guard case let .serial(album) = modules[1].entries.first else { return XCTFail("合集应保持独立类型") }
        XCTAssertEqual(album.id, 208153)
        XCTAssertEqual(album.cover, "https://example.com/album.jpg")
    }

    func testPlayerDrawerOrdersUseTheServerCardIDsAndSelectedLabel() throws {
        let json = #"""
        {"play_list":[{"list_name":"Ta的作品","list_type":11,
          "list_cards":[{"card_type":1,"card_id":12,"title":"较新","ugc_ext":{"list_subtitle":{"text":"3天前 更新"}}},
                        {"card_type":1,"card_id":13,"title":"较早","subtitle2":"其他页面副标题"}],
          "order_ids":[{"type":1,"selected":1,"text":"最新","order":[12,13]},
                       {"type":2,"text":"最早","order":[13,999,12]}]}]}
        """#
        let works = try XCTUnwrap(decode(PlayerCardResponse.self, json).modules.first)
        XCTAssertEqual(works.order(nil)?.title, "最新")
        XCTAssertEqual(works.entries.first?.subtitle, "3天前 更新")
        XCTAssertNil(works.entries.last?.subtitle)
        XCTAssertEqual(works.entries(orderedBy: 2).map(\.title), ["较早", "较新"])
    }

    func testTimedTemplateReadsCommandsAndHonorsThePlaybackWindow() throws {
        // A unary TvViewProgressReply with one irrelevant command and one horizontal question.
        func field(_ tag: UInt8, _ bytes: [UInt8]) -> [UInt8] {
            let size = bytes.count
            let length = size < 128 ? [UInt8(size)] : [UInt8(size & 127) | 128, UInt8(size >> 7)]
            return [tag] + length + bytes
        }
        let args = #"{"qid":12,"duration":5000,"options":[{"id":"3","content":"喜欢","selected":1}]}"#
        let known = field(34, Array("#YST_QUESTION_HORIZONAL#".utf8)) + [48, 50] + field(74, Array(args.utf8)) + field(82, [49])
        let guide = field(18, field(34, Array("#OTHER#".utf8))) + field(18, known)
        let reply = field(10, guide)
        let frame = Data([0, 0, 0, 0, UInt8(reply.count)] + reply)
        let commands = try TVCommandDanmaku.decode(frame: frame)
        XCTAssertEqual(commands.count, 1)
        let question = try XCTUnwrap(commands.first)
        XCTAssertEqual(question.style, .horizontalQuestion)
        XCTAssertEqual(question.extra.options?.first?.selected, true)
        XCTAssertEqual(question.extra.qid, "12")
        XCTAssertFalse(question.canAppear(at: 49))
        XCTAssertTrue(question.canAppear(at: 50))
        XCTAssertTrue(question.canAppear(at: 5050))
        XCTAssertFalse(question.canAppear(at: 5051))
        XCTAssertThrowsError(try TVCommandDanmaku.decode(frame: frame.dropLast()))
    }

    @MainActor func testCommandCardsHandleRemoteEdgesAndVideoSwitching() {
        XCTAssertEqual(PlayerCommandCard.navigation(style: .horizontalQuestion, direction: .down, focus: 1, count: 3), .moveVideo)
        XCTAssertEqual(PlayerCommandCard.navigation(style: .horizontalQuestion, direction: .up, focus: 1, count: 3), .stay)
        XCTAssertEqual(PlayerCommandCard.navigation(style: .horizontalQuestion, direction: .right, focus: 2, count: 3), .focus(2))
        XCTAssertEqual(PlayerCommandCard.navigation(style: .question, direction: .up, focus: 1, count: 3), .focus(0))
        XCTAssertEqual(PlayerCommandCard.navigation(style: .feedback, direction: .down, focus: 2, count: 3), .focus(2))
        XCTAssertEqual(PlayerCommandCard.navigation(style: .question, direction: .left, focus: 1, count: 3), .stay)
        XCTAssertEqual(PlayerCommandCard.navigation(style: .follow, direction: .down, focus: 0, count: 0), .moveVideo)
    }

    func testBookingTemplateReadsReservationStateAndIDs() throws {
        let extra = try decode(TVCommandDanmaku.Extra.self, #"{"booking_id":212,"booking_tp":"1","booked":1,"need_login_flag":2,"button_text":"预约","booking_toast":"已预约","cover_img":"//i0.hdslb.com/cover.png"}"#)
        XCTAssertEqual(extra.subscription.bookingId, "212")
        XCTAssertEqual(extra.subscription.bookingTp, "1")
        XCTAssertTrue(extra.subscription.booked)
        XCTAssertEqual(extra.subscription.needLoginFlag, 2)
        XCTAssertEqual(extra.buttonText, "预约")
        XCTAssertEqual(extra.subscription.bookingToast, "已预约")
    }

    func testLabFourKPreferenceAppliesOnlyToTheFourKQuality() {
        XCTAssertEqual(PlayerLab.requestedQuality(120, fourKState: 0), 80)
        XCTAssertEqual(PlayerLab.requestedQuality(120, fourKState: 1), 120)
        XCTAssertEqual(PlayerLab.requestedQuality(120, fourKState: -1), 120)
        XCTAssertEqual(PlayerLab.requestedQuality(64, fourKState: 0), 64)
    }

    func testDanmakuSegmentPreservesTimeDirectionColorAndUTF8() throws {
        let content = Array("你好".utf8)
        let fields: [UInt8] = [16, 0xf4, 3, 24, 5, 32, 25, 40, 127, 58, UInt8(content.count)] + content
        let data = Data([10, UInt8(fields.count)] + fields)
        let row = try XCTUnwrap(BiliDanmaku.decode(data).first)
        XCTAssertEqual(row.time, 0.5)
        XCTAssertEqual(row.mode, 5)
        XCTAssertEqual(row.color, 127)
        XCTAssertEqual(row.text, "你好")
        XCTAssertThrowsError(try BiliDanmaku.decode(data.dropLast()))
    }
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(type, from: Data(json.utf8))
    }

    func testArchiveHistoryResumesItsPartAndReplayStartsAtZero() throws {
        let entry = try decode(HistoryItem.self, """
        {"title":"上下集","author_name":"作者","duration":100,"progress":48,
         "history":{"business":"archive","oid":10,"cid":22,"page":1}}
        """)
        let card = try XCTUnwrap(entry.toVideoCardItem(index: 0))
        let detail = try decode(UGCVideoDetail.self, """
        {"aid":10,"title":"上下集","pages":[
          {"cid":11,"page":1,"part":"上","duration":100},{"cid":22,"page":2,"part":"下","duration":100}]}
        """)
        XCTAssertEqual(card.subtitle, "作者 · 已看 00:48")
        let start = try XCTUnwrap(VideoPlaybackSelection.initial(for: card, detail: detail))
        XCTAssertEqual(start.page.cid, 22)
        XCTAssertEqual(start.startTime.seconds, 48)
        XCTAssertEqual(start.fromBeginning.page.cid, 22)
        XCTAssertEqual(start.fromBeginning.startTime.seconds, 0)
        let anotherPart = try XCTUnwrap(VideoPlaybackSelection.initial(for: card, detail: detail, preferredCID: 11))
        XCTAssertEqual(anotherPart.page.cid, 11)
        XCTAssertEqual(anotherPart.startTime.seconds, 0)
        let differentVideo = try decode(UGCVideoDetail.self, #"{"aid":20,"cid":22,"title":"另一个视频","duration":100}"#)
        XCTAssertNil(VideoPlaybackSelection.initial(for: card, detail: differentVideo))
    }

    func testHistoryFallsBackToPageNumberOnlyWhenCIDIsMissing() throws {
        let detail = try decode(UGCVideoDetail.self, """
        {"aid":10,"title":"上下集","pages":[
          {"cid":11,"page":1,"part":"上","duration":100},{"cid":22,"page":2,"part":"下","duration":100}]}
        """)
        func card(cid: Int, page: Int) throws -> VideoCardItem {
            let entry = try decode(HistoryItem.self, """
            {"progress":48,"history":{"business":"archive","oid":10,"cid":\(cid),"page":\(page)}}
            """)
            return try XCTUnwrap(entry.toVideoCardItem(index: 0))
        }
        let recorded = try XCTUnwrap(VideoPlaybackSelection.initial(for: card(cid: 0, page: 2), detail: detail))
        XCTAssertEqual(recorded.page.cid, 22)
        XCTAssertEqual(recorded.startTime.seconds, 48)
        XCTAssertNil(try VideoPlaybackSelection.initial(for: card(cid: 33, page: 2), detail: detail))
        XCTAssertNil(try VideoPlaybackSelection.initial(for: card(cid: 0, page: 0), detail: detail))
        let onePart = try decode(UGCVideoDetail.self, #"{"aid":10,"cid":11,"title":"单集","duration":100}"#)
        XCTAssertEqual(try VideoPlaybackSelection.initial(for: card(cid: 0, page: 0), detail: onePart)?.startTime.seconds, 48)
    }

    func testPGCHistorySelectsEpisodeAndDoesNotSeekWhenItsMediaHasChanged() throws {
        let season = try decode(BiliWebCatalog.Season.self, """
        {"season_id":10,"title":"剧集","episodes":[
          {"id":5,"cid":55,"title":"1","duration":200000},{"id":8,"cid":88,"title":"2","duration":200000}]}
        """)
        func card(cid: Int) throws -> VideoCardItem {
            let entry = try decode(HistoryItem.self, """
            {"progress":100,"history":{"business":"pgc","oid":10,"epid":8,"cid":\(cid)}}
            """)
            return try XCTUnwrap(entry.toVideoCardItem(index: 0))
        }
        let episode = try card(cid: 0)
        XCTAssertEqual(episode.aid, 0)
        XCTAssertEqual(episode.epId, 8)
        let recorded = try XCTUnwrap(VideoPlaybackSelection.initial(for: episode, detail: season.detail))
        XCTAssertEqual(recorded.page.epId, 8)
        XCTAssertEqual(recorded.startTime.seconds, 100)
        let changed = try XCTUnwrap(VideoPlaybackSelection.initial(for: card(cid: 55), detail: season.detail))
        XCTAssertEqual(changed.page.epId, 8)
        XCTAssertEqual(changed.startTime.seconds, 0)
        let unsupported = try decode(HistoryItem.self, #"{"history":{"business":"live","oid":10,"cid":88}}"#)
        XCTAssertNil(unsupported.toVideoCardItem(index: 0))
    }

    func testHistoryTreatsTheLastFiveSecondsAndCloudCompletionAsWatched() throws {
        for (seconds, state): (Int, WatchHistory.Position) in [
            (0, .beginning), (94, .resume(94)), (95, .completed), (100, .completed),
            (101, .completed), (-1, .completed)
        ] {
            let entry = try decode(HistoryItem.self, """
            {"progress":\(seconds),"duration":100,"history":{"business":"archive","oid":10,"cid":11}}
            """)
            let card = try XCTUnwrap(entry.toVideoCardItem(index: 0))
            let onePart = try decode(UGCVideoDetail.self, #"{"aid":10,"cid":11,"title":"单集","duration":100}"#)
            let start = try XCTUnwrap(VideoPlaybackSelection.initial(for: card, detail: onePart))
            XCTAssertEqual(start.historyPosition, state)
            if state == .completed {
                XCTAssertEqual(card.subtitle, "已看完")
                XCTAssertEqual(start.startTime.seconds, 0)
            }
        }
    }

    func testEditorialHeroShowsFiveSlotsAndPreservesSeasonIdentity() throws {
        let entries = (1...7).map { id in
            #"{"season_id":\#(id),"title":"剧集","cover":"//example.com/cover","subtitle":"副标题","new_ep":{"id":109,"index_show":"全7集"},"cornermark":{"title":"热播","link":"//example.com/badge"}}"#
        }.joined(separator: ",")
        let module = try decode(BiliWebCatalog.EditorialModule.self, #"{"type":1,"title":"","data":[\#(entries)]}"#)
        XCTAssertEqual(module.cards.compactMap(\.seasonId), [1, 2, 3, 4, 5])
        let card = try XCTUnwrap(module.cards.first)
        XCTAssertEqual(card.aid, 0)
        XCTAssertEqual(card.subtitle, "副标题")
        XCTAssertEqual(card.cornerMarkURL, "https://example.com/badge")
    }

    func testEditorialRoutingUsesEntryTypeEvenWhenPostIDIsNamedSeasonID() throws {
        let module = try decode(BiliWebCatalog.EditorialModule.self, """
        {"type":6,"id":17,"name":"综艺名场面","data":[
          {"type":2,"season_id":123,"title":"投稿","new_ep":{"id":0}},
          {"type":1,"season_id":123,"title":"剧集","new_ep":{"id":456}},
          {"type":9,"season_id":123,"title":"其他入口"},
          {"type":2,"season_id":123,"title":"重复运营位"}]}
        """)
        let cards = module.cards
        XCTAssertEqual(cards.count, 3)
        XCTAssertEqual(cards[0].aid, 123)
        XCTAssertFalse(cards[0].isBangumi)
        XCTAssertNil(cards[0].epId)
        XCTAssertEqual(cards[1].seasonId, 123)
        XCTAssertEqual(cards[1].epId, 456)
        XCTAssertEqual(cards[1].sectionTitle, "综艺名场面")
        XCTAssertEqual(Set(cards.map(\.id)).count, cards.count)
    }

    func testSeasonPanelGroupsTwentyEpisodesAndKeepsDistinctEpisodeIdentity() throws {
        let episodes = (1...24).map { n in
            // The same media CID can be referenced by two episode entries.
            let cid = n == 21 ? 1001 : 1000 + n
            return #"{"id":\#(2000 + n),"cid":\#(cid),"title":"\#(n)","long_title":"第\#(n)章"}"#
        }.joined(separator: ",")
        func pages(type: Int) throws -> [UGCVideoDetail.VideoPage] {
            let json = #"{"season_id":21,"type":\#(type),"title":"作品","episodes":[\#(episodes)]}"#
            return try XCTUnwrap(decode(BiliWebCatalog.Season.self, json).detail.pages)
        }
        let season = try pages(type: 1)
        let groups = PlayerEpisodeGroup.make(season, compact: true)
        XCTAssertEqual(groups.map(\.title), ["1~20", "21~24"])
        XCTAssertEqual(groups.map { $0.pages.count }, [20, 4])
        let current = try XCTUnwrap(PlayerEpisodeGroup.current(in: season, cid: 1001, episodeID: 2021))
        XCTAssertEqual(groups[1].pages.first?.playbackID, current.playbackID)
        XCTAssertNotEqual(current.playbackID, season[0].playbackID)
        XCTAssertEqual(current.episodeTitle, "21")
        XCTAssertEqual(current.episodeLongTitle, "第21章")
        XCTAssertNil(PlayerEpisodeGroup.current(in: season, cid: 1001, episodeID: 3000))
        XCTAssertEqual(PlayerEpisodeGroup.make(Array(season.prefix(20)), compact: true).count, 1)
        XCTAssertEqual(PlayerEpisodeGroup.make(season, compact: false).count, 1)
        XCTAssertEqual(try PlayerEpisodeGroup.make(pages(type: 7), compact: true).count, 1)
    }

    func testSeasonPanelPreservesSPTitlesAndOmitsDuplicateDescriptions() throws {
        let source = """
        {"season_id":14,"title":"作品","episodes":[
            {"id":1,"cid":10,"title":"SP","long_title":"特别篇","show_title":"特别篇 SP"},
            {"id":2,"cid":20,"title":"序章","long_title":"序章"},
            {"id":3,"cid":30,"long_title":"制作访谈"},
            {"id":4,"cid":40}]}
        """
        let pages = try XCTUnwrap(decode(BiliWebCatalog.Season.self, source).detail.pages)
        XCTAssertEqual(pages.map(\.episodeTitle), ["SP", "序章", "制作访谈", "第4集"])
        XCTAssertEqual(pages.map(\.episodeLongTitle), ["特别篇", nil, nil, nil])
        XCTAssertEqual(pages.map(\.part), ["特别篇 SP", "序章", "制作访谈", "第4集"])
    }

    func testSeasonEpisodesUsePlayableEpisodeIDAndKeepMembershipBadge() throws {
        let season = try decode(BiliWebCatalog.Season.self, """
        {"season_id":1,"title":"测试剧集","episodes":[
          {"id":17,"aid":34,"cid":51,"title":"1","long_title":"第一章","duration":92000,"badge":"会员"},
          {"id":18,"aid":35,"cid":0,"title":"预告"}
        ]}
        """)
        let pages = try XCTUnwrap(season.detail.pages)
        XCTAssertEqual(pages.count, 1)
        XCTAssertEqual(pages[0].epId, 17)
        XCTAssertEqual(pages[0].cid, 51)
        XCTAssertEqual(pages[0].duration, 92)
        XCTAssertEqual(pages[0].badge, "会员")
        XCTAssertEqual(season.detail.aid, 34)
        let result = try decode(BiliResponse<TVPlayURLResponse>.self,
                                #"{"code":0,"result":{"quality":64,"is_preview":1,"durl":[{"url":"https://example.com/preview.mp4"}]}}"#)
        XCTAssertEqual(result.payload?.isPreview, 1)
    }

    func testDifferentFeedSlotAndHighlightedSearchTitle() throws {
        let slot = try decode(BiliWebCatalog.HomeSlot.self, #"{"goto":"live","owner":"a different schema"}"#)
        XCTAssertNil(slot.card)
        let entry = try decode(BiliWebCatalog.SearchVideo.self,
                               #"{"aid":12,"bvid":"BV1","title":"<em class='keyword'>A</em> &amp; B","duration":"1:02:03","video_review":31}"#)
        XCTAssertEqual(entry.card?.title, "A & B")
        XCTAssertEqual(entry.card?.durationSeconds, 3723)
        XCTAssertEqual(entry.card?.danmakuCountText, "31")
    }

    func testSearchQueryPreservesAmpersandsPlusAndUnicode() throws {
        let keyword = "C++ & 动画"
        let url = try BiliWebCatalog.requestURL("/x/web-interface/search/type", ["keyword": keyword])
        XCTAssertTrue(url.absoluteString.contains("%2B%2B"))
        XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems, [.init(name: "keyword", value: keyword)])
    }

    func testAutoplayUsesSelectedContentIDAndServerLikeAction() throws {
        let data = """
        {"card_type":1,"card_id":91,"title":"本周推荐","horizontal_url":"//example.com/cover.jpg",
         "cornermark":{"link":"//example.com/mark.png"},
         "uploader":{"up_name":"创作者","up_face":"//example.com/face.png"},"ugc_ext":{"actions":[{"type":"like"}]},
         "auto_play":{"cid_list":[{"firsti":"https://example.com/frame.jpg","duration":105,"publish_date":"11月8日",
         "playurl_args":{"playurl_type":1,"object_id":92,"cid":125}}]}}
        """
        let card = try XCTUnwrap(decode(BiliWebCatalog.AutoplayEntry.self, data).card)
        XCTAssertEqual(card.aid, 92)
        XCTAssertEqual(card.cid, 125)
        XCTAssertEqual(card.coverURL, "https://example.com/cover.jpg")
        XCTAssertEqual(card.previewFrameURL, "https://example.com/frame.jpg")
        XCTAssertEqual(card.authorName, "创作者")
        XCTAssertEqual(card.publishedDateText, "11月8日")
        XCTAssertEqual(card.cornerMarkURL, "https://example.com/mark.png")
        XCTAssertEqual(card.allowsFeedLike, true)
        let otherUGC = data.replacingOccurrences(of: #""card_type":1"#, with: #""card_type":6"#)
        XCTAssertEqual(try decode(BiliWebCatalog.AutoplayEntry.self, otherUGC).card?.allowsFeedLike, true)
        let noAction = data.replacingOccurrences(of: #""actions":[{"type":"like"}]"#, with: #""actions":[]"#)
        XCTAssertEqual(try decode(BiliWebCatalog.AutoplayEntry.self, noAction).card?.allowsFeedLike, false)
    }

    func testUploaderActionRoutesToTheDeclaredSpaceAndKeepsTheCollectionIDs() throws {
        func link(_ action: String, cardType: Int = 1) throws -> FeedRowInfo.UploaderLink? {
            let json = #"{"card_type":\#(cardType),"card_id":99,"title":"推荐","uploader":{"up_mid":12},"ugc_ext":{"actions":[\#(action)]}}"#
            return try decode(BiliWebCatalog.AutoplayEntry.self, json).card?.feedRow?.uploaderLink
        }
        let entry = try link(#"{"type":"jump","text":"作者投稿","icon":"//i.example.com/avatar"}"#)
        XCTAssertEqual(entry?.id, 12)
        XCTAssertNil(entry?.startAid)
        XCTAssertEqual(try link(#"{"type":"jump","jump_to":"bilibili://ott/continuous?type=up&mid=72&start_aid=93"}"#)?.startAid, 93)
        XCTAssertEqual(entry?.text, "作者投稿")
        XCTAssertEqual(entry?.iconURL, "https://i.example.com/avatar")
        XCTAssertEqual(try link(#"{"type":"jump","jump_to":"bilibili://ott/continuous?type=up&mid=72"}"#)?.id, 72)
        XCTAssertNil(try link(#"{"type":"jump","jump_to":"bilibili://ott/continuous?type=tag&mid=72"}"#))
        XCTAssertNil(try link(#"{"type":"like"}"#))
        XCTAssertNil(try link(#"{"type":"jump"}"#, cardType: 2))
        let page = try decode(BiliWebCatalog.UploaderPage.self, #"{"default_type_title":"","seasons":{"list":[{"id":4,"title":"音乐"},{"id":4,"title":"音乐"},{"id":0,"title":"全部"},{"id":9,"title":"舞台"}]}}"#)
        XCTAssertEqual(page.collections.map(\.id), [0, 4, 9])
        XCTAssertEqual(page.collections.map(\.title), ["全部内容", "音乐", "舞台"])
    }

    func testRecommendationSeasonActionUsesOnlyTheLeadingJumpAndStartsTheSeries() throws {
        func recommendation(_ jumps: String) throws -> VideoCardItem {
            let json = #"{"card_type":1,"title":"预告","auto_play":{"cid_list":[{"playurl_args":{"playurl_type":1,"object_id":123,"cid":456}}]},"jumps":\#(jumps)}"#
            return try XCTUnwrap(decode(BiliWebCatalog.AutoplayEntry.self, json).card)
        }
        let trailer = try recommendation(#"[{"jump_type":3,"jump_id":82,"jump_text":"看正片"}]"#)
        XCTAssertEqual(trailer.feedRow?.seasonLink?.text, "看正片")
        XCTAssertEqual(VideoPlaybackSelection.fromCard(trailer)?.page.cid, 456)
        let season = try XCTUnwrap(trailer.linkedSeason)
        XCTAssertEqual(season.seasonId, 82)
        XCTAssertEqual(season.aid, 0)
        XCTAssertNil(VideoPlaybackSelection.fromCard(season))
        XCTAssertEqual(try recommendation(#"[{"jump_type":3,"jump_id":82,"jump_text":"  "}]"#).feedRow?.seasonLink?.text, "看全集")
        XCTAssertNil(try recommendation(#"[{"jump_type":1},{"jump_type":3,"jump_id":82}]"#).linkedSeason)
        XCTAssertNil(try recommendation(#"[{"jump_type":3,"jump_id":0}]"#).linkedSeason)
    }

    func testRecommendationCaptionUsesTheTVListSubtitleAndTag() throws {
        let post = #"""
        {"card_type":1,"card_id":83,"title":"音乐投稿","uploader":{"up_name":"作者","up_face":"//example.com/avatar"},
         "ugc_ext":{"list_subtitle":{"text":"音乐","icon":"//example.com/music"}},
         "auto_play":{"cid_list":[{"publish_date":"11月8日","playurl_args":{"playurl_type":1,"object_id":83,"cid":91}}]}}
        """#
        let info = try XCTUnwrap(decode(BiliWebCatalog.AutoplayEntry.self, post).card?.feedRow)
        XCTAssertEqual(info.caption, "音乐")
        XCTAssertEqual(info.iconURL, "https://example.com/music")
        XCTAssertTrue(info.hasPreview)
        XCTAssertNil(info.tag)
        let collection = #"""
        {"card_type":18,"title":"作品集","serial_ext":{"list_subtitle":{"text":"更新至77集"}},
         "labels":[{"label_type":9,"text":"追更","text_color":"#EEEEEE","border_color":"#FF6186"}],
         "auto_play":{"cid_list":[{"playurl_args":{"playurl_type":1,"object_id":8,"cid":9}}]}}
        """#
        let series = try XCTUnwrap(decode(BiliWebCatalog.AutoplayEntry.self, collection).card?.feedRow)
        XCTAssertEqual(series.caption, "更新至77集")
        XCTAssertEqual(series.tag?.text, "追更")
        XCTAssertEqual(series.tag?.borderColor, "#FF6186")
        XCTAssertEqual(series.iconURL, "")
        let resume = #"""
        {"card_type":1,"card_id":83,"card_from":6,"title":"推荐","catalog":{"catalog_name":"音乐"},
         "labels":[{"label_type":3,"text":"自定义","text_color":"#778899","border_color":"#112233"}]}
        """#
        let resumed = try XCTUnwrap(decode(BiliWebCatalog.AutoplayEntry.self, resume).card?.feedRow)
        XCTAssertEqual(resumed.caption, "音乐")
        XCTAssertEqual(resumed.tag?.text, "继续观看")
        XCTAssertEqual(resumed.tag?.textColor, "#778899")
        XCTAssertEqual(resumed.tag?.borderColor, "#112233")
    }

    @MainActor func testRecommendationRowKeepsItsCategoryOrCollectionWhilePreviewIsUnavailable() throws {
        func card(type: Int, fields: String) throws -> VideoCardItem {
            let json = """
            {"card_type":\(type),"title":"推荐作品","card_id":81,"uploader":{"up_name":"作者"},
             "labels":[{"label_type":1,"text":"10万+播放"}],
             "auto_play":{"cid_list":[{"publish_date":"昨天","playurl_args":{"playurl_type":1,"object_id":81,"cid":13}}]},
             \(fields)}
            """
            return try XCTUnwrap(decode(BiliWebCatalog.AutoplayEntry.self, json).card)
        }

        let animal = try card(type: 1, fields: #""ugc_ext":{"list_subtitle":{"text":"动物"}},"subtitle":"其他文案""#)
        let collection = try card(type: 18, fields: #""serial_ext":{"list_subtitle":{"text":"合集 全18集"}},"ugc_ext":{"list_subtitle":{"text":"错用的分区"}}"#)
        let course = try card(type: 3, fields: #""subtitle":"课程共12节""#)
        let missing = try card(type: 1, fields: #""subtitle":"仅供其他位置展示","ugc_ext":{"list_subtitle":{"text":"  "}}"#)
        for (item, expected) in [(animal, "动物"), (collection, "合集 全18集"), (course, "课程共12节"), (missing, "")] {
            XCTAssertEqual(item.feedRow?.caption, expected)
            let waiting = FeedRow(item: item, selected: true, focused: true, playing: false)
            let resting = FeedRow(item: item, selected: false, focused: false, playing: false)
            XCTAssertEqual(waiting.visibleCaption, expected)
            XCTAssertEqual(waiting.accessibilityValue, expected)
            XCTAssertEqual(resting.visibleCaption, expected)
            if !expected.isEmpty {
                let plain = FeedRow(item: missing, selected: true, focused: true, playing: false)
                let rendered = try XCTUnwrap(ImageRenderer(content: waiting).uiImage?.pngData())
                XCTAssertNotEqual(rendered, try XCTUnwrap(ImageRenderer(content: plain).uiImage?.pngData()))
            }
            let previewing = FeedRow(item: item, selected: true, focused: true, playing: true)
            XCTAssertEqual(previewing.visibleCaption, "")
        }
        var otherShelf = animal
        otherShelf.feedRow = nil
        XCTAssertEqual(FeedRow(item: otherShelf, selected: false, focused: true, playing: false).visibleCaption, "昨天")
        XCTAssertEqual(FeedRow(item: missing, selected: true, focused: true, playing: false,
                               fallbackTag: "旅行").visibleCaption, "旅行")
        XCTAssertEqual(FeedRow(item: animal, selected: false, focused: false, playing: false,
                               fallbackTag: "旅行").visibleCaption, "动物")
    }

    @MainActor func testRecommendationRendersExpectedCaptionForEachFocusState() throws {
        func render(_ layout: Int, selected: Bool, focused: Bool, caption: String, label: Int? = nil) throws -> Data {
            var fields: [String: Any] = [
                "card_type": 1, "card_id": 83, "title": "今日音乐推荐",
                "hover_subtitle": caption, "show_sub_title_169": layout,
                "ugc_ext": ["list_subtitle": ["text": caption]]
            ]
            if let label {
                fields["labels"] = [["label_type": label, "text": "推荐"]]
            }
            let data = try JSONSerialization.data(withJSONObject: fields)
            let card = try XCTUnwrap(decode(BiliWebCatalog.AutoplayEntry.self, String(decoding: data, as: UTF8.self)).card)
            XCTAssertEqual(card.feedRow?.usesCompactTitle, layout == 1 || layout == 2)
            let renderer = ImageRenderer(content: FeedRow(item: card, selected: selected, focused: focused, playing: selected))
            renderer.scale = 1
            let image = try XCTUnwrap(renderer.cgImage)
            // Exclude the animated playing bars when comparing two independent renders.
            let text = try XCTUnwrap(image.cropping(to: CGRect(x: 345, y: 0, width: image.width - 345, height: image.height)))
            return try XCTUnwrap(UIImage(cgImage: text).pngData())
        }

        func captionChangesImage(_ layout: Int, selected: Bool, focused: Bool, label: Int? = nil) throws -> Bool {
            let short = try render(layout, selected: selected, focused: focused, caption: "音乐", label: label)
            let long = try render(layout, selected: selected, focused: focused, caption: "每周更新的音乐推荐", label: label)
            return short != long
        }

        for layout in [0, 3] {
            XCTAssertTrue(try captionChangesImage(layout, selected: false, focused: false))
            XCTAssertFalse(try captionChangesImage(layout, selected: true, focused: true))
            XCTAssertFalse(try captionChangesImage(layout, selected: true, focused: true, label: 9))
        }
        for layout in [1, 2] {
            XCTAssertFalse(try captionChangesImage(layout, selected: false, focused: false))
            XCTAssertFalse(try captionChangesImage(layout, selected: true, focused: true))
            XCTAssertTrue(try captionChangesImage(layout, selected: true, focused: true, label: 9))
            XCTAssertFalse(try captionChangesImage(layout, selected: true, focused: false, label: 9))
        }
    }

    func testMediaCardsWithoutPreviewKeepArtworkAndTheirPlayableDestination() throws {
        let source = #"{"card_type":1,"card_id":83,"title":"视频","horizontal_url":"//example.com/cover"}"#
        let post = try XCTUnwrap(decode(BiliWebCatalog.AutoplayEntry.self, source).card)
        XCTAssertEqual(post.coverURL, "https://example.com/cover")
        XCTAssertEqual(post.aid, 83)
        XCTAssertEqual(post.cid, 0)
        XCTAssertNil(VideoPlaybackSelection.fromCard(post))
        XCTAssertEqual(post.feedRow?.hasPreview, false)
        let series = try XCTUnwrap(decode(BiliWebCatalog.AutoplayEntry.self, source.replacingOccurrences(of: "type\":1", with: "type\":5")).card)
        XCTAssertEqual(series.seasonId, 83)
        XCTAssertNil(series.epId)
        let ad = source.replacingOccurrences(of: "type\":1", with: "type\":14")
        XCTAssertNil(try decode(BiliWebCatalog.AutoplayEntry.self, ad).card)
    }

    func testCollectionArtworkUsesOrderedLayoutsAndFallsBackForUnknownSizes() throws {
        for count in [3, 4, 8, 12] {
            let covers = (1...count).map { "//example.com/\($0).jpg" }
            let json = try JSONSerialization.data(withJSONObject: [
                "card_type": 2, "card_id": 10, "title": "合集", "horizontal_url": "//example.com/main",
                "ogv_collection": ["covers": covers]
            ])
            let card = try XCTUnwrap(decode(BiliWebCatalog.AutoplayEntry.self, String(decoding: json, as: UTF8.self)).card)
            let artwork = try XCTUnwrap(card.feedRow?.collectionCovers)
            let frames = FeedCollectionCover.frames(count: count)
            XCTAssertEqual(frames.count, artwork.count)
            if count == 3 {
                XCTAssertTrue(artwork.isEmpty)
                XCTAssertEqual(card.coverURL, "https://example.com/main")
            } else {
                XCTAssertEqual(artwork, covers.map { "https:" + $0 })
                XCTAssertEqual(Set(frames.map { $0.origin.y }).count, count == 4 ? 2 : 3)
            }
        }
    }

    func testFeedClipNavigationUsesEachObjectAndLeavesTerminalRecommendationForTheFeed() throws {
        let data = #"""
        {"card_type":1,"title":"精选","auto_play":{"cid_list":[{},
            {"page":2,"title":"原投稿","duration":86,"playurl_args":{"playurl_type":1,"object_id":83,"cid":92}},
            {"long_title":"另一投稿","duration":90,"playurl_args":{"playurl_type":1,"object_id":144,"cid":151}},
            {"title":"剧集","duration":45000,"need_login":1,"playurl_args":{"playurl_type":2,"object_id":182,"cid":193}},
            {"is_recommend":1,"playurl_args":{"playurl_type":1,"object_id":202,"cid":213}}]}}
        """#
        let row = try XCTUnwrap(decode(BiliWebCatalog.AutoplayEntry.self, data).card)
        let first = try XCTUnwrap(VideoPlaybackSelection.fromCard(row))
        XCTAssertNil(first.adjacentFeedClip(-1))
        XCTAssertEqual(first.webURL?.query, "p=2")
        let second = try XCTUnwrap(first.adjacentFeedClip(1))
        XCTAssertEqual(second.contentItem.aid, 144)
        XCTAssertEqual(second.title, "另一投稿")
        XCTAssertEqual(second.webURL?.path, "/video/av144")
        XCTAssertEqual(second.adjacentFeedClip(-1)?.page.cid, 92)
        let third = try XCTUnwrap(second.adjacentFeedClip(1))
        XCTAssertEqual(third.contentItem.epId, 182)
        XCTAssertEqual(third.contentItem.aid, 0)
        XCTAssertEqual(third.page.duration, 45)
        XCTAssertEqual(third.webURL?.lastPathComponent, "ep182")
        XCTAssertEqual(third.feedClip?.requiresLogin, true)
        XCTAssertNil(third.adjacentFeedClip(1))
        XCTAssertEqual(FeedPlaybackPosition(selection: third, time: .zero).forItem(row)?.selection.page.cid, 193)
        var explicit = second
        explicit.followsParts = true
        XCTAssertNil(explicit.adjacentFeedClip(1))
    }

    func testUploaderSpacePlaysOnlyTheFirstClipOfEachWork() throws {
        let payload = #"""
        {"card_type":1,"card_id":83,"title":"作品","auto_play":{"cid_list":[
            {"playurl_args":{"playurl_type":1,"object_id":83,"cid":92}},
            {"playurl_args":{"playurl_type":1,"object_id":144,"cid":151}}]}}
        """#
        let entry = try decode(BiliWebCatalog.AutoplayEntry.self, payload)
        let work = try XCTUnwrap(entry.uploaderSpaceCard)
        XCTAssertEqual(work.feedClips.map(\.page.cid), [92])
        XCTAssertEqual(entry.card?.feedClips.map(\.page.cid), [92, 151])

        let invalidFirst = payload.replacingOccurrences(of: #""cid":92"#, with: #""cid":0"#)
        let cover = try XCTUnwrap(decode(BiliWebCatalog.AutoplayEntry.self, invalidFirst).uploaderSpaceCard)
        XCTAssertEqual(cover.aid, 83)
        XCTAssertFalse(try XCTUnwrap(cover.feedRow).hasPreview)
    }

    func testUploaderSpaceStartsOnTheReturnedPageAndLoadsBothDirections() throws {
        let payload = #"""
        {"page":{"num":3,"page_num":4},"result":[
          {"card_type":1,"title":"第一条","auto_play":{"cid_list":[{"playurl_args":{"playurl_type":1,"object_id":20,"cid":4}},{"playurl_args":{"playurl_type":1,"object_id":31,"cid":5}}]}},
          {"card_type":1,"title":"目标作品","auto_play":{"cid_list":[{"playurl_args":{"playurl_type":1,"object_id":31,"cid":7}}]}}
        ]}
        """#
        let data = try decode(BiliWebCatalog.UploaderPage.self, payload)
        let works = try XCTUnwrap(data.result).compactMap(\.uploaderSpaceCard)
        XCTAssertEqual(data.work(matching: 31, in: works)?.title, "目标作品")
        XCTAssertNil(data.work(matching: 88, in: works))
        var pages = UploaderPageWindow()
        let total = try XCTUnwrap(data.page?.pageNum)
        pages.record(try XCTUnwrap(data.page?.num), totalPages: total)
        XCTAssertEqual(pages.adjacent(-1), 2)
        XCTAssertEqual(pages.adjacent(1), 4)
        pages.record(2, totalPages: total)
        XCTAssertEqual(pages.adjacent(-1), 1)
        pages.record(4, totalPages: total)
        XCTAssertNil(pages.adjacent(1))
        XCTAssertEqual(pages.adjacent(-1), 1)
        pages.record(1, totalPages: total)
        XCTAssertNil(pages.adjacent(-1))
    }

    func testUploaderSpaceResumesTheServersCollectionOnlyOnAnUnanchoredEntry() throws {
        let payload = #"""
        {"target_aid":31,"target_sid":6,"seasons":{"list":[{"id":6,"title":"合集"}]},"result":[
          {"card_type":1,"title":"新作品","auto_play":{"cid_list":[{"playurl_args":{"playurl_type":1,"object_id":20,"cid":4}}]}},
          {"card_type":1,"title":"上次看到","auto_play":{"cid_list":[{"playurl_args":{"playurl_type":1,"object_id":31,"cid":7}}]}}
        ]}
        """#
        let data = try decode(BiliWebCatalog.UploaderPage.self, payload)
        let works = try XCTUnwrap(data.result).compactMap(\.uploaderSpaceCard)
        let resume = data.initialSelection(collection: 0, startAid: nil, resumeHistory: true, works: works)
        XCTAssertEqual(resume.collection, 6)
        XCTAssertEqual(resume.workID, works.last?.id)
        let explicitWork = data.initialSelection(collection: 0, startAid: 20, resumeHistory: true, works: works)
        XCTAssertEqual(explicitWork.collection, 0)
        XCTAssertEqual(explicitWork.workID, works.first?.id)
        let explicitCollection = data.initialSelection(collection: 8, startAid: nil, resumeHistory: true, works: [])
        XCTAssertEqual(explicitCollection.collection, 8)
        XCTAssertNil(explicitCollection.workID)
        let reopenAll = data.initialSelection(collection: 0, startAid: nil, resumeHistory: false, works: works)
        XCTAssertEqual(reopenAll.collection, 0)
        XCTAssertNil(reopenAll.workID)
    }

    func testIncompleteFirstPreviewDoesNotHidePlayableSecondClip() throws {
        let entry = #"""
        {"card_type":1,"title":"视频","card_id":83,"auto_play":{"cid_list":[{},
          {"playurl_args":{"playurl_type":1,"object_id":83,"cid":92}}]}}
        """#
        let card = try XCTUnwrap(decode(BiliWebCatalog.AutoplayEntry.self, entry).card)
        XCTAssertEqual(card.cid, 92)
        XCTAssertEqual(card.feedRow?.hasPreview, true)
    }

    func testAutoplayEpisodeAndLiveCardHaveDifferentDestinations() throws {
        let entry = #"{"title":"本周番剧","auto_play":{"cid_list":[{"firsti":"https://example.com/frame.jpg","playurl_args":{"playurl_type":2,"object_id":12,"cid":14}}]}}"#
        let card = try XCTUnwrap(decode(BiliWebCatalog.AutoplayEntry.self, entry).card)
        XCTAssertEqual(card.epId, 12)
        XCTAssertEqual(card.aid, 0)
        XCTAssertEqual(card.coverURL, "https://example.com/frame.jpg")
        XCTAssertEqual(card.allowsFeedLike, false)
        let live = entry.replacingOccurrences(of: #""playurl_type":2"#, with: #""playurl_type":4"#)
        XCTAssertNil(try decode(BiliWebCatalog.AutoplayEntry.self, live).card)
    }

    func testFeedEpisodeCanStartWithoutWebDetailAndUsesSeasonForEpisodeList() throws {
        let entry = #"{"title":"西游记","jumps":[{"jump_type":3,"jump_id":33622}],"auto_play":{"cid_list":[{"duration":2933000,"playurl_args":{"playurl_type":2,"object_id":327108,"cid":209572854}}]}}"#
        let card = try XCTUnwrap(decode(BiliWebCatalog.AutoplayEntry.self, entry).card)
        XCTAssertEqual(card.seasonId, 33622)
        let selection = try XCTUnwrap(VideoPlaybackSelection.fromCard(card))
        XCTAssertEqual(selection.page.epId, 327108)
        XCTAssertEqual(selection.page.cid, 209572854)
        XCTAssertEqual(selection.page.duration, 2933)
    }

    func testMarkedPreviewFrameFallsBackToTheCardArtwork() throws {
        let entry = #"""
        {"title":"推荐","horizontal_url":"//example.com/wide.jpg","vertical_url":"//example.com/tall.jpg",
         "auto_play":{"cid_list":[{"firsti":"//example.com/frame.jpg","firsti_gau":"1",
         "playurl_args":{"playurl_type":1,"object_id":12,"cid":14}}]}}
        """#
        let card = try XCTUnwrap(decode(BiliWebCatalog.AutoplayEntry.self, entry).card)
        XCTAssertNil(card.previewFrameURL)
        XCTAssertNil(card.portraitBackdropURL)
        let blurred = entry.replacingOccurrences(of: #""firsti_gau":"1""#, with: #""firsti_gau":"//example.com/blur.jpg""#)
        let portrait = try XCTUnwrap(decode(BiliWebCatalog.AutoplayEntry.self, blurred).card)
        XCTAssertEqual(portrait.portraitBackdropURL?.absoluteString, "https://example.com/blur.jpg")
        XCTAssertNil(portrait.previewFrameURL)
        XCTAssertEqual(card.coverURL, "https://example.com/wide.jpg")
        let noWideCover = entry.replacingOccurrences(of: "//example.com/wide.jpg", with: "")
        XCTAssertEqual(try decode(BiliWebCatalog.AutoplayEntry.self, noWideCover).card?.coverURL,
                       "https://example.com/tall.jpg")
    }

    func testDashUsesReturnedQualityAndMatchedCompatibleAudio() throws {
        let json = """
        {"quality":16,"accept_quality":[64,32,16],"support_formats":[{"quality":16,"new_description":"360P 流畅"}],
         "dash":{"video":[
          {"id":16,"baseUrl":"https://example.com/hevc","mimeType":"video/mp4","codecs":"hev1.1.6.L120.90"},
          {"id":16,"base_url":"https://example.com/avc","mime_type":"video/mp4","codecs":"avc1.64001E",
           "audio_id":30216,"frame_rate":30,"SegmentBase":{"Initialization":"0-1126","indexRange":"1127-1638"}},
          {"id":64,"baseUrl":"https://example.com/unsupported","mimeType":"video/mp4","codecs":"av01.0.08M.08"}],
         "audio":[
          {"id":30232,"baseUrl":"https://example.com/unmatched","mimeType":"audio/mp4","codecs":"mp4a.40.2","bandwidth":126000},
          {"id":30216,"baseUrl":"https://example.com/audio","mimeType":"audio/mp4","codecs":"mp4a.40.2","bandwidth":50806}]}}
        """
        let result = try decode(TVPlayURLResponse.self, json)
        let pair = try XCTUnwrap(result.dash?.selection(quality: 64, supportedVideoCodecs: ["AVC1", "hev1"],
                                                        supportedAudioCodecs: ["mp4a"]))
        XCTAssertEqual(pair.video.id, 16)
        XCTAssertEqual(pair.video.preferredURL, "https://example.com/avc")
        XCTAssertEqual(pair.audio.id, 30216)
        XCTAssertEqual(pair.video.segmentBase?.initialization, "0-1126")
        XCTAssertEqual(pair.video.segmentBase?.indexRange, "1127-1638")
        XCTAssertEqual(result.supportFormats?.first?.newDescription, "360P 流畅")
    }

    func testDashPreservesQualityLimitAndSelectsClearAuthorizedAudio() throws {
        let json = """
        {"dash":{"video":[
          {"id":80,"baseUrl":"https://example.com/1080","mimeType":"video/mp4","codecs":"avc1.640029"},
          {"id":32,"baseUrl":"https://example.com/480","mimeType":"video/mp4","codecs":"avc1.64001e"},
          {"id":64,"baseUrl":"https://example.com/protected","mimeType":"video/mp4","codecs":"avc1.640029","widevine_pssh":"example"}],
         "audio":[{"id":1,"baseUrl":"http://example.com/insecure","mimeType":"audio/mp4","codecs":"mp4a.40.2"}],
         "dolby":{"audio":[{"id":30250,"base_url":"https://example.com/dolby","mime_type":"audio/mp4","codecs":"ec-3"}]}}}
        """
        let dash = try XCTUnwrap(decode(TVPlayURLResponse.self, json).dash)
        let pair = try XCTUnwrap(dash.selection(quality: 64, supportedVideoCodecs: ["avc1"],
                                               supportedAudioCodecs: ["mp4a", "ec-3"]))
        XCTAssertEqual(pair.video.id, 32)
        XCTAssertEqual(pair.audio.id, 30250)
        XCTAssertNil(dash.selection(quality: 64, supportedVideoCodecs: ["avc1"], supportedAudioCodecs: ["mp4a"]))
    }

    func testProtectedResponseNeverReachesPlayer() throws {
        for flag in [#""is_drm":true"#, #""is_drm":1"#, #""drm_tech_type":2"#] {
            let response = try decode(TVPlayURLResponse.self, "{\(flag),\"durl\":[{\"url\":\"https://example.com/protected\"}]}")
            XCTAssertThrowsError(try BiliWebCatalog.playableResponse(response)) { error in
                guard case BiliWebCatalog.CatalogError.protectedStream = error else {
                    return XCTFail("应识别受保护媒体")
                }
            }
        }
    }

    @MainActor func testAutoplayEntryDecodesChaseAndChannelJumpActions() throws {
        let json = """
        {"card_type":2,"card_id":100,"title":"测试番剧",
         "jumps":[
           {"jump_type":3,"jump_id":100,"jump_text":"看全集"},
           {"jump_type":15,"jump_id":100,"jump_text":"追番","jump_text_after":"已追番"},
           {"jump_type":2,"jump_id":7,"jump_text":"去番剧区"}
         ],
         "pgc_ext":{"user_status":{"follow":1}},
         "auto_play":{"cid_list":[{"title":"第1集","duration":1420000,"playurl_args":{"playurl_type":2,"object_id":200,"cid":300}}]}}
        """
        let entry = try decode(BiliWebCatalog.AutoplayEntry.self, json)
        let card = try XCTUnwrap(entry.card)
        XCTAssertEqual(card.feedRow?.seasonLink?.id, 100)
        XCTAssertEqual(card.feedRow?.chaseLink?.id, 100)
        XCTAssertEqual(card.feedRow?.chaseLink?.text, "追番")
        XCTAssertEqual(card.feedRow?.chaseLink?.followedText, "已追番")
        XCTAssertEqual(card.feedRow?.chaseLink?.isFollowed, true)
        XCTAssertNil(card.feedRow?.channelLink)

        let tagFirst = json.replacingOccurrences(of: #"{"jump_type":3,"jump_id":100,"jump_text":"看全集"}"#,
                                                 with: #"{"jump_type":2,"jump_id":8,"jump_text":"去频道"}"#)
        let tag = try XCTUnwrap(decode(BiliWebCatalog.AutoplayEntry.self, tagFirst).card)
        XCTAssertNil(tag.feedRow?.seasonLink)
        XCTAssertEqual(tag.feedRow?.channelLink?.id, 8)
        XCTAssertEqual(tag.feedRow?.channelLink?.text, "去频道")
        XCTAssertEqual(FeedActionBar.actions(for: tag, content: tag), [.channelLink, .chase])
    }

    func testWorkCardDisplaysServerTimeThenUsesClipMetadata() throws {
        let base = #"{"title":"作品","auto_play":{"cid_list":[{"duration":85,"publish_date":"前天","playurl_args":{"playurl_type":1,"object_id":8,"cid":9}}]}}"#
        func card(_ fields: String) throws -> VideoCardItem {
            let json = "{" + fields + String(base.dropFirst())
            return try XCTUnwrap(decode(BiliWebCatalog.AutoplayEntry.self, json).card)
        }
        XCTAssertEqual(try card(#""ugc_ext":{"list_subtitle":{"text":"2 天前"}},"subtitle2":"昨日","#).workCardTime, "2 天前")
        XCTAssertEqual(try card(#""ugc_ext":{"list_subtitle":{"text":" "}},"subtitle2":"11月26日","#).workCardTime, "11月26日")
        var local = try card("")
        XCTAssertEqual(local.workCardTime, "前天")
        local.publishedDateText = nil
        XCTAssertEqual(local.workCardTime, formatDuration(85))
        let missingTime = base.replacingOccurrences(of: #""duration":85,"publish_date":"前天","#, with: "")
        let empty = try XCTUnwrap(decode(BiliWebCatalog.AutoplayEntry.self, missingTime).card)
        XCTAssertEqual(empty.workCardTime, "")
    }

    func testUploaderSpaceLoadsRealWorksAndCollections() async throws {
        let allPage = try await BiliWebCatalog.uploaderPage(mid: 946974, number: 1, collection: 0)
        XCTAssertFalse((allPage.name ?? "").isEmpty)
        let allCards = (allPage.result ?? []).compactMap(\.card)
        XCTAssertEqual(allCards.count, 20)
        let firstCollection = try XCTUnwrap(allPage.collections.dropFirst().first)
        let artwork = try await firstCollection.artwork(mid: 946974)
        let imageURL = try XCTUnwrap(artwork)
        let (bytes, response) = try await URLSession.shared.data(from: imageURL)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertNotNil(UIImage(data: bytes)?.cgImage)
        let collectionPage = try await BiliWebCatalog.uploaderPage(mid: 946974, number: 1, collection: firstCollection.id)
        let collectionCards = (collectionPage.result ?? []).compactMap(\.card)
        XCTAssertFalse(collectionCards.isEmpty)
    }
}
