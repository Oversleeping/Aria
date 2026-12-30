import Nuke
import SwiftUI

struct SongCommentsRequest: Identifiable, Equatable {
    let songID: Int64
    let title: String
    let artist: String
    var id: Int64 { songID }
}

struct SongCommentsSheet: View {
    let request: SongCommentsRequest
    let music: NeteaseMusicStore?
    @Environment(\.dismiss) private var dismiss
    @State private var model: SongCommentsModel

    init(request: SongCommentsRequest, music: NeteaseMusicStore?) {
        self.request = request
        self.music = music
        _model = State(initialValue: SongCommentsModel(songID: request.songID))
    }

    var body: some View {
        NavigationStack {
            Group {
                if model.isLoading && model.isEmpty {
                    ProgressView("正在加载评论")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if model.isEmpty, let error = model.errorMessage {
                    ContentUnavailableView {
                        Label("评论加载失败", systemImage: "exclamationmark.bubble")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("重试") {
                            Task { await model.loadInitial(using: music, force: true) }
                        }
                    }
                } else if model.isEmpty {
                    ContentUnavailableView("还没有评论", systemImage: "bubble.left.and.bubble.right",
                                           description: Text("这首歌暂时还没有评论。"))
                } else {
                    commentList
                }
            }
            .navigationTitle("评论")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭", systemImage: "xmark", role: .close) {
                        dismiss()
                    }
                }
            }
        }
        .task(id: request.songID) {
            await model.loadInitial(using: music)
        }
    }

    private var commentList: some View {
        List {
            Section {
                SongCommentsHeaderRow(request: request, total: model.total)
            }
            if !model.hotComments.isEmpty {
                Section("最热评论") {
                    ForEach(model.hotComments) { comment in
                        SongCommentRow(comment: comment)
                    }
                }
            }
            Section("全部评论") {
                ForEach(model.comments) { comment in
                    SongCommentRow(comment: comment)
                        .onAppear {
                            guard comment.id == model.comments.last?.id else { return }
                            Task { await model.loadMore(using: music) }
                        }
                }
                commentListFooter
            }
        }
        .listStyle(.insetGrouped)
        .refreshable {
            await model.loadInitial(using: music, force: true)
        }
    }

    @ViewBuilder
    private var commentListFooter: some View {
        if model.isLoadingMore {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
        } else if model.loadMoreFailed {
            Button("加载失败，点击重试") {
                Task { await model.retryLoadMore(using: music) }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        } else if model.hasMore {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .onAppear {
                    Task { await model.loadMore(using: music) }
                }
        } else {
            Text("已经到底啦")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
        }
    }
}

private struct SongCommentsHeaderRow: View {
    let request: SongCommentsRequest
    let total: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(request.title)
                .font(.headline)
                .lineLimit(1)
            if !request.artist.isEmpty {
                Text(request.artist)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(SongCommentFormat.totalCount(total))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

private struct SongCommentRow: View {
    let comment: NeteaseSongComment

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            CommentAvatar(url: comment.avatarURL, nickname: comment.nickname)
            VStack(alignment: .leading, spacing: 5) {
                Text(comment.nickname.isEmpty ? "网易云用户" : comment.nickname)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let replied = comment.replyToContent {
                    Text(SongCommentFormat.replyQuote(nickname: comment.replyToNickname, content: replied))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                }
                Text(comment.content)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                HStack(spacing: 8) {
                    if let time = comment.time {
                        Text(SongCommentFormat.relativeTime(time))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Label(SongCommentFormat.likeCount(comment.likedCount),
                          systemImage: comment.liked ? "heart.fill" : "heart")
                        .font(.caption)
                        .foregroundStyle(comment.liked ? Color.red : Color.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

private struct CommentAvatar: View {
    let url: URL?
    let nickname: String
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Circle()
                    .fill(Color.accentColor.opacity(0.16))
                    .overlay {
                        Text(Self.initial(nickname))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    }
            }
        }
        .frame(width: 36, height: 36)
        .clipShape(.circle)
        .accessibilityHidden(true)
        .task(id: url) {
            image = nil
            guard let url else { return }
            var request = ImageRequest(url: url)
            request.thumbnail = .init(size: CGSize(width: 72, height: 72), unit: .pixels, contentMode: .aspectFill)
            let loaded = try? await ImagePipeline.shared.image(for: request)
            guard !Task.isCancelled else { return }
            image = loaded
        }
    }

    static func initial(_ nickname: String) -> String {
        let trimmed = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.first.map { String($0).uppercased() } ?? "云"
    }
}

enum SongCommentFormat {
    static func compactCount(_ value: Int) -> String {
        if value >= 100_000_000 {
            return trimmed(Double(value) / 100_000_000) + "亿"
        }
        if value >= 10_000 {
            if (Double(value) / 10_000 * 10).rounded() >= 100_000 {
                return trimmed(Double(value) / 100_000_000) + "亿"
            }
            return trimmed(Double(value) / 10_000) + "万"
        }
        return String(max(0, value))
    }

    static func totalCount(_ total: Int) -> String {
        total > 0 ? "共 \(compactCount(total)) 条评论" : "暂无评论"
    }

    static func likeCount(_ count: Int) -> String {
        count > 0 ? compactCount(count) : "赞"
    }

    static func replyQuote(nickname: String?, content: String) -> String {
        let name = nickname?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "回复：\(content)" : "回复 @\(name)：\(content)"
    }

    static func relativeTime(_ date: Date, now: Date = .now) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        if seconds < 60 { return "刚刚" }
        if seconds < 3600 { return "\(seconds / 60)分钟前" }
        if seconds < 86_400 { return "\(seconds / 3600)小时前" }
        if seconds < 86_400 * 30 { return "\(seconds / 86_400)天前" }
        let year = calendar.component(.year, from: date)
        let month = calendar.component(.month, from: date)
        let day = calendar.component(.day, from: date)
        return year == calendar.component(.year, from: now) ? "\(month)月\(day)日" : "\(year)年\(month)月\(day)日"
    }

    private static func trimmed(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        if rounded == rounded.rounded() { return String(Int(rounded)) }
        return String(format: "%.1f", rounded)
    }

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return calendar
    }()
}
