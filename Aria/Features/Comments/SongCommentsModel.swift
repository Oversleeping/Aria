import Foundation
import Observation

@MainActor @Observable
final class SongCommentsModel {
    let songID: Int64
    private let pageSize: Int
    private(set) var hotComments: [NeteaseSongComment] = []
    private(set) var comments: [NeteaseSongComment] = []
    private(set) var total = 0
    private(set) var hasMore = false
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    private(set) var errorMessage: String?
    private(set) var loadMoreFailed = false
    private var nextOffset = 0
    private var hasLoaded = false

    init(songID: Int64, pageSize: Int = 30) {
        self.songID = songID
        self.pageSize = max(1, pageSize)
    }

    var isEmpty: Bool { hotComments.isEmpty && comments.isEmpty }

    func loadInitial(using music: NeteaseMusicStore?, force: Bool = false) async {
        guard force || !hasLoaded, !isLoading else { return }
        guard let music else {
            errorMessage = "无法连接网易云音乐，请重新登录后再试。"
            return
        }
        isLoading = true
        errorMessage = nil
        loadMoreFailed = false
        defer { isLoading = false }
        let client = music.client
        let credential = music.credential
        do {
            let page = try await client.songComments(songID: songID, offset: 0, limit: pageSize, credential: credential)
            guard !Task.isCancelled else { return }
            applyFirstPage(page)
        } catch is CancellationError {
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadMore(using music: NeteaseMusicStore?) async {
        guard hasMore, !isLoading, !isLoadingMore, !loadMoreFailed, let music else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let client = music.client
        let credential = music.credential
        do {
            let page = try await client.songComments(songID: songID, offset: nextOffset, limit: pageSize, credential: credential)
            guard !Task.isCancelled else { return }
            var seen = Set(comments.map(\.id))
            comments.append(contentsOf: page.comments.filter { seen.insert($0.id).inserted })
            total = page.total
            nextOffset += page.rawCount
            hasMore = page.hasMore && page.rawCount > 0
        } catch is CancellationError {
        } catch {
            loadMoreFailed = true
        }
    }

    func retryLoadMore(using music: NeteaseMusicStore?) async {
        loadMoreFailed = false
        await loadMore(using: music)
    }

    private func applyFirstPage(_ page: NeteaseSongCommentsPage) {
        hotComments = page.hot
        let hotIDs = Set(page.hot.map(\.id))
        comments = page.comments.filter { !hotIDs.contains($0.id) }
        total = page.total
        nextOffset = max(page.rawCount, comments.count)
        hasMore = page.hasMore && page.rawCount > 0
        hasLoaded = true
        loadMoreFailed = false
    }
}
