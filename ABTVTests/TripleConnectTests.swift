import XCTest
@testable import ABTV

@MainActor final class TripleConnectTests: XCTestCase {
    func testReleasingBeforeEndDoesNotSubmit() async throws {
        let action = TripleConnect()
        var submissions = 0
        action.begin(duration: .milliseconds(200)) { submissions += 1; return "成功" }
        try await Task.sleep(for: .milliseconds(55))
        action.release()
        try await Task.sleep(for: .milliseconds(230))
        XCTAssertEqual(submissions, 0)
        action.reset()
    }

    func testHoldingSubmitsOnceAndUsesServiceResult() async throws {
        let action = TripleConnect()
        var submissions = 0
        let result = try JSONDecoder().decode(BiliArchiveLike.TripleResult.self,
            from: Data(#"{"like":true,"coin":false,"fav":true}"#.utf8))
        action.begin(duration: .milliseconds(50)) { submissions += 1; return result.message }
        action.begin(duration: .milliseconds(50)) { submissions += 1; return "重复" }
        try await Task.sleep(for: .milliseconds(150))
        action.release()
        XCTAssertEqual(submissions, 1)
        XCTAssertNil(action.message)
        action.reset()
    }

    func testCompletedHoldCommitsOnceWhenTheMainThreadDeliversReleaseFirst() async throws {
        let action = TripleConnect()
        var submissions = 0
        action.begin(duration: .milliseconds(30)) { submissions += 1; return "完成" }
        // Keep the deadline task queued until after both remote callbacks, as on a busy render frame.
        let deliverRemoteEvents = {
            Thread.sleep(forTimeInterval: 0.05)
            action.release()
            action.begin { XCTFail("已到时的长按只应提交一次"); return "" }
        }
        deliverRemoteEvents()
        for _ in 0..<100 where action.message == nil { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(submissions, 1)
        XCTAssertEqual(action.message, "完成")
        action.reset()
    }

    func testCompletionHidesAnimationWhileWaitingForServiceAndAcceptsANewPressAfterReply() async throws {
        let action = TripleConnect()
        var reply: CheckedContinuation<String?, Never>?
        action.begin(duration: .milliseconds(20)) {
            await withCheckedContinuation { reply = $0 }
        }
        for _ in 0..<100 where reply == nil { try await Task.sleep(for: .milliseconds(10)) }
        let continuation = try XCTUnwrap(reply)
        XCTAssertNil(action.progress)
        action.release()
        action.begin { XCTFail("上一个请求尚未完成"); return "" }
        XCTAssertNil(action.progress)
        continuation.resume(returning: "已成功一键三连")
        for _ in 0..<50 where action.message == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(action.message, "已成功一键三连")
        action.begin { XCTFail("提前取消不能提交"); return "" }
        XCTAssertNotNil(action.progress)
        XCTAssertNil(action.message)
        action.reset()
    }

    func testLeavingTheVideoCancelsTheHoldAndIgnoresALateResult() async throws {
        let action = TripleConnect()
        action.begin(duration: .milliseconds(40)) { XCTFail("离开视频后不能提交"); return "" }
        action.reset()
        try await Task.sleep(for: .milliseconds(70))
        var reply: CheckedContinuation<String?, Never>?
        action.begin(duration: .milliseconds(20)) { await withCheckedContinuation { reply = $0 } }
        for _ in 0..<100 where reply == nil { try await Task.sleep(for: .milliseconds(10)) }
        let pending = try XCTUnwrap(reply)
        action.reset()
        pending.resume(returning: "前一条视频的结果")
        await Task.yield()
        XCTAssertNil(action.message)
        XCTAssertNil(action.progress)
    }

    func testChangingVideoAllowsANewHoldWhileThePreviousResponseIsPending() async throws {
        let action = TripleConnect()
        var oldReply: CheckedContinuation<String?, Never>?
        var newReply: CheckedContinuation<String?, Never>?
        action.begin(duration: .milliseconds(20)) { await withCheckedContinuation { oldReply = $0 } }
        for _ in 0..<100 where oldReply == nil { try await Task.sleep(for: .milliseconds(10)) }
        let old = try XCTUnwrap(oldReply)
        action.reset()
        action.begin(duration: .milliseconds(20)) { await withCheckedContinuation { newReply = $0 } }
        for _ in 0..<100 where newReply == nil { try await Task.sleep(for: .milliseconds(10)) }
        old.resume(returning: "上一条")
        try await Task.sleep(for: .milliseconds(30))
        let current = try XCTUnwrap(newReply)
        XCTAssertNil(action.message)
        action.release()
        action.begin { XCTFail("本条视频的请求仍在处理"); return "" }
        XCTAssertNil(action.progress)
        current.resume(returning: "本条")
        for _ in 0..<100 where action.message == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(action.message, "本条")
        action.reset()
    }

    func testReverseAnimationTakesOnlyTheElapsedPartOfTheHold() async throws {
        let action = TripleConnect()
        action.begin(duration: .milliseconds(320)) { XCTFail("提前松手不能提交"); return "" }
        try await Task.sleep(for: .milliseconds(130))
        action.release()
        XCTAssertGreaterThan(action.progress ?? 0, 0)
        try await Task.sleep(for: .milliseconds(220))
        XCTAssertNil(action.progress)
    }

    func testServerRepeatMessageAndSparseResults() throws {
        let decoder = JSONDecoder()
        let repeated = try decoder.decode(BiliArchiveLike.TripleResult.self,
            from: Data(#"{"repeat_toast":"已经三连过啦","like":1}"#.utf8))
        XCTAssertEqual(repeated.message, "已经三连过啦")
        XCTAssertEqual(repeated.like, true)
        XCTAssertNil(repeated.coin)
        let partial = try decoder.decode(BiliArchiveLike.TripleResult.self, from: Data(#"{"fav":1}"#.utf8))
        XCTAssertNil(partial.message)
        XCTAssertEqual(partial.fav, true)
        XCTAssertNil(partial.like)
    }

    func testCancelledRemotePressAtDeadlineNeverStartsAnAction() async throws {
        let action = TripleConnect()
        var submissions = 0
        action.begin(duration: .milliseconds(25)) { submissions += 1; return nil }
        let deliverCancellation = {
            Thread.sleep(forTimeInterval: 0.045)
            action.cancelPress()
            action.release()
        }
        deliverCancellation()
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(submissions, 0)
        XCTAssertNil(action.progress)
    }

    func testTripleResponsePublishesOnlyConfirmedStateForTheAffectedAccountAndVideo() throws {
        var changes = [BiliArchiveLike.InteractionChange]()
        let listener = NotificationCenter.default.addObserver(forName: BiliArchiveLike.InteractionChange.notification,
                                                              object: nil, queue: nil) { notification in
            MainActor.assumeIsolated {
                if let change = notification.object as? BiliArchiveLike.InteractionChange { changes.append(change) }
            }
        }
        defer { NotificationCenter.default.removeObserver(listener) }
        func apply(_ json: String) throws -> BiliArchiveLike.TripleResult? {
            try BiliArchiveLike.applyTripleResponse(Data(json.utf8), aid: 31, mid: 92)
        }
        let partial = try apply(#"{"code":0,"data":{"like":0,"fav":true,"coin":0}}"#)
        XCTAssertEqual(partial?.coin, false)
        XCTAssertEqual(partial?.fav, true)
        XCTAssertNil(try apply(#"{"code":0,"data":null}"#))
        XCTAssertNil(try apply(#"{"code":0,"data":{"fav":1}}"#)?.like)
        XCTAssertThrowsError(try apply(#"{"code":-403,"message":"操作未获准"}"#))
        XCTAssertEqual(changes.map(\.liked), [false, nil, nil])
        XCTAssertTrue(changes.allSatisfy { $0.aid == 31 && $0.mid == 92 })
    }

    func testTripleFeedbackProgressAdvancesMonotonicallyWhileHeld() async throws {
        let action = TripleConnect()
        action.begin(duration: .milliseconds(400)) { nil }
        let start = try XCTUnwrap(action.progress)
        try await Task.sleep(for: .milliseconds(80))
        let mid = try XCTUnwrap(action.progress)
        XCTAssertGreaterThan(mid, start)
        XCTAssertLessThanOrEqual(mid, 1.0)
        action.reset()
    }
}
