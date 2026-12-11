import XCTest
@testable import ABTV

final class TVSearchResultsTests: XCTestCase {
    func testTVGroupsUseSeasonIDsForSeriesAndArchiveIDsForVideos() throws {
        let data = Data("""
        {"tab_info":[{"search_type":"all_tv"},{"search_type":"tv_pgc"},{"search_type":"tv_ugc"}],
         "pageinfo":{"tvugc":{"pages":2},"tvpgc":{"pages":1}},
         "result_v2":[
          {"module_type":2,"module_name":"影视","list":[{"card_type":2,"card_id":11,"title":"剧集",
           "auto_play":{"cid_list":[{"playurl_args":{"playurl_type":2,"object_id":22,"cid":33}}]}}]},
          {"module_type":3,"module_name":"视频","list":[{"card_type":1,"card_id":44,"title":"视频",
           "horizontal_url":"//example.com/a.jpg","auto_play":{"cid_list":[{"duration":61,
           "playurl_args":{"playurl_type":1,"object_id":44,"cid":55}}]}},
           {"card_type":1,"card_id":44,"title":"视频"}]}]}
        """.utf8)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let result = try decoder.decode(TVSearchResults.self, from: data)
        XCTAssertEqual(result.categories, [.all, .seasons, .videos])
        XCTAssertEqual(result.cards.map(\.sectionTitle), ["影视", "视频"])
        XCTAssertEqual(result.cards.first?.seasonId, 11)
        XCTAssertEqual(result.cards.first?.epId, 22)
        XCTAssertEqual(result.cards.last?.aid, 44)
        XCTAssertEqual(result.cards.last?.cid, 55)
        XCTAssertEqual(result.cards.last?.durationSeconds, 61)
        XCTAssertTrue(result.hasNextPage(1, category: .videos))
        XCTAssertFalse(result.hasNextPage(2, category: .videos))
        XCTAssertFalse(result.hasNextPage(1, category: .seasons))
    }
}
