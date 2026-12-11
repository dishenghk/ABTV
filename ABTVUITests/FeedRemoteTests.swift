import CoreImage
import XCTest

@MainActor
final class FeedRemoteTests: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "com.abtv.appletv")
    private let remote = XCUIRemote.shared

    override func setUp() async throws {
        continueAfterFailure = false
        app.launch()
        XCTAssertTrue(app.buttons["browse.account"].waitForExistence(timeout: 12))
    }

    func testUpFromFirstRecommendationFocusesItsTabAndDownReturnsToVideo() throws {
        if app.buttons["login.qr"].exists { try dismissLoginAndFocusFeed() }
        let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.row.'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        XCTAssertTrue(first.hasFocus)
        let video = app.buttons[first.identifier]
        remote.press(.up)
        let tab = app.buttons["channel.推荐"]
        XCTAssertTrue(tab.wait(for: \.hasFocus, toEqual: true, timeout: 4), app.debugDescription)
        let screenshot = XCUIScreen.main.screenshot()
        let pill = try tabColor(in: screenshot, at: CGPoint(x: tab.frame.minX + 12, y: tab.frame.midY))
        for component in pill.prefix(3) { XCTAssertEqual(Int(component), 238, accuracy: 3) }
        XCTAssertEqual(tab.frame.height, 70, accuracy: 1)
        let shot = XCTAttachment(screenshot: screenshot)
        shot.name = "推荐标签焦点"
        shot.lifetime = .keepAlways
        add(shot)
        remote.press(.down)
        XCTAssertTrue(video.hasFocus)
        XCTAssertTrue(video.isSelected)
        let listScreenshot = XCUIScreen.main.screenshot()
        let listShot = XCTAttachment(screenshot: listScreenshot)
        listShot.name = "焦点回到视频"
        listShot.lifetime = .keepAlways
        add(listShot)
        let line = try tabColor(in: listScreenshot, at: CGPoint(x: tab.frame.midX, y: tab.frame.maxY - 4))
        XCTAssertEqual(Int(line[0]), 255, accuracy: 3)
        XCTAssertEqual(Int(line[1]), 90, accuracy: 6)
        XCTAssertEqual(Int(line[2]), 118, accuracy: 5)
    }

    func testRecommendationListExposesItsCategoryUnderTheTitle() throws {
        if app.buttons["login.qr"].exists { try dismissLoginAndFocusFeed() }
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.row.autoplay-'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20))
        for _ in 0..<15 {
            for row in rows.allElementsBoundByIndex {
                let frame = row.frame
                guard !frame.isEmpty, app.frame.contains(frame),
                      let caption = row.value as? String, !caption.isEmpty, caption != "正在播放" else { continue }
                XCTAssertFalse(row.label.isEmpty)
                XCTAssertNotEqual(caption, row.label)
                let screenshot = XCTAttachment(screenshot: row.screenshot())
                screenshot.name = "推荐卡片标题与副文 · " + caption
                screenshot.lifetime = .keepAlways
                add(screenshot)
                return
            }
            remote.press(.down)
        }
        throw XCTSkip("本轮推荐的可见卡片没有展示副文，确定性样本另有渲染回归")
    }

    private func tabColor(in screenshot: XCUIScreenshot, at point: CGPoint) throws -> [UInt8] {
        let image = try XCTUnwrap(screenshot.image.cgImage)
        let scale = CGFloat(image.width) / app.frame.width
        let x = floor(point.x * scale), y = CGFloat(image.height) - floor(point.y * scale) - 1
        var pixel = [UInt8](repeating: 0, count: 4)
        CIContext().render(CIImage(cgImage: image), toBitmap: &pixel, rowBytes: 4,
                           bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBA8,
                           colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return pixel
    }

    func testReturningFromAnotherTabRetainsRecommendationsAndSelectedRow() throws {
        if app.buttons["login.qr"].exists { try dismissLoginAndFocusFeed() }
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.row.'"))
        let second = rows.element(boundBy: 1)
        XCTAssertTrue(second.waitForExistence(timeout: 20))
        let saved = app.buttons[second.identifier]
        try focusOn(saved)
        let savedIdentifiers = rows.allElementsBoundByIndex.prefix(3).map(\.identifier)
        remote.press(.menu)
        let recommended = app.buttons["channel.推荐"]
        XCTAssertTrue(recommended.hasFocus)
        remote.press(.right)
        let nextTab = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'channel.' AND identifier != 'channel.推荐' AND hasFocus == true")).firstMatch
        XCTAssertTrue(nextTab.waitForExistence(timeout: 4))
        remote.press(.left)
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20))
        XCTAssertTrue(recommended.hasFocus)
        XCTAssertTrue(recommended.isSelected)
        remote.press(.down)
        XCTAssertTrue(saved.wait(for: \.hasFocus, toEqual: true, timeout: 4))
        XCTAssertEqual(Array(rows.allElementsBoundByIndex.prefix(3).map(\.identifier)), savedIdentifiers)
    }

    func testRemoteCentersTheFocusedRecommendationAndRetracesTheList() throws {
        if app.buttons["login.qr"].exists { try dismissLoginAndFocusFeed() }
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.row.'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20))
        let current = rows.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        var visited = [current.identifier]
        for _ in 0..<8 {
            remote.press(.down)
            XCTAssertTrue(current.exists)
            XCTAssertFalse(visited.contains(current.identifier))
            visited.append(current.identifier)
            XCTAssertTrue(current.isSelected)
        }
        let scale = app.frame.height / 1080
        let expectedMidpoint = (191 + 889.0 / 2 + 11) * scale
        let centered = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            abs(current.frame.midY - expectedMidpoint) < 3 * scale
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [centered], timeout: 4), .completed,
                       "焦点卡片中心位于 \(current.frame.midY)，预期 \(expectedMidpoint)")
        for id in visited.dropLast().reversed() {
            remote.press(.up)
            XCTAssertEqual(current.identifier, id)
        }
    }

    func testFollowingTabLoadsSeasonUpdates() throws {
        if app.buttons["login.qr"].exists { try dismissLoginAndFocusFeed() }
        let following = app.buttons["channel.在追"]
        XCTAssertTrue(following.waitForExistence(timeout: 12))
        try focusOn(following)
        let updates = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'video.autoplay-2-'"))
        XCTAssertTrue(updates.firstMatch.waitForExistence(timeout: 15), app.debugDescription)
    }

    func testPlayingSeriesCanOpenItsEpisodePicker() throws {
        if app.buttons["login.qr"].exists { try dismissLoginAndFocusFeed() }
        try focusOn(app.buttons["channel.在追"])
        let updates = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'video.autoplay-2-'"))
        XCTAssertTrue(updates.firstMatch.waitForExistence(timeout: 15))
        let identifiers = updates.allElementsBoundByIndex.prefix(3).map(\.identifier)
        for id in identifiers {
            try choose(app.buttons[id])
            let surface = app.descendants(matching: .any)["player." + String(id)].firstMatch
            guard surface.waitForExistence(timeout: 8) else { remote.press(.menu); continue }
            remote.press(.select)
            let picker = app.buttons["player.setting.episodes"]
            guard picker.waitForExistence(timeout: 6) else { remote.press(.menu); remote.press(.menu); continue }
            try choose(picker)
            let episodes = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'player.episode.'"))
            let current = episodes.matching(NSPredicate(format: "selected == true")).firstMatch
            XCTAssertTrue(current.wait(for: \.hasFocus, toEqual: true, timeout: 6))
            XCTAssertTrue(current.isSelected)
            assertEpisodePanelLayout(current: current)
            let firstGroup = app.buttons["player.episodeGroup.0"]
            let secondGroup = app.buttons["player.episodeGroup.1"]
            if secondGroup.exists, !secondGroup.isSelected {
                remote.press(.up)
                try focusOn(secondGroup)
                remote.press(.down)
                let focused = episodes.matching(NSPredicate(format: "hasFocus == true")).firstMatch
                XCTAssertTrue(focused.waitForExistence(timeout: 4))
                let twentyFirst = app.buttons[focused.identifier]
                remote.press(.left)
                XCTAssertTrue(firstGroup.wait(for: \.isSelected, toEqual: true, timeout: 4))
                XCTAssertTrue(focused.exists)
                remote.press(.right)
                XCTAssertTrue(twentyFirst.wait(for: \.hasFocus, toEqual: true, timeout: 4))
            }
            remote.press(.menu)
            XCTAssertTrue(picker.wait(for: \.hasFocus, toEqual: true, timeout: 4))
            return
        }
        throw XCTSkip("本轮在追没有可用来检查选集的可播放剧集")
    }

    func testKidsAndComicTabsKeepTheirLabelWhenFocused() throws {
        if app.buttons["login.qr"].exists { try dismissLoginAndFocusFeed() }
        let recommended = app.buttons["channel.推荐"]
        try focusOn(recommended)
        let names = ["少儿", "新少儿分区", "漫剧"]
        for name in names {
            let tab = app.buttons["channel." + name]
            guard tab.exists else { continue }
            XCTAssertEqual(tab.label, name)
            try focusOn(tab)
            XCTAssertTrue(tab.wait(for: \.isSelected, toEqual: true, timeout: 4))
            XCTAssertTrue(tab.hasFocus)
            XCTAssertEqual(tab.label, name)
        }
        try XCTSkipUnless(names.contains { app.buttons["channel." + $0].exists },
                          "本轮服务栏目未下发少儿或漫剧，状态和布局另有固定样本")
    }

    func testMenuFromRecommendationRowReturnsToItsTabBeforeSystemHome() throws {
        if app.buttons["login.qr"].exists { try dismissLoginAndFocusFeed() }
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.row.'"))
        let second = rows.element(boundBy: 1)
        XCTAssertTrue(second.waitForExistence(timeout: 15))
        remote.press(.down)
        XCTAssertTrue(second.wait(for: \.hasFocus, toEqual: true, timeout: 4))
        try assertMenuReturnsToTabThenSystemHome(app.buttons["channel.推荐"])
    }

    func testMenuFromMusicContentReturnsToItsTabBeforeSystemHome() throws {
        if app.buttons["login.qr"].exists { try dismissLoginAndFocusFeed() }
        try openChannelDirectory()
        try choose(app.buttons["directory.音乐"])
        let tab = app.buttons["channel.音乐"]
        XCTAssertTrue(tab.wait(for: \.hasFocus, toEqual: true, timeout: 6))
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'video.editorial-'"))
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 15))
        remote.press(.down)
        XCTAssertTrue(cards.matching(NSPredicate(format: "hasFocus == true")).firstMatch.waitForExistence(timeout: 4))
        try assertMenuReturnsToTabThenSystemHome(tab)
    }

    private func assertMenuReturnsToTabThenSystemHome(_ tab: XCUIElement) throws {
        remote.press(.menu)
        XCTAssertTrue(tab.wait(for: \.hasFocus, toEqual: true, timeout: 4))
        XCTAssertTrue(tab.isSelected)
        XCTAssertEqual(app.state, .runningForeground)
        remote.press(.menu)
        let home = XCUIApplication(bundleIdentifier: "com.apple.PineBoard")
        XCTAssertTrue(home.wait(for: .runningForeground, timeout: 8))
        let leftApp = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            self.app.state != .runningForeground
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [leftApp], timeout: 8), .completed)
    }

    func testSmartChannelReturnsToItsOriginalTagAction() throws {
        if app.buttons["login.qr"].exists { try dismissLoginAndFocusFeed() }
        let channel = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'home.channel.'")).firstMatch
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.row.' AND hasFocus == true")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        for _ in 0..<12 where !channel.exists { remote.press(.down) }
        try XCTSkipUnless(channel.exists, "本轮推荐没有智能频道入口")
        let original = app.buttons[row.identifier]
        let tag = String(channel.identifier.dropFirst("home.channel.".count))
        remote.press(.right)
        XCTAssertTrue(channel.hasFocus)
        remote.press(.select)
        XCTAssertTrue(app.buttons["space.collection." + tag].waitForExistence(timeout: 8))
        remote.press(.menu)
        XCTAssertTrue(channel.wait(for: \.hasFocus, toEqual: true, timeout: 6))
        remote.press(.left)
        XCTAssertTrue(original.hasFocus)
    }

    func testFirstRecommendationMovesToItsRightActionWhenAvailable() throws {
        if app.buttons["login.qr"].exists { try dismissLoginAndFocusFeed() }
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.row.'"))
        let row = rows.firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        XCTAssertTrue(row.hasFocus)
        let like = app.buttons["home.like"]
        let season = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'home.season.'")).firstMatch
        let uploader = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'home.uploader.'")).firstMatch
        let channel = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'home.channel.'")).firstMatch
        let chase = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'home.chase.'")).firstMatch
        let firstAction = [season, channel, chase, like, uploader].first { $0.exists }
        let hasAction = firstAction != nil
        remote.press(.right)
        if let firstAction {
            XCTAssertTrue(firstAction.hasFocus)
            remote.press(.left)
        }
        XCTAssertTrue(row.hasFocus)
        XCTAssertTrue(row.isSelected)
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = hasAction ? "右侧操作返回推荐" : "推荐右侧无操作"
        capture.lifetime = .keepAlways
        add(capture)
    }

    func testRecommendationSeasonActionOpensTheSeasonPlayerAndRestoresFocus() throws {
        if app.buttons["login.qr"].exists { try dismissLoginAndFocusFeed() }
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.row.'"))
        let current = rows.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertTrue(current.waitForExistence(timeout: 15))
        let season = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'home.season.'")).firstMatch
        for _ in 0..<12 {
            if season.exists { break }
            let previous = current.identifier
            remote.press(.down)
            if current.identifier == previous { break }
        }
        try XCTSkipUnless(season.exists, "本轮推荐没有带正片入口的卡片")
        let row = app.buttons[current.identifier]
        let id = String(season.identifier.dropFirst("home.season.".count))
        remote.press(.right)
        XCTAssertTrue(season.hasFocus)
        if app.buttons["home.like"].exists {
            remote.press(.right)
            XCTAssertTrue(app.buttons["home.like"].hasFocus)
            remote.press(.left)
            XCTAssertTrue(season.hasFocus)
        }
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "推荐正片入口焦点"
        shot.lifetime = .keepAlways
        add(shot)
        remote.press(.select)
        let surface = app.descendants(matching: .any)["player.video.season-" + id].firstMatch
        XCTAssertTrue(surface.waitForExistence(timeout: 25))
        XCTAssertTrue(surface.wait(for: \.hasFocus, toEqual: true, timeout: 4))
        remote.press(.select)
        let timeline = app.descendants(matching: .any)["player.timeline"].firstMatch
        XCTAssertTrue(timeline.waitForExistence(timeout: 5))
        let advances = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let value = timeline.value as? String else { return false }
            return value.split(separator: ":").compactMap { Int($0) }.contains { $0 > 0 }
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [advances], timeout: 6), .completed)
        remote.press(.menu)
        XCTAssertTrue(surface.wait(for: \.hasFocus, toEqual: true, timeout: 4))
        remote.press(.menu)
        XCTAssertTrue(season.wait(for: \.hasFocus, toEqual: true, timeout: 5))
        remote.press(.left)
        XCTAssertTrue(row.hasFocus)
        XCTAssertTrue(row.isSelected)
    }

    func testRecommendationOpensUploaderCollectionsAndReturnsToTheSameAction() throws {
        if app.buttons["login.qr"].exists { try dismissLoginAndFocusFeed() }
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.row.' AND hasFocus == true")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        let author = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'home.uploader.'")).firstMatch
        for _ in 0..<12 {
            if author.exists { break }
            let id = row.identifier
            remote.press(.down)
            if row.identifier == id { break }
        }
        try XCTSkipUnless(author.exists, "本轮推荐没有 UP 主空间入口")
        let original = app.buttons[row.identifier]
        for _ in 0..<3 where !author.hasFocus { remote.press(.right) }
        XCTAssertTrue(author.hasFocus)
        remote.press(.select)
        let videos = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'space.video.'"))
        XCTAssertTrue(videos.firstMatch.waitForExistence(timeout: 18))
        let current = videos.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertTrue(current.waitForExistence(timeout: 5))
        let groups = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'space.collection.'"))
        let nextGroup = groups.count > 1 ? app.buttons[groups.element(boundBy: 1).identifier] : nil
        var previousWork: XCUIElement?
        if nextGroup != nil, videos.count > 1 {
            let second = app.buttons[videos.element(boundBy: 1).identifier]
            remote.press(.down)
            XCTAssertTrue(second.wait(for: \.hasFocus, toEqual: true, timeout: 4))
            previousWork = second
        }
        remote.press(.left)
        XCTAssertTrue(app.buttons["space.collection.0"].wait(for: \.hasFocus, toEqual: true, timeout: 4))
        if let nextGroup {
            remote.press(.down)
            XCTAssertTrue(nextGroup.wait(for: \.hasFocus, toEqual: true, timeout: 4))
            XCTAssertTrue(app.buttons["space.collection.0"].isSelected)
            XCTAssertFalse(nextGroup.isSelected)
            XCTAssertTrue(videos.firstMatch.waitForExistence(timeout: 15))
        }
        remote.press(.right)
        XCTAssertTrue(current.waitForExistence(timeout: 5))
        if let nextGroup { XCTAssertTrue(nextGroup.isSelected) }
        let cardID = current.identifier
        let after = videos.count > 1 ? videos.element(boundBy: 1).identifier : cardID
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "UP主空间与作品列表"
        shot.lifetime = .keepAlways
        add(shot)
        remote.press(.select)
        let surface = app.descendants(matching: .any)["player.video." + String(cardID.dropFirst("space.video.".count))].firstMatch
        XCTAssertTrue(surface.waitForExistence(timeout: 25))
        if after != cardID {
            remote.press(.down)
            let nextSurface = app.descendants(matching: .any)["player.video." + String(after.dropFirst("space.video.".count))].firstMatch
            XCTAssertTrue(nextSurface.waitForExistence(timeout: 25))
        }
        remote.press(.menu)
        let card = app.buttons[after]
        XCTAssertTrue(card.wait(for: \.hasFocus, toEqual: true, timeout: 6))
        if let nextGroup, let previousWork {
            remote.press(.left)
            XCTAssertTrue(nextGroup.wait(for: \.hasFocus, toEqual: true, timeout: 4))
            remote.press(.up)
            XCTAssertTrue(app.buttons["space.collection.0"].wait(for: \.hasFocus, toEqual: true, timeout: 4))
            remote.press(.right)
            XCTAssertTrue(previousWork.wait(for: \.hasFocus, toEqual: true, timeout: 4))
        }
        remote.press(.menu)
        XCTAssertTrue(author.wait(for: \.hasFocus, toEqual: true, timeout: 6))
        for _ in 0..<3 where !original.hasFocus { remote.press(.left) }
        XCTAssertTrue(original.hasFocus)
    }

    func testPlayerLabFocusAndSelectionAreIndependent() throws {
        if app.buttons["login.qr"].exists { try dismissLoginAndFocusFeed() }
        try choose(app.buttons["browse.frequent"])
        try choose(app.buttons["播放实验室"])
        let auto = app.buttons["template.setting.speed.0"]
        let on = app.buttons["template.setting.speed.1"]
        let off = app.buttons["template.setting.speed.2"]
        XCTAssertTrue(auto.waitForExistence(timeout: 5))
        let original = try XCTUnwrap([auto, on, off].first { $0.isSelected })
        let target = original.identifier == auto.identifier ? on : auto
        try focusOn(target)
        XCTAssertTrue(original.isSelected)
        remote.press(.select)
        XCTAssertTrue(target.isSelected)
        let active = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertTrue(target.wait(for: \.hasFocus, toEqual: true, timeout: 2), active.exists ? active.debugDescription : "未找到焦点")
        let distance = [auto, on, off].firstIndex { $0.identifier == original.identifier }!
            - [auto, on, off].firstIndex { $0.identifier == target.identifier }!
        for _ in 0..<abs(distance) { remote.press(distance < 0 ? .left : .right) }
        XCTAssertTrue(original.wait(for: \.hasFocus, toEqual: true, timeout: 3), active.exists ? active.debugDescription : "未找到焦点")
        remote.press(.select)
        XCTAssertTrue(original.isSelected)
        remote.press(.menu)
        XCTAssertTrue(app.buttons["播放实验室"].waitForExistence(timeout: 5))
    }

    func testPrivacyLoadsServiceChoicesWithoutChangingThem() throws {
        if app.buttons["login.qr"].exists { try dismissLoginAndFocusFeed() }
        try choose(app.buttons["browse.frequent"])
        try choose(app.buttons["隐私设置"])
        let choices = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'template.setting.group.'"))
        XCTAssertTrue(choices.firstMatch.waitForExistence(timeout: 15))
        try focusOn(choices.firstMatch)
        XCTAssertTrue(app.buttons["template.setting.logoff"].exists)
        remote.press(.menu)
        XCTAssertTrue(app.buttons["隐私设置"].waitForExistence(timeout: 5))
    }

    func testSharePanelKeepsFocusAndReturnsToShare() throws {
        if app.buttons["login.qr"].exists { try dismissLoginAndFocusFeed() }
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.row.autoplay-1-'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20))
        try choose(rows.firstMatch)
        let surface = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'player.video.'")).firstMatch
        XCTAssertTrue(surface.waitForExistence(timeout: 25))
        remote.press(.select)
        let share = app.buttons["player.setting.share"]
        try choose(share)
        let qr = app.buttons["share.qr"]
        XCTAssertTrue(qr.waitForExistence(timeout: 20))
        if app.buttons["share.phone"].exists { remote.press(.down) }
        XCTAssertTrue(qr.hasFocus)
        remote.press(.right)
        XCTAssertTrue(qr.hasFocus)
        remote.press(.menu)
        XCTAssertTrue(share.waitForExistence(timeout: 5))
        XCTAssertTrue(share.hasFocus)
    }

    func testFavoritePickerOpensWithCardFocusAndReturnsToToolbar() throws {
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.row.'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20))
        let ugc = rows.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.row.autoplay-1-'")).firstMatch
        XCTAssertTrue(ugc.exists)
        try choose(ugc)
        let surface = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'player.video.'")).firstMatch
        XCTAssertTrue(surface.waitForExistence(timeout: 25))
        remote.press(.select)
        let favorite = app.buttons["player.setting.favorite"]
        try focusOn(favorite)
        let status = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value IN %@", ["未收藏", "已收藏"]), object: favorite)
        XCTAssertEqual(XCTWaiter.wait(for: [status], timeout: 8), .completed)
        try XCTSkipIf(favorite.isSelected, "当前视频已经收藏")
        remote.press(.select)
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'player.folder.'"))
        let first = cards.element(boundBy: 0)
        XCTAssertTrue(first.waitForExistence(timeout: 12))
        XCTAssertTrue(app.staticTexts["按OK键收藏"].exists)
        let focused = NSPredicate(format: "hasFocus == true")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: focused, object: first)], timeout: 4), .completed)
        let scale = app.frame.width / 1920
        XCTAssertEqual(first.frame.width, 283 * scale, accuracy: 2)
        XCTAssertEqual(first.frame.height, 152 * scale, accuracy: 2)
        XCTAssertEqual(first.frame.minX, (1920 - 939 + 27) * scale, accuracy: 2)
        if cards.count > 1 {
            let second = cards.element(boundBy: 1)
            XCTAssertEqual(second.frame.minX - first.frame.minX, 301 * scale, accuracy: 2)
            remote.press(.right)
            XCTAssertTrue(second.hasFocus)
            remote.press(.left)
            XCTAssertTrue(first.hasFocus)
        }
        if cards.count > 3 {
            remote.press(.down)
            XCTAssertTrue(cards.element(boundBy: 3).hasFocus)
        }
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "播放器收藏夹"
        shot.lifetime = .keepAlways
        add(shot)
        remote.press(.menu)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: focused, object: favorite)], timeout: 4), .completed)
    }

    private func isSinglePartVideoWithBrowsableCollection(aid: String) throws -> Bool {
        func payload(_ path: String, query: [String: String]) throws -> [String: Any] {
            var url = URLComponents(string: "https://api.bilibili.com" + path)!
            url.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
            let data = try Data(contentsOf: XCTUnwrap(url.url))
            let envelope = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            return envelope?["data"] as? [String: Any] ?? [:]
        }
        let view = try payload("/x/web-interface/view", query: ["aid": aid])
        guard (view["pages"] as? [[String: Any]])?.count == 1 else { return false }
        guard let owner = view["owner"] as? [String: Any], let mid = owner["mid"] as? NSNumber else { return false }
        let space = try payload("/x/tv/index/space", query: ["mid": mid.stringValue, "ps": "1", "pn": "1", "fourk": "1"])
        let seasons = space["seasons"] as? [String: Any]
        guard let first = (seasons?["list"] as? [[String: Any]])?.first,
              let album = first["id"] as? NSNumber, album.int64Value > 0 else { return false }
        let works = try payload("/x/tv/index/space", query: ["mid": mid.stringValue, "ps": "1", "pn": "1",
                                                              "fourk": "1", "season_id": album.stringValue])
        return (works["result"] as? [[String: Any]])?.isEmpty == false
    }

    func testPlayerTitleAndModulesWithRemote() throws {
        if app.buttons["login.qr"].exists { try dismissLoginAndFocusFeed() }
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.row.autoplay-1-'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20))
        // The live recommendation feed may start with an uploader who has no collections.
        try focusOn(rows.firstMatch)
        var hasCollections = false
        for _ in 0..<20 {
            let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.row.' AND hasFocus == YES")).firstMatch
            if row.exists, row.identifier.hasPrefix("feed.row.autoplay-1-"),
               let aid = row.identifier.split(separator: "-").dropFirst(2).first,
               try isSinglePartVideoWithBrowsableCollection(aid: String(aid)) {
                hasCollections = true
                break
            }
            remote.press(.down)
        }
        XCTAssertTrue(hasCollections, "测试需要一条作者有合集的普通投稿")
        remote.press(.select)
        let surface = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'player.video.'")).firstMatch
        XCTAssertTrue(surface.waitForExistence(timeout: 25))
        remote.press(.select)
        let title = app.staticTexts["player.header.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.frame.minX, 90, accuracy: 3)
        XCTAssertEqual(title.frame.minY, 54, accuracy: 3)
        XCTAssertTrue(app.staticTexts["player.header.views"].waitForExistence(timeout: 8))
        let timeline = app.descendants(matching: .any)["player.timeline"].firstMatch
        try focusOn(timeline)
        let toggle = app.buttons["player.control.play"]
        XCTAssertTrue(toggle.wait(for: \.label, toEqual: "暂停", timeout: 5))
        remote.press(.select)
        XCTAssertTrue(toggle.wait(for: \.label, toEqual: "播放", timeout: 4))
        XCTAssertTrue(timeline.hasFocus)
        remote.press(.select)
        XCTAssertTrue(toggle.wait(for: \.label, toEqual: "暂停", timeout: 4))
        remote.press(.right)
        let seekPreview = app.descendants(matching: .any)["player.seek.preview"].firstMatch
        if seekPreview.exists { XCTAssertTrue(seekPreview.waitForNonExistence(timeout: 5)) }
        XCTAssertEqual(toggle.label, "暂停")
        let quality = app.buttons["player.setting.quality"], speed = app.buttons["player.setting.speed"]
        let settings = app.buttons["player.setting.root"]
        XCTAssertTrue(quality.waitForExistence(timeout: 7))
        XCTAssertGreaterThan(quality.frame.minY, timeline.frame.midY)
        XCTAssertEqual(quality.frame.midY, speed.frame.midY, accuracy: 3)
        XCTAssertEqual(quality.frame.midY, settings.frame.midY, accuracy: 3)
        remote.press(.down)
        XCTAssertTrue(quality.wait(for: \.hasFocus, toEqual: true, timeout: 4))
        remote.press(.right)
        XCTAssertTrue(speed.hasFocus)
        remote.press(.select)
        remote.press(.menu)
        XCTAssertTrue(speed.wait(for: \.hasFocus, toEqual: true, timeout: 4))
        let works = app.staticTexts["player.module.Ta的作品"]
        XCTAssertFalse(works.exists)
        XCTAssertFalse(app.staticTexts["player.nextModule.Ta的合集"].exists)
        XCTAssertFalse(app.buttons["player.uploader"].exists)
        XCTAssertFalse(app.buttons["player.follow"].exists)
        XCTAssertFalse(app.buttons["player.control.previous"].exists)
        XCTAssertFalse(app.buttons["player.control.next"].exists)
        XCTAssertFalse(app.buttons["player.control.restart"].exists)
        XCTAssertFalse(app.buttons["player.setting.works"].exists)
        XCTAssertTrue(toggle.exists)
        XCTAssertEqual(toggle.frame.midY, timeline.frame.midY, accuracy: 3)
        let controlsShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        controlsShot.name = "播放页标题和三项操作"; controlsShot.lifetime = .keepAlways; add(controlsShot)
        remote.press(.down)
        let selected = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'player.drawer.' AND hasFocus == YES")).firstMatch
        XCTAssertTrue(selected.waitForExistence(timeout: 4))
        XCTAssertTrue(works.waitForExistence(timeout: 4))
        let orderButton = app.buttons["player.drawerOrder"]
        if orderButton.exists {
            let orderBefore = orderButton.label
            XCTAssertLessThan(orderButton.frame.maxX, works.frame.minX)
            remote.press(.up)
            XCTAssertTrue(orderButton.wait(for: \.hasFocus, toEqual: true, timeout: 4))
            remote.press(.select)
            let choices = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'player.drawerOrderChoice.'"))
            XCTAssertTrue(choices.firstMatch.waitForExistence(timeout: 4))
            if choices.count > 1 {
                let newOption = choices.allElementsBoundByIndex.first { $0.label != orderBefore }
                if let newOption {
                    let newLabel = newOption.label
                    try choose(newOption)
                    XCTAssertTrue(orderButton.wait(for: \.label, toEqual: newLabel, timeout: 4))
                    XCTAssertTrue(selected.waitForExistence(timeout: 4))
                }
            } else {
                remote.press(.menu)
                remote.press(.down)
            }
        }
        let original = selected.identifier
        let workCards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'player.drawer.'")).allElementsBoundByIndex
        remote.press(workCards.last?.identifier == original && workCards.count > 1 ? .left : .right)
        XCTAssertTrue(selected.exists)
        XCTAssertNotEqual(selected.identifier, original)
        let openedID = selected.identifier
        let headings = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH 'player.module.'"))
        func checkExclusiveModule() {
            XCTAssertEqual(headings.count, 1)
            XCTAssertFalse(timeline.exists)
            XCTAssertFalse(quality.exists)
            XCTAssertFalse(speed.exists)
            XCTAssertFalse(settings.exists)
            XCTAssertFalse(toggle.exists)
            XCTAssertFalse(title.exists)
        }
        checkExclusiveModule()
        let nextCollection = app.staticTexts["player.nextModule.Ta的合集"]
        XCTAssertTrue(nextCollection.exists)
        XCTAssertGreaterThan(nextCollection.frame.minY, app.frame.maxY - 45)
        XCTAssertLessThan(nextCollection.frame.minY, app.frame.maxY)
        remote.press(.down)
        XCTAssertTrue(selected.waitForExistence(timeout: 4))
        XCTAssertNotEqual(selected.identifier, openedID)
        checkExclusiveModule()
        XCTAssertTrue(app.staticTexts["player.module.Ta的合集"].exists)
        XCTAssertTrue(app.staticTexts["player.nextModule.相关推荐"].exists)
        XCTAssertFalse(works.exists)
        let card = app.buttons[selected.identifier]
        let loaded = NSPredicate { _, _ in
            guard let cgImage = card.screenshot().image.cgImage else { return false }
            let image = CIImage(cgImage: cgImage)
            let interior = CGRect(x: image.extent.width * 0.12, y: image.extent.height * 0.45,
                                  width: image.extent.width * 0.76, height: image.extent.height * 0.40)
            let range = image.applyingFilter("CIAreaMinMax", parameters: ["inputExtent": CIVector(cgRect: interior)])
            var pixels = [UInt8](repeating: 0, count: 8)
            CIContext().render(range, toBitmap: &pixels, rowBytes: 8,
                               bounds: CGRect(x: 0, y: 0, width: 2, height: 1), format: .RGBA8,
                               colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            return (0..<3).contains { Int(pixels[$0 + 4]) - Int(pixels[$0]) > 32 }
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: loaded, object: nil)], timeout: 10), .completed)
        let collectionShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        collectionShot.name = "播放页合集封面"
        collectionShot.lifetime = .keepAlways
        add(collectionShot)
        let second = selected.identifier
        if second.contains(".serial-") {
            XCTAssertTrue((card.value as? String)?.contains("更新") == true)
            remote.press(.select)
            let child = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'player.video.'")).firstMatch
            XCTAssertTrue(child.wait(for: \.hasFocus, toEqual: true, timeout: 18))
        } else {
            let collectionID = try XCTUnwrap(second.components(separatedBy: ".collection-").last)
            remote.press(.select)
            try verifyUploaderCollectionFocus(collectionID)
        }
        remote.press(.menu)
        XCTAssertTrue(app.buttons[second].wait(for: \.hasFocus, toEqual: true, timeout: 6))
        remote.press(.down)
        XCTAssertTrue(selected.waitForExistence(timeout: 4))
        XCTAssertNotEqual(selected.identifier, second)
        checkExclusiveModule()
        XCTAssertTrue(app.staticTexts["player.module.相关推荐"].exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH 'player.nextModule.'")).firstMatch.exists)
        let relatedShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        relatedShot.name = "播放页相关推荐"; relatedShot.lifetime = .keepAlways; add(relatedShot)
        remote.press(.up)
        XCTAssertTrue(app.buttons[second].wait(for: \.hasFocus, toEqual: true, timeout: 4))
        checkExclusiveModule()
        remote.press(.up)
        XCTAssertTrue(app.buttons[openedID].wait(for: \.hasFocus, toEqual: true, timeout: 4))
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "播放页平铺作品列表"; shot.lifetime = .keepAlways; add(shot)
        remote.press(.select)
        let videoKey = String(openedID.split(separator: ".", maxSplits: 3).last ?? "")
        let nested = app.descendants(matching: .any)["player.video." + videoKey].firstMatch
        XCTAssertTrue(nested.waitForExistence(timeout: 20))
        remote.press(.menu)
        XCTAssertTrue(app.buttons[openedID].wait(for: \.hasFocus, toEqual: true, timeout: 6))
        remote.press(.menu)
        XCTAssertTrue(speed.wait(for: \.hasFocus, toEqual: true, timeout: 4))
        XCTAssertFalse(works.exists)
        remote.press(.down)
        XCTAssertTrue(app.buttons[openedID].wait(for: \.hasFocus, toEqual: true, timeout: 4))
        XCTAssertTrue(works.exists)
        remote.press(.up)
        if orderButton.exists, orderButton.hasFocus { remote.press(.up) }
        XCTAssertTrue(speed.wait(for: \.hasFocus, toEqual: true, timeout: 4))
        XCTAssertFalse(works.exists)
        remote.press(.right)
        XCTAssertTrue(settings.wait(for: \.hasFocus, toEqual: true, timeout: 4))
        remote.press(.down)
        XCTAssertTrue(works.waitForExistence(timeout: 4))
        remote.press(.up)
        if orderButton.exists, orderButton.hasFocus { remote.press(.up) }
        XCTAssertTrue(settings.wait(for: \.hasFocus, toEqual: true, timeout: 4))
        remote.press(.up)
        XCTAssertTrue(timeline.wait(for: \.hasFocus, toEqual: true, timeout: 4))
        remote.press(.down)
        XCTAssertTrue(quality.wait(for: \.hasFocus, toEqual: true, timeout: 4))
    }

    private func verifyUploaderCollectionFocus(_ collectionID: String) throws {
        func focusedWork(excluding identifier: String = "") -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'space.video.' AND identifier != %@ AND hasFocus == YES", identifier)).firstMatch
        }
        let activeCollection = app.buttons["space.collection." + collectionID]
        let all = app.buttons["space.collection.0"]
        let firstAlbumWork = focusedWork()
        XCTAssertTrue(firstAlbumWork.waitForExistence(timeout: 15))
        let original = app.buttons[firstAlbumWork.identifier]
        remote.press(.left)
        XCTAssertTrue(activeCollection.wait(for: \.hasFocus, toEqual: true, timeout: 4))
        try focusOn(all)
        remote.press(.right)
        let firstAllWork = focusedWork()
        XCTAssertTrue(firstAllWork.waitForExistence(timeout: 15))
        XCTAssertTrue(all.isSelected)
        let firstWork = firstAllWork.identifier
        remote.press(.down)
        XCTAssertTrue(focusedWork(excluding: firstWork).waitForExistence(timeout: 5))
        let work = app.buttons[focusedWork().identifier]
        XCTAssertNotEqual(work.identifier, firstWork)
        XCTAssertTrue(work.hasFocus)
        remote.press(.left)
        XCTAssertTrue(all.wait(for: \.hasFocus, toEqual: true, timeout: 4))
        try focusOn(activeCollection)
        remote.press(.right)
        XCTAssertTrue(original.wait(for: \.hasFocus, toEqual: true, timeout: 10))
        remote.press(.left)
        XCTAssertTrue(activeCollection.wait(for: \.hasFocus, toEqual: true, timeout: 4))
        try focusOn(all)
        XCTAssertTrue(activeCollection.isSelected)
        remote.press(.right)
        XCTAssertTrue(work.wait(for: \.hasFocus, toEqual: true, timeout: 10),
                      "全部内容首条 \(firstWork)，目标 \(work.identifier)，实际焦点 \(focusedWork().identifier)")
        XCTAssertTrue(all.isSelected)
    }

    func testMoreWorksScrollsAlongTheBottomAndRestoresFocus() throws {
        if app.buttons["login.qr"].exists { try dismissLoginAndFocusFeed() }
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.row.' AND hasFocus == true")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        for _ in 0..<12 {
            if row.identifier.hasPrefix("feed.row.autoplay-1-") { break }
            remote.press(.down)
        }
        XCTAssertTrue(row.identifier.hasPrefix("feed.row.autoplay-1-"))
        remote.press(.select)
        let surface = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'player.video.'")).firstMatch
        XCTAssertTrue(surface.wait(for: \.hasFocus, toEqual: true, timeout: 25))
        remote.press(.select)
        let works = app.buttons["player.setting.speed"]
        try focusOn(works)
        XCTAssertFalse(app.staticTexts["player.module.Ta的作品"].exists)
        remote.press(.down)
        let selected = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'player.drawer.' AND hasFocus == true")).firstMatch
        XCTAssertTrue(selected.waitForExistence(timeout: 15))
        let first = selected.identifier
        XCTAssertGreaterThan(selected.frame.minY, app.frame.midY)
        let y = selected.frame.midY
        remote.press(.right)
        let next = selected.identifier
        XCTAssertNotEqual(first, next)
        XCTAssertEqual(selected.frame.midY, y, accuracy: 4)
        XCTAssertFalse((selected.value as? String ?? "").isEmpty)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "更多作品底部横排"
        shot.lifetime = .keepAlways
        add(shot)
        let secondX = selected.frame.midX
        var visited = [next]
        for _ in 0..<6 {
            remote.press(.right)
            let id = selected.identifier
            if id == visited.last { break }
            XCTAssertEqual(selected.frame.midY, y, accuracy: 4)
            visited.append(id)
        }
        if visited.count > 5 {
            let second = app.buttons[next]
            XCTAssertTrue(!second.exists || second.frame.midX < secondX - 100)
        }
        for id in visited.dropLast().reversed() {
            remote.press(.left)
            XCTAssertEqual(selected.identifier, id)
        }
        remote.press(.left)
        XCTAssertEqual(selected.identifier, first)
        remote.press(.right)
        remote.press(.select)
        let video = app.descendants(matching: .any)["player.video." + String(next.split(separator: ".", maxSplits: 3).last ?? "")].firstMatch
        XCTAssertTrue(video.wait(for: \.hasFocus, toEqual: true, timeout: 25))
        remote.press(.menu)
        XCTAssertTrue(app.buttons[next].wait(for: \.hasFocus, toEqual: true, timeout: 6))
        remote.press(.menu)
        XCTAssertTrue(works.wait(for: \.hasFocus, toEqual: true, timeout: 6))
    }

    func testPlayerSettingsUsingRemote() throws {
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.row.'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20))
        let focused = rows.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        for _ in 0..<15 {
            if focused.exists {
                let row = app.buttons[focused.identifier]
                let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in (row.value as? String) == "正在播放" }, object: nil)
                if XCTWaiter.wait(for: [ready], timeout: 9) == .completed {
                    remote.press(.select)
                    let surface = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'player.video.'")).firstMatch
                    XCTAssertTrue(surface.waitForExistence(timeout: 8))
                    XCTAssertTrue(surface.wait(for: \.hasFocus, toEqual: true, timeout: 8))
                    remote.press(.select)
                    let settings = app.buttons["player.setting.root"]
                    try choose(app.buttons["player.setting.feedback"])
                    let firstReason = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feedback.reason.'")).firstMatch
                    XCTAssertTrue(firstReason.waitForExistence(timeout: 10))
                    let feedbackShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                    feedbackShot.name = "不感兴趣反馈选项"
                    feedbackShot.lifetime = .keepAlways
                    add(feedbackShot)
                    remote.press(.menu)
                    XCTAssertTrue(app.buttons["player.setting.feedback"].hasFocus)
                    let favorite = app.buttons["player.setting.favorite"]
                    if favorite.exists, favorite.value as? String == "未收藏" {
                        try choose(favorite)
                        let folder = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'player.folder.'")).firstMatch
                        XCTAssertTrue(folder.waitForExistence(timeout: 8))
                        remote.press(.menu)
                        XCTAssertTrue(favorite.hasFocus)
                    }
                    try focusOn(settings)
                    remote.press(.select, forDuration: 1.3)
                    XCTAssertTrue(settings.hasFocus)
                    remote.press(.select)
                    let speed = app.buttons["player.option.7"]
                    try choose(speed)
                    let alternative = app.buttons["player.option.125"]
                    try choose(alternative)
                    try choose(speed)
                    XCTAssertTrue(alternative.isSelected)
                    let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                    attachment.name = "倍速选中与焦点"
                    attachment.lifetime = .keepAlways
                    add(attachment)
                    try choose(app.buttons["player.option.100"])
                    let quality = app.buttons["player.option.8"]
                    try choose(quality)
                    let choices = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'player.option.'"))
                    XCTAssertTrue(choices.firstMatch.waitForExistence(timeout: 6))
                    XCTAssertGreaterThan(choices.count, 0)
                    remote.press(.menu)
                    XCTAssertTrue(quality.waitForExistence(timeout: 4))
                    try choose(app.buttons["player.option.25"])
                    try choose(app.buttons["player.option.2503"])
                    try choose(app.buttons["player.option.25"])
                    XCTAssertTrue(app.buttons["player.option.2503"].isSelected)
                    try choose(app.buttons["player.option.2501"])
                    try choose(app.buttons["player.option.9"])
                    let loudness = app.buttons["player.option.910"]
                    if loudness.exists {
                        let previous = loudness.isSelected
                        try choose(loudness)
                        XCTAssertEqual(loudness.isSelected, !previous)
                        remote.press(.select)
                        XCTAssertEqual(loudness.isSelected, previous)
                        remote.press(.up)
                    }
                    let mirror = app.buttons["player.option.908"]
                    let original = mirror.isSelected
                    try choose(mirror)
                    XCTAssertEqual(mirror.isSelected, !original)
                    try choose(mirror)
                    remote.press(.up)
                    let help = app.buttons["player.option.903"]
                    XCTAssertTrue(help.hasFocus)
                    remote.press(.select)
                    let playHelp = app.buttons["help.tab.qa_play"]
                    XCTAssertTrue(playHelp.waitForExistence(timeout: 10))
                    try choose(playHelp)
                    let question = app.buttons["help.question.0"]
                    try choose(question)
                    let helpShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                    helpShot.name = "播放问题展开"
                    helpShot.lifetime = .keepAlways
                    add(helpShot)
                    remote.press(.menu)
                    XCTAssertTrue(question.waitForExistence(timeout: 4))
                    remote.press(.menu)
                    XCTAssertTrue(help.waitForExistence(timeout: 4))
                    XCTAssertTrue(help.hasFocus, app.debugDescription)
                    remote.press(.up)
                    let info = app.buttons["player.option.902"]
                    XCTAssertTrue(info.hasFocus)
                    remote.press(.select)
                    XCTAssertTrue(app.buttons["player.info.back"].waitForExistence(timeout: 4))
                    remote.press(.menu)
                    XCTAssertTrue(app.buttons["player.option.902"].waitForExistence(timeout: 4))
                    remote.press(.menu)
                    XCTAssertTrue(speed.waitForExistence(timeout: 4))
                    remote.press(.menu)
                    XCTAssertTrue(settings.waitForExistence(timeout: 4))
                    remote.press(.menu)
                    XCTAssertTrue(surface.waitForExistence(timeout: 4))
                    remote.press(.menu)
                    XCTAssertTrue(row.waitForExistence(timeout: 4))
                    XCTAssertTrue(row.hasFocus)
                    return
                }
            }
            remote.press(.down)
        }
        XCTFail("本轮没有取得可播放的样本")
    }

    func testVideoSearchSortReloadsOnRemoteFocus() throws {
        if app.buttons["login.qr"].exists { remote.press(.menu) }
        try choose(app.buttons["browse.search"])
        for letter in "PYTHON" { try choose(app.buttons["search.key." + String(letter)]) }
        try choose(app.buttons["search.word.PYTHON"])
        let videos = app.buttons["results.tab.tv_ugc"]
        XCTAssertTrue(videos.waitForExistence(timeout: 15))
        let latest = app.buttons["results.order.pubtime"]
        XCTAssertFalse(latest.exists)
        try choose(videos)
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'video.'"))
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 15))
        let defaultFirst = cards.firstMatch.identifier
        try focusOn(latest)
        XCTAssertTrue(latest.wait(for: \.isSelected, toEqual: true, timeout: 5))
        let differentResult = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            cards.firstMatch.exists && cards.firstMatch.identifier != defaultFirst
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [differentResult], timeout: 15), .completed)
        XCTAssertTrue(latest.hasFocus)
        let mostPlayed = app.buttons["results.order.view"]
        remote.press(.right)
        XCTAssertTrue(mostPlayed.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 15))
        try focusOn(app.buttons["results.order.default"])
        XCTAssertTrue(app.buttons[defaultFirst].waitForExistence(timeout: 15))
    }

    func testSearchSelectsAndPlaysAnotherPart() throws {
        if app.buttons["login.qr"].exists { remote.press(.menu) }
        try choose(app.buttons["browse.search"])
        for letter in "PYTHON" { try choose(app.buttons["search.key." + String(letter)]) }
        try choose(app.buttons["search.word.PYTHON"])
        let course = app.buttons["video.av976148468"]
        try XCTSkipUnless(course.waitForExistence(timeout: 10), "搜索结果暂未返回固定多 P 样本")
        try choose(course)
        let surface = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'player.video.'")).firstMatch
        XCTAssertTrue(surface.wait(for: \.hasFocus, toEqual: true, timeout: 20))
        let episodes = app.buttons["player.setting.episodes"]
        remote.press(.select)
        XCTAssertTrue(episodes.waitForExistence(timeout: 7))
        let pause = app.buttons["player.control.play"]
        let timeline = app.descendants(matching: .any)["player.timeline"].firstMatch
        try focusOn(timeline)
        remote.press(.playPause)
        XCTAssertTrue(pause.wait(for: \.label, toEqual: "播放", timeout: 4))
        func timelineSeconds() -> Int? {
            guard let text = timeline.value as? String else { return nil }
            let parts = text.split(separator: ":").compactMap { Int($0) }
            guard parts.count >= 2 else { return nil }
            return parts.reduce(0) { $0 * 60 + $1 }
        }
        let before = try XCTUnwrap(timelineSeconds())
        remote.press(.right)
        let moved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let after = timelineSeconds() else { return false }
            return (3...10).contains(after - before)
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 5), .completed)
        XCTAssertTrue(timeline.hasFocus)
        let firstJump = try XCTUnwrap(timelineSeconds())
        let step = firstJump - before
        remote.press(.right, forDuration: 2.3)
        let heldTarget = try XCTUnwrap(timelineSeconds())
        XCTAssertGreaterThan(heldTarget, firstJump + 10)
        let preview = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        preview.name = "长按快进进度预览"
        preview.lifetime = .keepAlways
        add(preview)
        Thread.sleep(forTimeInterval: 3.3)
        XCTAssertEqual(timelineSeconds(), heldTarget)
        XCTAssertTrue(timeline.hasFocus, "实际焦点：\(app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch.identifier)")
        // A physical press released before the hold threshold still makes exactly one short jump.
        remote.press(.left, forDuration: 0.3)
        XCTAssertEqual(timelineSeconds(), heldTarget - step)
        XCTAssertTrue(timeline.hasFocus)
        remote.press(.menu)
        XCTAssertTrue(surface.hasFocus)
        remote.press(.left, forDuration: 1.4)
        let marker = app.descendants(matching: .any)["player.seek.preview"].firstMatch
        if marker.exists { XCTAssertTrue(marker.waitForNonExistence(timeout: 5)) }
        remote.press(.playPause)
        if !timeline.exists { remote.press(.select) }
        XCTAssertTrue(timeline.waitForExistence(timeout: 6))
        XCTAssertFalse(marker.exists)
        XCTAssertLessThan(try XCTUnwrap(timelineSeconds()), heldTarget - step)
        XCTAssertTrue(pause.wait(for: \.label, toEqual: "暂停", timeout: 4))
        // Leave the initial part paused at a position eligible for the ten-second resume rule.
        remote.press(.playPause)
        XCTAssertTrue(pause.wait(for: \.label, toEqual: "播放", timeout: 4))
        try focusOn(timeline)
        for _ in 0..<(10 / step + 1) { remote.press(.right) }
        let resumePosition = try XCTUnwrap(timelineSeconds())
        XCTAssertGreaterThanOrEqual(resumePosition, 10)
        try focusOn(timeline)
        try choose(episodes)
        let choices = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'player.episode.'"))
        XCTAssertTrue(choices.element(boundBy: 1).waitForExistence(timeout: 4))
        let targetIndex = choices.firstMatch.isSelected ? 1 : 0
        let otherTitle = choices.element(boundBy: 1 - targetIndex).label
        let target = choices.element(boundBy: targetIndex)
        let id = target.identifier
        let title = target.label
        try choose(target)
        XCTAssertTrue(surface.waitForExistence(timeout: 25))
        XCTAssertEqual(surface.label, title)
        remote.press(.select)
        try choose(episodes)
        let current = app.buttons[id]
        XCTAssertTrue(current.isSelected)
        XCTAssertTrue(current.hasFocus)
        assertEpisodePanelLayout(current: current)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "搜索视频切换分集"
        shot.lifetime = .keepAlways
        add(shot)
        remote.press(.menu)
        XCTAssertTrue(episodes.hasFocus)
        remote.press(.menu)
        XCTAssertTrue(surface.hasFocus)
        func waitForPlayingPart(_ title: String) {
            let playingPart = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND label == %@ AND hasFocus == true", title), object: surface)
            XCTAssertEqual(XCTWaiter.wait(for: [playingPart], timeout: 25), .completed)
        }
        remote.press(targetIndex == 0 ? .down : .up)
        waitForPlayingPart(otherTitle)
        if targetIndex == 1 {
            remote.press(.select)
            XCTAssertTrue(timeline.waitForExistence(timeout: 5))
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(timelineSeconds()), resumePosition - 1)
            remote.press(.menu)
        }
        remote.press(targetIndex == 0 ? .up : .down)
        waitForPlayingPart(title)
        remote.press(.menu)
        XCTAssertTrue(course.waitForExistence(timeout: 5))
    }

    func testLingnanChannelDisplaysNativeCardRows() throws {
        if app.buttons["login.qr"].exists { try dismissLoginAndFocusFeed() }
        try focusOn(app.buttons["channel.推荐"])
        let tab = app.buttons["channel.风起岭南"]
        for _ in 0..<35 {
            if tab.exists && tab.hasFocus { break }
            remote.press(.right)
        }
        XCTAssertTrue(tab.hasFocus)
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'video.editorial-'"))
        let first = cards.matching(NSPredicate(format: "identifier BEGINSWITH 'video.editorial-4337-0-'")).firstMatch
        let second = cards.matching(NSPredicate(format: "identifier BEGINSWITH 'video.editorial-4337-1-'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        remote.press(.down)
        XCTAssertTrue(first.hasFocus || second.hasFocus)
        if second.hasFocus { remote.press(.left) }
        XCTAssertTrue(first.hasFocus)
        XCTAssertEqual(first.frame.width, 871, accuracy: 2)
        XCTAssertEqual(first.frame.minX, 80, accuracy: 2)
        XCTAssertEqual(first.frame.minY, 226, accuracy: 3)
        XCTAssertEqual(second.frame.midY, first.frame.midY, accuracy: 2)
        let small = cards.matching(NSPredicate(format: "identifier BEGINSWITH 'video.editorial-4338-0-'")).firstMatch
        XCTAssertEqual(small.frame.width, 408, accuracy: 2)
        XCTAssertEqual(small.frame.minY, 753, accuracy: 3)
        remote.press(.right)
        XCTAssertTrue(second.hasFocus)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "风起岭南首屏"
        shot.lifetime = .keepAlways
        add(shot)
        remote.press(.down)
        XCTAssertTrue(cards.matching(NSPredicate(format: "hasFocus == true")).firstMatch.frame.width < first.frame.width)
        remote.press(.down)
        let topic = app.buttons["topic.4348-0"]
        try choose(topic)
        let topicVideos = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'video.editorial-topic-'"))
        XCTAssertTrue(topicVideos.firstMatch.waitForExistence(timeout: 15))
        remote.press(.menu)
        XCTAssertTrue(topic.wait(for: \.hasFocus, toEqual: true, timeout: 6))
    }

    func testCloudDirectoryCanCancelReorder() throws {
        if app.buttons["login.qr"].exists { try dismissLoginAndFocusFeed() }
        try openChannelDirectory()
        let edit = app.buttons["调整顺序"]
        try choose(edit)
        let cancel = app.buttons["取消"]
        XCTAssertTrue(cancel.exists)
        XCTAssertFalse(app.buttons["保存排序"].isEnabled)
        XCTAssertFalse(app.buttons["directory.推荐"].isEnabled)
        let drama = app.buttons["directory.番剧"]
        try choose(drama)
        XCTAssertEqual(drama.value as? String, "正在移动")
        let originalFrame = drama.frame
        remote.press(.right)
        XCTAssertTrue(drama.wait(for: \.hasFocus, toEqual: true, timeout: 4))
        let moved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in drama.frame != originalFrame }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 4), .completed)
        remote.press(.select)
        XCTAssertNotEqual(drama.value as? String, "正在移动")
        XCTAssertTrue(app.buttons["保存排序"].isEnabled)
        try choose(cancel)
        XCTAssertTrue(edit.waitForExistence(timeout: 6))
        try choose(edit)
        XCTAssertFalse(app.buttons["保存排序"].isEnabled)
    }

    func testChannelDirectoryOpensMusicAndReturnsToItsTab() throws {
        if app.buttons["login.qr"].exists { remote.press(.menu) }
        let directory = app.buttons["browse.directory"]
        try openChannelDirectory()
        let focusedDirectoryItem = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'directory.' AND hasFocus == true")).firstMatch
        XCTAssertTrue(focusedDirectoryItem.waitForExistence(timeout: 5))
        remote.press(.menu)
        XCTAssertTrue(directory.wait(for: \.hasFocus, toEqual: true, timeout: 4))
        remote.press(.select)
        try choose(app.buttons["directory.音乐"])
        let tab = app.buttons["channel.音乐"]
        XCTAssertTrue(tab.waitForExistence(timeout: 6))
        XCTAssertTrue(tab.wait(for: \.hasFocus, toEqual: true, timeout: 4))
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'video.editorial-'"))
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 15))
        remote.press(.down)
        let focused = cards.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertTrue(focused.exists)
        let card = app.buttons[focused.identifier]
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "音乐频道焦点"
        shot.lifetime = .keepAlways
        add(shot)
        remote.press(.select)
        let surface = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'player.video.'")).firstMatch
        XCTAssertTrue(surface.waitForExistence(timeout: 20))
        remote.press(.menu)
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertTrue(card.wait(for: \.hasFocus, toEqual: true, timeout: 4))
    }

    func testSeriesIndexCanFilterAndPageWithRemote() throws {
        if app.buttons["login.qr"].exists { remote.press(.menu) }
        try choose(app.buttons["channel.番剧"])
        let sort = app.buttons["index.option.sort.4"]
        XCTAssertTrue(sort.waitForExistence(timeout: 10))
        let more = app.buttons["index.more"]
        XCTAssertTrue(more.exists)
        try choose(more)
        XCTAssertTrue(app.buttons["index.option.area.-1"].waitForExistence(timeout: 4))
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'video.season-'"))
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 12))
        try choose(sort)
        XCTAssertTrue(sort.waitForExistence(timeout: 4))
        XCTAssertTrue(sort.isSelected)
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 12))
        let first = cards.firstMatch.identifier
        try focusOn(cards.firstMatch)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "番剧索引筛选"
        shot.lifetime = .keepAlways
        add(shot)
        var visited = Set([first])
        let focused = cards.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        for _ in 0..<11 {
            remote.press(.down)
            XCTAssertTrue(focused.exists)
            XCTAssertTrue(visited.insert(focused.identifier).inserted)
        }
        remote.press(.menu)
        XCTAssertTrue(app.buttons["channel.番剧"].waitForExistence(timeout: 6))
    }

    func testPostIndexChangesSubregionAndReturns() throws {
        if app.buttons["login.qr"].exists { remote.press(.menu) }
        try openChannelDirectory()
        try choose(app.buttons["directory.音乐"])
        let tab = app.buttons["channel.音乐"]
        XCTAssertTrue(tab.wait(for: \.hasFocus, toEqual: true, timeout: 5))
        remote.press(.select)
        let filter = app.buttons["index.option.typeid.59"]
        XCTAssertTrue(filter.waitForExistence(timeout: 12))
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'video.editorial-index-'"))
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 12))
        let unfiltered = cards.firstMatch.label
        try choose(filter)
        XCTAssertTrue(filter.waitForExistence(timeout: 5))
        XCTAssertTrue(filter.isSelected)
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 12))
        XCTAssertNotEqual(cards.firstMatch.label, unfiltered)
        remote.press(.menu)
        XCTAssertTrue(tab.waitForExistence(timeout: 6))
    }

    func testCoverOnlyRecommendationStaysBrowsableUntilSelected() throws {
        if app.buttons["login.qr"].exists { try dismissLoginAndFocusFeed() }
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.row.'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20))
        let cover = rows.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.row.autoplay-post-'")).firstMatch
        try XCTSkipUnless(cover.exists, "本页没有仅提供封面的投稿")
        let row = app.buttons[cover.identifier]
        try focusOn(row)
        Thread.sleep(forTimeInterval: 12)
        XCTAssertTrue(row.hasFocus)
        XCTAssertTrue(row.isSelected)
        XCTAssertTrue(app.buttons["browse.account"].isHittable)
        remote.press(.select)
        let surface = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'player.video.'")).firstMatch
        XCTAssertTrue(surface.waitForExistence(timeout: 20))
        remote.press(.menu)
        XCTAssertTrue(row.wait(for: \.hasFocus, toEqual: true, timeout: 5))
    }

    func testIdleFeedLeavesLoginOrPersonalLibraryOnScreen() throws {
        let login = app.buttons["login.qr"]
        let control: XCUIElement
        if login.exists {
            control = login
        } else {
            try choose(app.buttons["browse.account"])
            control = app.buttons["personal.manage"]
        }
        XCTAssertTrue(control.waitForExistence(timeout: 8))
        Thread.sleep(forTimeInterval: 11)
        XCTAssertTrue(control.exists)
        let surface = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'player.video.'")).firstMatch
        XCTAssertFalse(surface.exists)
        remote.press(.menu)
        XCTAssertTrue(app.buttons["browse.account"].waitForExistence(timeout: 6))
    }

    func testIdleRecommendationUsesPlayingVideoAndRestoresFocusAfterSwitching() throws {
        if app.buttons["login.qr"].exists { try dismissLoginAndFocusFeed() }
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.row.'"))
        let focused = rows.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertTrue(focused.waitForExistence(timeout: 20))
        for _ in 0..<12 {
            let list = rows.allElementsBoundByIndex.map(\.identifier)
            guard focused.exists, let index = list.firstIndex(of: focused.identifier), list.indices.contains(index + 1) else { break }
            let id = list[index], next = list[index + 1]
            guard id.hasPrefix("feed.row.autoplay-1-"), next.hasPrefix("feed.row.autoplay-1-") else { remote.press(.down); continue }
            let row = app.buttons[id]
            let playing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "正在播放"), object: row)
            guard XCTWaiter.wait(for: [playing], timeout: 6) == .completed else { remote.press(.down); continue }
            let surface = app.descendants(matching: .any)["player.video." + String(id.dropFirst("feed.row.".count))].firstMatch
            Thread.sleep(forTimeInterval: 6)
            remote.press(.left)
            Thread.sleep(forTimeInterval: 5)
            XCTAssertTrue(row.hasFocus)
            XCTAssertFalse(surface.exists)
            XCTAssertTrue(surface.waitForExistence(timeout: 8))
            XCTAssertTrue(surface.wait(for: \.hasFocus, toEqual: true, timeout: 4))
            let account = app.buttons["browse.account"]
            XCTAssertFalse(account.exists && account.isHittable)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "推荐闲置自动全屏"
            shot.lifetime = .keepAlways
            add(shot)
            remote.press(.down)
            let nextSurface = app.descendants(matching: .any)["player.video." + String(next.dropFirst("feed.row.".count))].firstMatch
            XCTAssertTrue(nextSurface.waitForExistence(timeout: 20))
            remote.press(.menu)
            XCTAssertTrue(app.buttons[next].wait(for: \.hasFocus, toEqual: true, timeout: 5))
            XCTAssertTrue(app.buttons[next].isSelected)
            return
        }
        XCTFail("本轮推荐没有找到相邻且可播放的投稿")
    }

    func testFeedKeepsSeekPositionWhenReturningAndReopening() throws {
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.row.'"))
        let focused = rows.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertTrue(focused.waitForExistence(timeout: 20))
        for _ in 0..<12 {
            let id = focused.identifier
            let row = app.buttons[id]
            let playing = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                row.value as? String == "正在播放"
            }, object: nil)
            guard XCTWaiter.wait(for: [playing], timeout: 8) == .completed else {
                remote.press(.down)
                continue
            }
            remote.press(.select)
            let surface = app.descendants(matching: .any)["player.video." + String(id.dropFirst("feed.row.".count))].firstMatch
            XCTAssertTrue(surface.waitForExistence(timeout: 12))
            remote.press(.right)
            remote.press(.select)
            let timeline = app.descendants(matching: .any)["player.timeline"].firstMatch
            XCTAssertTrue(timeline.waitForExistence(timeout: 5))
            func seconds() -> Int {
                (timeline.value as? String ?? "").split(separator: ":").compactMap { Int($0) }.reduce(0) { $0 * 60 + $1 }
            }
            let sought = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in seconds() >= 9 }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [sought], timeout: 5), .completed)
            let before = seconds()
            remote.press(.menu)
            remote.press(.menu)
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            XCTAssertTrue(row.hasFocus)
            let resumed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                row.value as? String == "正在播放"
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [resumed], timeout: 20), .completed)
            remote.press(.select)
            XCTAssertTrue(surface.waitForExistence(timeout: 8))
            remote.press(.select)
            XCTAssertTrue(timeline.waitForExistence(timeout: 5))
            XCTAssertGreaterThanOrEqual(seconds(), before - 1)
            return
        }
        XCTFail("没有找到可以测试续播的推荐视频")
    }

    func testPausedPlayerResumesWithEitherRemoteButton() throws {
        if app.buttons["login.qr"].exists { try dismissLoginAndFocusFeed() }
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.row.' AND hasFocus == true"))
        let current = rows.firstMatch
        XCTAssertTrue(current.waitForExistence(timeout: 20))
        for _ in 0..<12 {
            let id = current.identifier
            if id.hasPrefix("feed.row.autoplay-1-") {
                let row = app.buttons[id]
                let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    row.value as? String == "正在播放"
                }, object: nil)
                if XCTWaiter.wait(for: [ready], timeout: 9) == .completed {
                    remote.press(.select)
                    let surface = app.descendants(matching: .any)["player.video." + String(id.dropFirst("feed.row.".count))].firstMatch
                    XCTAssertTrue(surface.wait(for: \.hasFocus, toEqual: true, timeout: 8))
                    let play = app.buttons["player.control.play"]
                    let timeline = app.descendants(matching: .any)["player.timeline"].firstMatch
                    remote.press(.playPause)
                    XCTAssertTrue(play.wait(for: \.label, toEqual: "播放", timeout: 5))
                    XCTAssertTrue(timeline.wait(for: \.hasFocus, toEqual: true, timeout: 5))
                    remote.press(.playPause)
                    XCTAssertTrue(play.wait(for: \.label, toEqual: "暂停", timeout: 5))
                    XCTAssertTrue(timeline.hasFocus)

                    remote.press(.select)
                    XCTAssertTrue(play.wait(for: \.label, toEqual: "播放", timeout: 5))
                    remote.press(.menu)
                    XCTAssertTrue(surface.wait(for: \.hasFocus, toEqual: true, timeout: 5))
                    remote.press(.select)
                    XCTAssertTrue(surface.hasFocus)
                    XCTAssertFalse(play.exists)
                    remote.press(.select)
                    XCTAssertTrue(play.wait(for: \.label, toEqual: "暂停", timeout: 5))

                    remote.press(.playPause)
                    XCTAssertTrue(play.wait(for: \.label, toEqual: "播放", timeout: 5))
                    remote.press(.menu)
                    XCTAssertTrue(surface.wait(for: \.hasFocus, toEqual: true, timeout: 5))
                    remote.press(.playPause)
                    XCTAssertTrue(surface.hasFocus)
                    XCTAssertFalse(play.exists)
                    remote.press(.select)
                    XCTAssertTrue(play.wait(for: \.label, toEqual: "暂停", timeout: 5))
                    return
                }
            }
            remote.press(.down)
        }
        throw XCTSkip("本轮推荐没有取得可播放的普通投稿")
    }

    func testControlsHideAfterInactivityAndSettingsStayOpen() throws {
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.row.'"))
        let focused = rows.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertTrue(focused.waitForExistence(timeout: 20))
        for _ in 0..<12 {
            let id = focused.identifier
            let row = app.buttons[id]
            let playing = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                row.value as? String == "正在播放"
            }, object: nil)
            guard XCTWaiter.wait(for: [playing], timeout: 9) == .completed else {
                remote.press(.down)
                continue
            }
            remote.press(.select)
            let surface = app.descendants(matching: .any)["player.video." + String(id.dropFirst("feed.row.".count))].firstMatch
            XCTAssertTrue(surface.waitForExistence(timeout: 8))
            remote.press(.select)
            let play = app.buttons["player.control.play"]
            XCTAssertTrue(play.waitForExistence(timeout: 4))
            let timeline = app.descendants(matching: .any)["player.timeline"].firstMatch
            try focusOn(timeline)
            Thread.sleep(forTimeInterval: 5)
            remote.press(.right)
            Thread.sleep(forTimeInterval: 6)
            XCTAssertTrue(timeline.exists)
            XCTAssertTrue(timeline.waitForNonExistence(timeout: 7))
            XCTAssertTrue(surface.hasFocus)
            remote.press(.select)
            try choose(app.buttons["player.setting.root"])
            let speed = app.buttons["player.option.7"]
            XCTAssertTrue(speed.waitForExistence(timeout: 4))
            Thread.sleep(forTimeInterval: 11)
            XCTAssertTrue(speed.exists)
            remote.press(.menu)
            XCTAssertTrue(play.waitForExistence(timeout: 4))
            return
        }
        XCTFail("本轮推荐没有可播放的视频")
    }

    func testShortenedHoldOnPlaybackButtonKeepsControlsOpen() throws {
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.row.'"))
        let focused = rows.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertTrue(focused.waitForExistence(timeout: 20))
        for _ in 0..<15 {
            let id = focused.identifier
            let row = app.buttons[id]
            if id.hasPrefix("feed.row.autoplay-1-") {
                let playing = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    row.value as? String == "正在播放"
                }, object: nil)
                if XCTWaiter.wait(for: [playing], timeout: 10) == .completed {
                    remote.press(.select)
                    let surface = app.descendants(matching: .any)["player.video." + String(id.dropFirst("feed.row.".count))].firstMatch
                    XCTAssertTrue(surface.waitForExistence(timeout: 8))
                    remote.press(.select, forDuration: 2.2)
                    let animation = app.images["player.triple.hold"]
                    XCTAssertTrue(animation.exists)
                    let frame = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                    frame.name = "全屏提前松开确认键"
                    frame.lifetime = .keepAlways
                    add(frame)
                    let play = app.buttons["player.control.play"]
                    XCTAssertFalse(play.exists)
                    XCTAssertTrue(animation.waitForNonExistence(timeout: 4))
                    remote.press(.select)
                    XCTAssertTrue(play.waitForExistence(timeout: 5))
                    let shortcuts = ["episodes", "quality", "speed", "root"].map { app.buttons["player.setting." + $0] }
                    let firstShortcut = try XCTUnwrap(shortcuts.first(where: { $0.exists }))
                    try focusOn(firstShortcut)
                    remote.press(.up)
                    XCTAssertTrue(play.hasFocus)
                    let title = play.label
                    remote.press(.select, forDuration: 2.2)
                    XCTAssertTrue(animation.exists)
                    XCTAssertTrue(play.exists)
                    XCTAssertTrue(play.hasFocus)
                    XCTAssertEqual(play.label, title)
                    XCTAssertTrue(animation.waitForNonExistence(timeout: 4))
                    remote.press(.select)
                    XCTAssertTrue(play.wait(for: \.label, toEqual: "播放", timeout: 4))
                    XCTAssertTrue(play.hasFocus)
                    remote.press(.menu)
                    XCTAssertTrue(surface.wait(for: \.hasFocus, toEqual: true, timeout: 4))
                    remote.press(.menu)
                    XCTAssertTrue(row.waitForExistence(timeout: 5))
                    return
                }
            }
            remote.press(.down)
        }
        XCTFail("本轮推荐没有可播放的用户投稿")
    }

    func testFeedHoldAndReleaseKeepsTheSelectedRow() throws {
        let loginPanel = app.buttons["login.qr"].exists
        let guest = loginPanel || app.buttons["browse.account"].label == "登录享限时内容免费看"
        if loginPanel { try dismissLoginAndFocusFeed() }
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.row.'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20))
        let focused = rows.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        for _ in 0..<15 {
            if focused.exists, focused.identifier.hasPrefix("feed.row.autoplay-1-") {
                let row = app.buttons[focused.identifier]
                remote.press(.select, forDuration: 2)
                let hold = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                hold.name = "推荐列表长按三连"
                hold.lifetime = .keepAlways
                add(hold)
                XCTAssertTrue(row.hasFocus)
                XCTAssertFalse(app.buttons["login.qr"].exists)
                if guest {
                    remote.press(.select, forDuration: 4.4)
                    let qr = app.buttons["login.qr"]
                    XCTAssertTrue(qr.waitForExistence(timeout: 5))
                    let initialCode = try scanLoginCode(qr)
                    try choose(qr)
                    _ = try scanLoginCode(qr, differentFrom: initialCode)
                    remote.press(.menu)
                    XCTAssertTrue(qr.waitForNonExistence(timeout: 5))
                    XCTAssertTrue(row.hasFocus)
                    try assertMenuReturnsToTabThenSystemHome(app.buttons["channel.推荐"])
                }
                return
            }
            remote.press(.down)
        }
        XCTFail("推荐列表中没有可测试长按的用户投稿")
    }

    func testFullscreenDownAndUpFollowTheRecommendationListAndReturnToTheActiveRow() throws {
        if app.buttons["login.qr"].exists { try dismissLoginAndFocusFeed() }
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.row.'"))
        XCTAssertTrue(rows.element(boundBy: 1).waitForExistence(timeout: 20))
        let focused = rows.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        for _ in 0..<15 {
            let ids = rows.allElementsBoundByIndex.map(\.identifier)
            guard focused.exists, let index = ids.firstIndex(of: focused.identifier), ids.indices.contains(index + 1) else { break }
            let pair = Array(ids[index...index + 1])
            guard pair.allSatisfy({ $0.hasPrefix("feed.row.autoplay-1-") }) else { remote.press(.down); continue }
            func surface(_ rowID: String) -> XCUIElement {
                let id = String(rowID.dropFirst("feed.row.".count))
                return app.descendants(matching: .any)["player.video." + id].firstMatch
            }
            remote.press(.select)
            let first = surface(pair[0])
            let next = surface(pair[1])
            XCTAssertTrue(first.waitForExistence(timeout: 25))
            remote.press(.down)
            XCTAssertTrue(next.waitForExistence(timeout: 25))
            remote.press(.up)
            XCTAssertTrue(first.waitForExistence(timeout: 25))
            remote.press(.down)
            XCTAssertTrue(next.waitForExistence(timeout: 25))
            remote.press(.menu)
            let row = app.buttons[pair[1]]
            let restored = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND hasFocus == true AND selected == true"), object: row)
            XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 8), .completed)
            return
        }
        XCTFail("没有找到相邻的两条推荐投稿")
    }

    func testDownDownUpSwitchesOneVideoAndItsBackground() throws {
        if app.buttons["login.qr"].exists { try dismissLoginAndFocusFeed() }
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'feed.row.'"))
        XCTAssertTrue(rows.element(boundBy: 2).waitForExistence(timeout: 20))
        let first = rows.element(boundBy: 0)
        XCTAssertTrue(first.hasFocus)
        let keys = [first.identifier, rows.element(boundBy: 1).identifier, rows.element(boundBy: 2).identifier]
        let steps: [(String, XCUIRemote.Button?, Int)] = [
            ("第一条", nil, 0), ("第二条", .down, 1), ("第三条", .down, 2), ("返回第二条", .up, 1)
        ]
        for (name, key, index) in steps {
            if let key { remote.press(key) }
            let intended = app.buttons[keys[index]]
            XCTAssertTrue(intended.hasFocus)
            XCTAssertTrue(intended.isSelected)
            Thread.sleep(forTimeInterval: 1.5)
            let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screenshot.name = name
            screenshot.lifetime = .keepAlways
            add(screenshot)
        }
    }

    private func scanLoginCode(_ button: XCUIElement, differentFrom previous: String? = nil) throws -> String {
        let detector = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode, context: nil,
                                                 options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]))
        let deadline = ContinuousClock.now + .seconds(12)
        repeat {
            if let image = button.screenshot().image.cgImage {
                for case let code as CIQRCodeFeature in detector.features(in: CIImage(cgImage: image)) {
                    guard let value = code.messageString, value != previous,
                          let url = URL(string: value), url.scheme == "https",
                          let host = url.host, host == "bilibili.com" || host.hasSuffix(".bilibili.com") else { continue }
                    return value
                }
            }
            Thread.sleep(forTimeInterval: 0.25)
        } while ContinuousClock.now < deadline
        return try XCTUnwrap(nil as String?, "登录面板未显示可扫描的新二维码")
    }

    private func assertEpisodePanelLayout(current: XCUIElement) {
        let title = app.staticTexts["player.episodePanel.title"]
        XCTAssertTrue(title.exists)
        XCTAssertGreaterThan(title.frame.minY, app.frame.midY)
        XCTAssertLessThan(title.frame.maxY, current.frame.minY)
        let group = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'player.episodeGroup.' AND selected == true")).firstMatch
        if group.exists {
            XCTAssertLessThan(title.frame.maxY, group.frame.minY)
            XCTAssertLessThan(group.frame.maxY, current.frame.minY)
        }
    }

    private func dismissLoginAndFocusFeed() throws {
        remote.press(.menu)
        try focusOn(app.buttons["channel.推荐"])
        remote.press(.down)
    }

    private func choose(_ target: XCUIElement) throws {
        try focusOn(target)
        remote.press(.select)
    }

    private func openChannelDirectory() throws {
        try focusOn(app.buttons["channel.推荐"])
        let directory = app.buttons["browse.directory"]
        XCTAssertTrue(directory.waitForExistence(timeout: 6))
        let tabs = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'channel.'"))
        for _ in 0..<tabs.count where !directory.hasFocus { remote.press(.right) }
        XCTAssertTrue(directory.hasFocus)
        remote.press(.select)
    }

    private func focusOn(_ target: XCUIElement) throws {
        XCTAssertTrue(target.waitForExistence(timeout: 6))
        var seen: [String: Int] = [:]
        for _ in 0..<24 {
            if target.hasFocus { return }
            let focused = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
            guard focused.exists else { remote.press(.down); continue }
            let origin = focused.frame
            let dest = target.frame
            let dx = dest.midX - origin.midX, dy = dest.midY - origin.midY
            let key = "\(Int(origin.midX))-\(Int(origin.midY))"
            var moves: [XCUIRemote.Button] = []
            if abs(dy) > min(origin.height, dest.height) / 2 { moves.append(dy > 0 ? .down : .up) }
            if abs(dx) > 4 { moves.append(dx > 0 ? .right : .left) }
            if moves.isEmpty { moves = [.down, .up] }
            let i = seen[key, default: 0]
            seen[key] = i + 1
            remote.press(moves[i % moves.count])
        }
        XCTFail("无法将遥控焦点移到 \(target.identifier)")
    }
}
