import XCTest
@testable import Aria

@MainActor
final class ListeningStatsStoreTests: XCTestCase {
    private func makeSong(id: String = "song-1", title: String = "歌曲", artist: String = "歌手") -> LibrarySongItem {
        LibrarySongItem(id: id, title: title, artist: artist, album: "专辑", albumArtist: artist,
                        trackNumber: 1, artwork: .missing)
    }

    func testRecordsTotalsAndRankings() throws {
        let dir = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("listening-stats.json")
        let store = ListeningStatsStore(fileURL: file)

        XCTAssertTrue(store.isEmpty)
        store.record(song: makeSong(id: "a", title: "第一首", artist: "甲"), playedSeconds: 180, completed: true)
        store.record(song: makeSong(id: "b", title: "第二首", artist: "乙"), playedSeconds: 5, completed: false)
        store.record(song: makeSong(id: "a", title: "第一首", artist: "甲"), playedSeconds: 30, completed: false)

        XCTAssertEqual(store.totalSeconds, 215)
        XCTAssertEqual(store.totalPlays, 2)
        XCTAssertEqual(store.songCount, 2)
        XCTAssertEqual(store.artistCount, 2)
        XCTAssertEqual(store.topSongs.first?.id, "a")
        XCTAssertEqual(store.topSongs.first?.playCount, 2)
        XCTAssertEqual(store.topSongs.first?.seconds, 210)
        XCTAssertEqual(store.topArtists.first?.name, "甲")
        XCTAssertEqual(store.topArtists.first?.seconds, 210)

        let reloaded = ListeningStatsStore(fileURL: file)
        XCTAssertEqual(reloaded.totalSeconds, 215)
        XCTAssertEqual(reloaded.totalPlays, 2)
        XCTAssertEqual(reloaded.topSongs.first?.title, "第一首")

        reloaded.reset()
        XCTAssertTrue(reloaded.isEmpty)
        XCTAssertTrue(ListeningStatsStore(fileURL: file).isEmpty)
    }

    func testDurationFormatting() {
        XCTAssertEqual(ListeningStatsFormat.duration(0), "0 分钟")
        XCTAssertEqual(ListeningStatsFormat.duration(30), "不到 1 分钟")
        XCTAssertEqual(ListeningStatsFormat.duration(125), "2 分钟")
        XCTAssertEqual(ListeningStatsFormat.duration(3600), "1 小时")
        XCTAssertEqual(ListeningStatsFormat.duration(5400), "1 小时 30 分钟")
    }
}
