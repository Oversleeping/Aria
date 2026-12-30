import XCTest
@testable import Aria

final class SongCommentsTests: XCTestCase {
    func testParsesHotAndLatestComments() throws {
        let json = """
        {"code":200,"total":12345,"more":true,"hotComments":[{"commentId":1,"content":"最热","time":1700000000000,"likedCount":120,"liked":true,"user":{"nickname":"甲","avatarUrl":"http://p1.music.126.net/a.jpg"},"beReplied":[]}],"comments":[{"commentId":2,"content":"最新","time":1700000001000,"likedCount":0,"liked":false,"user":{"nickname":"乙","avatarUrl":"https://p2.music.126.net/b.jpg"},"beReplied":[{"content":"原评论","user":{"nickname":"丙"}}]}]}
        """
        let page = try NeteaseSongCommentsPage.parse(Data(json.utf8))
        XCTAssertEqual(page.total, 12345)
        XCTAssertTrue(page.hasMore)
        XCTAssertEqual(page.rawCount, 1)
        XCTAssertEqual(page.hot.count, 1)
        XCTAssertEqual(page.hot[0].id, 1)
        XCTAssertEqual(page.hot[0].nickname, "甲")
        XCTAssertEqual(page.hot[0].avatarURL?.absoluteString, "https://p1.music.126.net/a.jpg")
        XCTAssertEqual(page.hot[0].time, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(page.hot[0].likedCount, 120)
        XCTAssertTrue(page.hot[0].liked)
        XCTAssertEqual(page.comments.count, 1)
        XCTAssertEqual(page.comments[0].id, 2)
        XCTAssertEqual(page.comments[0].avatarURL?.absoluteString, "https://p2.music.126.net/b.jpg")
        XCTAssertEqual(page.comments[0].replyToNickname, "丙")
        XCTAssertEqual(page.comments[0].replyToContent, "原评论")
    }

    func testSkipsMissingContentAndDefaultsOptionalFields() throws {
        let json = """
        {"code":200,"total":2,"more":false,"comments":[{"commentId":3,"content":null},{"commentId":4,"content":"","likedCount":3}]}
        """
        let page = try NeteaseSongCommentsPage.parse(Data(json.utf8))
        XCTAssertEqual(page.rawCount, 2)
        XCTAssertEqual(page.total, 2)
        XCTAssertTrue(page.comments.isEmpty)
        XCTAssertTrue(page.hot.isEmpty)
        XCTAssertFalse(page.hasMore)
    }

    func testSecondaryPageWithoutHotComments() throws {
        let json = """
        {"code":200,"total":60,"more":true,"comments":[{"commentId":5,"content":"第二页","time":1700000000000,"likedCount":0,"liked":false,"user":{"nickname":"丁"}}]}
        """
        let page = try NeteaseSongCommentsPage.parse(Data(json.utf8))
        XCTAssertTrue(page.hot.isEmpty)
        XCTAssertEqual(page.comments.map(\.id), [5])
        XCTAssertEqual(page.comments[0].likedCount, 0)
        XCTAssertNil(page.comments[0].replyToContent)
        XCTAssertNil(page.comments[0].avatarURL)
        XCTAssertEqual(page.comments[0].nickname, "丁")
        XCTAssertTrue(page.hasMore)
        XCTAssertEqual(page.rawCount, 1)
    }

    func testCompactCountFormatting() {
        XCTAssertEqual(SongCommentFormat.compactCount(0), "0")
        XCTAssertEqual(SongCommentFormat.compactCount(9_999), "9999")
        XCTAssertEqual(SongCommentFormat.compactCount(10_000), "1万")
        XCTAssertEqual(SongCommentFormat.compactCount(12_345), "1.2万")
        XCTAssertEqual(SongCommentFormat.compactCount(1_969_761), "197万")
        XCTAssertEqual(SongCommentFormat.compactCount(99_999_999), "1亿")
        XCTAssertEqual(SongCommentFormat.compactCount(150_000_000), "1.5亿")
        XCTAssertEqual(SongCommentFormat.totalCount(0), "暂无评论")
        XCTAssertEqual(SongCommentFormat.totalCount(12_345), "共 1.2万 条评论")
        XCTAssertEqual(SongCommentFormat.likeCount(0), "赞")
        XCTAssertEqual(SongCommentFormat.likeCount(15_000), "1.5万")
    }

    func testRelativeTimeFormatting() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-04-01T04:00:00Z"))
        func string(secondsAgo: TimeInterval) -> String {
            SongCommentFormat.relativeTime(now.addingTimeInterval(-secondsAgo), now: now)
        }
        XCTAssertEqual(string(secondsAgo: 0), "刚刚")
        XCTAssertEqual(string(secondsAgo: 59), "刚刚")
        XCTAssertEqual(string(secondsAgo: 120), "2分钟前")
        XCTAssertEqual(string(secondsAgo: 3 * 3600), "3小时前")
        XCTAssertEqual(string(secondsAgo: 2 * 86_400), "2天前")
        XCTAssertEqual(string(secondsAgo: 40 * 86_400), "2月20日")
        XCTAssertEqual(string(secondsAgo: 400 * 86_400), "2025年2月25日")
        XCTAssertEqual(SongCommentFormat.relativeTime(now.addingTimeInterval(60), now: now), "刚刚")
    }

    func testReplyQuoteFormatting() {
        XCTAssertEqual(SongCommentFormat.replyQuote(nickname: "小明", content: "同意"), "回复 @小明：同意")
        XCTAssertEqual(SongCommentFormat.replyQuote(nickname: nil, content: "同意"), "回复：同意")
        XCTAssertEqual(SongCommentFormat.replyQuote(nickname: "  ", content: "同意"), "回复：同意")
    }
}
