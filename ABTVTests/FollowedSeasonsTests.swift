import XCTest
@testable import ABTV

final class FollowedSeasonsTests: XCTestCase {
    func testFollowingHomeUsesTVUpdatesAndKeepsPlayableCards() throws {
        let json = """
        {"code":0,"data":{"cur_tab_type":"update_remind","list":[
          {"card_type":24,"title":"栏目提示"},
          {"card_type":25,"title":"你可能想添加的更新提醒"},
          {"card_type":2,"card_id":12,"title":"新一集","horizontal_url":"//example.com/episode.jpg"},
          {"card_type":2,"card_id":12,"title":"重复条目"}
        ]}}
        """
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let page = try XCTUnwrap(decoder.decode(BiliResponse<FollowingTabPage>.self, from: Data(json.utf8)).payload)
        XCTAssertEqual(page.cards.count, 1)
        XCTAssertEqual(page.cards.first?.seasonId, 12)
        XCTAssertEqual(page.cards.first?.title, "新一集")
        XCTAssertEqual(page.cards.first?.sectionTitle, "你可能想添加的更新提醒")
        let region = try decoder.decode(BiliChannel.Region.self, from: Data(#"{"id":98,"name":"在追","type":18}"#.utf8))
        XCTAssertEqual(region.channel.content, .following)
    }

    func testFallbackKeepsMySeasonsAheadOfTheServersSuggestedUpdates() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let json = """
        {"list":[],"follow_drama":{
          "mine_follow_list":{"follow_list":[
            {"card_type":3,"title":"查看全部"},{"card_type":1,"season_id":9,"title":"我的剧集",
             "newest_ep_cover":"//example.com/latest.jpg","cover":"//example.com/poster.jpg","user_season":{"show_title":"看到第2集"}}]},
          "follow_tip":{"feed_tip":"热门剧集"},"feed_follow_list":[{"card_type":2,"card_id":12,"title":"推荐剧集"}]}}
        """
        let cards = try decoder.decode(FollowingTabPage.self, from: Data(json.utf8)).cards
        XCTAssertEqual(cards.compactMap(\.seasonId), [9, 12])
        XCTAssertEqual(cards.first?.coverURL, "https://example.com/latest.jpg")
        XCTAssertEqual(cards.first?.authorName, "看到第2集")
        XCTAssertEqual(cards.last?.sectionTitle, "热门剧集")
    }

    func testFollowListRoutesToSeasonAndUsesWideCover() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let json = """
        {"pn":1,"ps":15,"total":16,"list":[
          {"season_id":12,"title":"剧集","horizontal_cover_16_9":"//example.com/wide.jpg",
           "cover":"//example.com/poster.jpg","first_ep":31,"new_ep":{"id":42,"index_show":"更新至第8集"}},
          {"season_id":13,"title":"番剧","horizontal_cover_16_9":"","cover":"//example.com/poster.jpg",
           "first_ep":0,"new_ep":{"cover":"//example.com/still.jpg"}}
        ]}
        """
        let response = try decoder.decode(FollowedSeasonPage.self, from: Data(json.utf8))
        let cards = response.list.compactMap(\.card)
        XCTAssertTrue(response.hasNext)
        XCTAssertEqual(cards.count, 2)
        XCTAssertEqual(cards[0].seasonId, 12)
        XCTAssertEqual(cards[0].epId, 31)
        XCTAssertEqual(cards[0].coverURL, "https://example.com/wide.jpg")
        XCTAssertEqual(cards[0].durationText, "更新至第8集")
        XCTAssertTrue(cards[0].isBangumi)
        XCTAssertNil(cards[1].epId)
        XCTAssertEqual(cards[1].coverURL, "https://example.com/still.jpg")
    }

    func testLastFullPageAndEmptyListHaveNoNextPage() throws {
        for (page, total, expected) in [(1, 0, false), (1, 15, false), (1, 30, true), (2, 30, false)] {
            let json = #"{"pn":\#(page),"ps":15,"total":\#(total),"list":[]}"#
            let response = try JSONDecoder().decode(FollowedSeasonPage.self, from: Data(json.utf8))
            XCTAssertEqual(response.hasNext, expected)
        }
    }
}
