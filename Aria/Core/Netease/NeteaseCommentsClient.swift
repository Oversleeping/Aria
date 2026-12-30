import Foundation

struct NeteaseSongComment: Identifiable, Sendable, Equatable {
    let id: Int64
    let nickname: String
    let avatarURL: URL?
    let content: String
    let time: Date?
    let likedCount: Int
    let liked: Bool
    let replyToNickname: String?
    let replyToContent: String?
}

struct NeteaseSongCommentsPage: Sendable, Equatable {
    let hot: [NeteaseSongComment]
    let comments: [NeteaseSongComment]
    let total: Int
    let hasMore: Bool
    let rawCount: Int

    static let empty = NeteaseSongCommentsPage(hot: [], comments: [], total: 0, hasMore: false, rawCount: 0)

    static func parse(_ data: Data) throws -> NeteaseSongCommentsPage {
        struct Response: Decodable {
            struct Comment: Decodable {
                struct User: Decodable { let nickname: String?; let avatarUrl: String? }
                struct Replied: Decodable { let content: String?; let user: User? }
                let commentId: Int64
                let content: String?
                let time: Double?
                let likedCount: Int?
                let liked: Bool?
                let user: User?
                let beReplied: [Replied]?
            }
            let hotComments: [Comment]?
            let comments: [Comment]?
            let total: Int?
            let more: Bool?
        }
        let response = try JSONDecoder().decode(Response.self, from: data)
        func model(_ dto: Response.Comment) -> NeteaseSongComment? {
            guard let content = dto.content, !content.isEmpty else { return nil }
            let replied = dto.beReplied?.first { $0.content?.isEmpty == false }
            return NeteaseSongComment(
                id: dto.commentId,
                nickname: dto.user?.nickname ?? "",
                avatarURL: NeteaseMusicClient.url(dto.user?.avatarUrl),
                content: content,
                time: dto.time.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0 / 1000) : nil },
                likedCount: dto.likedCount ?? 0,
                liked: dto.liked ?? false,
                replyToNickname: replied?.user?.nickname,
                replyToContent: replied?.content)
        }
        let rawComments = response.comments ?? []
        return NeteaseSongCommentsPage(
            hot: (response.hotComments ?? []).compactMap(model),
            comments: rawComments.compactMap(model),
            total: response.total ?? 0,
            hasMore: response.more ?? false,
            rawCount: rawComments.count)
    }
}

extension NeteaseMusicClient {
    @concurrent func songComments(songID: Int64, offset: Int, limit: Int, credential: NeteaseCredential?) async throws -> NeteaseSongCommentsPage {
        let data = try await transport.request(
            path: "/api/v1/resource/comments/R_SO_4_\(songID)",
            fields: ["rid": songID, "limit": max(1, min(limit, 100)), "offset": max(0, offset), "beforeTime": 0],
            credential: credential)
        return try NeteaseSongCommentsPage.parse(data)
    }
}
