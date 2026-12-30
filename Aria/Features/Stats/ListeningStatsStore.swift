import Foundation
import Observation

@MainActor
@Observable
final class ListeningStatsStore {
    struct SongStat: Codable, Equatable, Identifiable {
        let id: String
        var title: String
        var artist: String
        var album: String
        var playCount: Int
        var seconds: Int
        var lastPlayedAt: Date
    }

    struct ArtistStat: Codable, Equatable, Identifiable {
        let name: String
        var playCount: Int
        var seconds: Int
        var id: String { name }
    }

    private struct State: Codable {
        var totalSeconds = 0
        var totalPlays = 0
        var songs: [String: SongStat] = [:]
        var artists: [String: ArtistStat] = [:]
        var updatedAt = Date.distantPast
    }

    private let fileURL: URL
    private var state: State

    init(fileURL: URL = AppStoragePaths.listeningStats) {
        self.fileURL = fileURL
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode(State.self, from: data) {
            self.state = decoded
        } else {
            self.state = State()
        }
    }

    var totalSeconds: Int { state.totalSeconds }
    var totalPlays: Int { state.totalPlays }
    var songCount: Int { state.songs.count }
    var artistCount: Int { state.artists.count }
    var isEmpty: Bool { state.totalSeconds == 0 && state.totalPlays == 0 }

    var topSongs: [SongStat] {
        state.songs.values.sorted {
            $0.seconds != $1.seconds ? $0.seconds > $1.seconds
                : ($0.playCount != $1.playCount ? $0.playCount > $1.playCount : $0.lastPlayedAt > $1.lastPlayedAt)
        }
    }

    var topArtists: [ArtistStat] {
        state.artists.values.sorted {
            $0.seconds != $1.seconds ? $0.seconds > $1.seconds : $0.playCount > $1.playCount
        }
    }

    func record(song: LibrarySongItem, playedSeconds: Int, completed: Bool) {
        let seconds = max(0, playedSeconds)
        guard seconds > 0 || completed else { return }
        state.totalSeconds += seconds
        let countsAsPlay = completed || seconds >= 20
        if countsAsPlay { state.totalPlays += 1 }
        let now = Date()

        var songStat = state.songs[song.id] ?? SongStat(
            id: song.id, title: song.title, artist: song.artist, album: song.album,
            playCount: 0, seconds: 0, lastPlayedAt: .distantPast
        )
        songStat.title = song.title
        songStat.artist = song.artist
        songStat.album = song.album
        if countsAsPlay { songStat.playCount += 1 }
        songStat.seconds += seconds
        songStat.lastPlayedAt = now
        state.songs[song.id] = songStat

        let artistName = song.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        if !artistName.isEmpty {
            var artistStat = state.artists[artistName] ?? ArtistStat(name: artistName, playCount: 0, seconds: 0)
            if countsAsPlay { artistStat.playCount += 1 }
            artistStat.seconds += seconds
            state.artists[artistName] = artistStat
        }
        state.updatedAt = now
        persist()
    }

    func reset() {
        state = State()
        persist()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}

enum ListeningStatsFormat {
    static func duration(_ seconds: Int) -> String {
        let totalMinutes = max(0, seconds) / 60
        if totalMinutes >= 60 {
            let hours = totalMinutes / 60
            let minutes = totalMinutes % 60
            return minutes > 0 ? "\(hours) 小时 \(minutes) 分钟" : "\(hours) 小时"
        }
        if totalMinutes > 0 { return "\(totalMinutes) 分钟" }
        return seconds > 0 ? "不到 1 分钟" : "0 分钟"
    }
}
