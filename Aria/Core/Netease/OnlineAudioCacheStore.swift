import CryptoKit
import Foundation
import Observation

struct OnlineStreamCachePlan: Sendable {
    let makePartialFileURL: (@Sendable () -> URL)?
    private let fixedPartialFileURL: URL?
    let prefetchFullTrack: Bool
    let expectedByteCount: Int64?
    let onComplete: (@Sendable (URL, Int64) -> Void)?

    var partialFileURL: URL? {
        makePartialFileURL?() ?? fixedPartialFileURL
    }

    init(
        partialFileURL: URL? = nil,
        makePartialFileURL: (@Sendable () -> URL)? = nil,
        prefetchFullTrack: Bool = false,
        expectedByteCount: Int64? = nil,
        onComplete: (@Sendable (URL, Int64) -> Void)? = nil
    ) {
        self.fixedPartialFileURL = partialFileURL
        self.makePartialFileURL = makePartialFileURL
        self.prefetchFullTrack = prefetchFullTrack
        self.expectedByteCount = expectedByteCount
        self.onComplete = onComplete
    }
}

struct OnlineAudioCacheMetadata: Sendable, Equatable {
    let title: String
    let artist: String
    let album: String
    let coverURL: URL?
    let duration: TimeInterval
    let localArtworkURL: URL?

    init(title: String, artist: String, album: String, coverURL: URL?, duration: TimeInterval,
         localArtworkURL: URL? = nil) {
        self.title = title
        self.artist = artist
        self.album = album
        self.coverURL = coverURL
        self.duration = duration
        self.localArtworkURL = localArtworkURL
    }
}

struct OnlineCachedSong: Identifiable, Sendable, Equatable {
    let id: String
    let songID: Int64
    let title: String
    let artist: String
    let album: String
    let coverURL: URL?
    let duration: TimeInterval
    let quality: String?
    let byteCount: Int64
    let cachedAt: Date
}

enum OnlineAudioCacheLimit: Int, CaseIterable, Codable, Sendable, Hashable {
    case disabled = 0
    case mb256 = 256
    case mb512 = 512
    case gb1 = 1024
    case gb2 = 2048

    var title: String {
        switch self {
        case .disabled: "关闭缓存"
        case .mb256: "256 MB"
        case .mb512: "512 MB"
        case .gb1: "1 GB"
        case .gb2: "2 GB"
        }
    }

    var byteLimit: Int64 {
        switch self {
        case .disabled: 0
        case .mb256: 256_000_000
        case .mb512: 512_000_000
        case .gb1: 1_000_000_000
        case .gb2: 2_000_000_000
        }
    }

    var isEnabled: Bool {
        self != .disabled
    }
}

@MainActor
@Observable
final class OnlineAudioCacheStore {
    private static let maxSingleFileBytes: Int64 = 256_000_000

    var limit: OnlineAudioCacheLimit {
        didSet {
            guard limit != oldValue else { return }
            defaults.set(limit.rawValue, forKey: AppDefaultsKey.onlineAudioCacheLimitMB)
            if !limit.isEnabled {
                Task { await clearCache() }
            } else {
                schedulePrune()
            }
        }
    }

    var allowsCellular: Bool {
        didSet {
            guard allowsCellular != oldValue else { return }
            defaults.set(allowsCellular, forKey: AppDefaultsKey.onlineAudioCacheCellular)
        }
    }

    private(set) var cachedBytes: Int64 = 0
    private(set) var isClearing = false
    private(set) var cachedSongs: [OnlineCachedSong] = []
    private(set) var artworkRevision = 0

    @ObservationIgnored private let root: URL
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var currentOwner: Int64?
    @ObservationIgnored private var pruneTask: Task<Void, Never>?
    @ObservationIgnored private var storageTask: Task<Void, Never>?
    @ObservationIgnored private var indexOwner: Int64?
    @ObservationIgnored private var indexEntries: [String: CacheIndexEntry] = [:]

    private struct CacheIndexEntry: Codable {
        var songID: Int64
        var title: String
        var artist: String
        var album: String
        var coverURL: URL?
        var duration: TimeInterval
        var quality: String?
        var byteCount: Int64
        var cachedAt: Date
    }

    init(directory: URL, defaults: UserDefaults = .standard) {
        self.root = directory
        self.defaults = defaults
        if let stored = defaults.object(forKey: AppDefaultsKey.onlineAudioCacheLimitMB) as? Int,
           let parsed = OnlineAudioCacheLimit(rawValue: stored) {
            self.limit = parsed
        } else {
            self.limit = .mb512
        }
        self.allowsCellular = defaults.object(forKey: AppDefaultsKey.onlineAudioCacheCellular) as? Bool ?? false
    }

    func open(owner: Int64) {
        currentOwner = owner
        let openedAt = Date()
        let root = self.root
        let accountDir = accountDirectory(owner)
        let audioDir = audioDirectory(owner)
        let byteLimit = limit.byteLimit
        enqueueStorage { [weak self] in
            let bytes = await Self.prepareOwnerStorage(
                root: root,
                accountDir: accountDir,
                audioDir: audioDir,
                byteLimit: byteLimit,
                stalePartialCutoff: openedAt
            )
            guard let self, self.currentOwner == owner else { return }
            self.cachedBytes = bytes
            self.reloadCachedSongs(owner: owner, audioDir: audioDir)
        }
    }

    func revoke() {
        pruneTask?.cancel()
        pruneTask = nil
    }

    func remove(owner: Int64) {
        if currentOwner == owner {
            currentOwner = nil
        }
        let accountDir = accountDirectory(owner)
        enqueueStorage { [weak self] in
            await Self.removeDirectory(accountDir)
            guard let self else { return }
            if self.indexOwner == owner {
                self.indexOwner = nil
                self.indexEntries = [:]
                self.cachedSongs = []
            }
            guard self.currentOwner == nil else { return }
            let bytes = await Self.directorySize(self.root)
            if self.currentOwner == nil {
                self.cachedBytes = bytes
            }
        }
    }

    func cachedFileURL(owner: Int64, songID: Int64, stream: NeteaseMusicStream) -> URL? {
        guard limit.isEnabled, let ext = Self.fileExtension(for: stream) else { return nil }
        let key = Self.cacheKey(songID: songID, quality: stream.quality, version: stream.contentVersion)
        let file = audioDirectory(owner).appendingPathComponent(key).appendingPathExtension(ext)
        guard Self.isUsableFile(file, expectedBytes: stream.byteCount) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        return file
    }

    /// Creates a single-channel streaming cache configuration shared directly by `FFmpegStreamPlayer`.
    /// No duplicate background download is spawned; playback and disk caching share the same HTTP stream.
    func makeStreamCacheConfiguration(
        owner: Int64,
        songID: Int64,
        stream: NeteaseMusicStream,
        isCellular: Bool,
        metadata: OnlineAudioCacheMetadata? = nil
    ) -> OnlineStreamCachePlan {
        guard limit.isEnabled, let ext = Self.fileExtension(for: stream) else {
            return OnlineStreamCachePlan(
                partialFileURL: nil,
                prefetchFullTrack: false,
                expectedByteCount: stream.byteCount,
                onComplete: nil
            )
        }

        let maxBytes = min(limit.byteLimit, Self.maxSingleFileBytes)
        if let expected = stream.byteCount, expected > maxBytes {
            return OnlineStreamCachePlan(
                partialFileURL: nil,
                prefetchFullTrack: false,
                expectedByteCount: stream.byteCount,
                onComplete: nil
            )
        }

        let prefetch = !isCellular || allowsCellular
        let key = Self.cacheKey(songID: songID, quality: stream.quality, version: stream.contentVersion)
        let partialDir = accountDirectory(owner).appendingPathComponent("Partial", isDirectory: true)
        let makePartialURL: @Sendable () -> URL = {
            partialDir.appendingPathComponent(UUID().uuidString + ".part")
        }
        let audioDir = audioDirectory(owner)
        let destination = audioDir.appendingPathComponent(key).appendingPathExtension(ext)
        let expectedBytes = stream.byteCount
        let expectedChecksum = stream.checksum
        let byteLimit = limit.byteLimit

        return OnlineStreamCachePlan(
            makePartialFileURL: makePartialURL,
            prefetchFullTrack: prefetch,
            expectedByteCount: expectedBytes,
            onComplete: { [weak self] completedPartialURL, size in
                Task { @MainActor [weak self] in
                    guard let self, self.currentOwner == owner, self.limit.isEnabled else {
                        try? FileManager.default.removeItem(at: completedPartialURL)
                        return
                    }
                    self.enqueueStorage { [weak self] in
                        guard let self, self.currentOwner == owner, self.limit.isEnabled else {
                            try? FileManager.default.removeItem(at: completedPartialURL)
                            return
                        }
                        let effectiveLimit = self.limit.byteLimit
                        let updatedBytes = await Self.commitCompletedPartial(
                            partialURL: completedPartialURL,
                            audioDir: audioDir,
                            destination: destination,
                            expectedBytes: expectedBytes,
                            expectedChecksum: expectedChecksum,
                            maxSingleFileBytes: min(effectiveLimit, Self.maxSingleFileBytes),
                            byteLimit: min(byteLimit, effectiveLimit),
                            reportedSize: size
                        )
                        if let updatedBytes, self.currentOwner == owner {
                            self.cachedBytes = updatedBytes
                            self.recordCompletedFile(owner: owner, audioDir: audioDir,
                                                     fileName: destination.lastPathComponent,
                                                     songID: songID, quality: stream.quality.rawValue,
                                                     metadata: metadata)
                        }
                    }
                }
            }
        )
    }

    func needsDisableConfirmation() async -> Bool {
        guard limit.isEnabled else { return false }
        let owner = currentOwner
        await refreshUsage()
        return owner != currentOwner || cachedBytes > 0
    }

    func refreshUsage() async {
        if let pending = storageTask {
            await pending.value
        }
        let targetDir = currentOwner.map(audioDirectory) ?? root
        let bytes = await Self.directorySize(targetDir)
        guard targetDir == (currentOwner.map(audioDirectory) ?? root) else { return }
        cachedBytes = bytes
    }

    func clearCache() async {
        guard !isClearing else { return }
        isClearing = true
        defer { isClearing = false }
        pruneTask?.cancel()
        pruneTask = nil
        let target = currentOwner.map(accountDirectory) ?? root
        let task = enqueueStorage { [weak self] in
            await Self.removeDirectory(target)
            guard let self else { return }
            self.cachedBytes = 0
            self.indexOwner = nil
            self.indexEntries = [:]
            self.cachedSongs = []
        }
        await task.value
    }

    var latestCachedSongPerSong: [OnlineCachedSong] {
        var seen = Set<Int64>()
        return cachedSongs.sorted { $0.cachedAt > $1.cachedAt }
            .filter { seen.insert($0.songID).inserted }
    }

    func cachedEntry(owner: Int64, songID: Int64) -> OnlineCachedSong? {
        guard limit.isEnabled, currentOwner == nil || currentOwner == owner else { return nil }
        if indexOwner == owner, let match = latestCachedSongPerSong.first(where: { $0.songID == songID }) {
            return match
        }
        let audioDir = audioDirectory(owner)
        let index = indexOwner == owner ? indexEntries : loadIndex(owner: owner)
        var best: OnlineCachedSong?
        for (fileName, entry) in index where entry.songID == songID {
            let file = audioDir.appendingPathComponent(fileName)
            guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true, let size = values.fileSize, size > 0 else { continue }
            let song = OnlineCachedSong(
                id: fileName, songID: entry.songID, title: entry.title, artist: entry.artist,
                album: entry.album, coverURL: entry.coverURL, duration: entry.duration,
                quality: entry.quality, byteCount: Int64(size), cachedAt: entry.cachedAt
            )
            if best == nil || song.cachedAt > best!.cachedAt { best = song }
        }
        return best
    }

    func cachedPlaybackResource(owner: Int64, songID: Int64) -> (url: URL, quality: String?)? {
        guard let entry = cachedEntry(owner: owner, songID: songID) else { return nil }
        let file = audioDirectory(owner).appendingPathComponent(entry.id)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return (file, entry.quality)
    }

    func cachedArtworkFileURL(owner: Int64, songID: Int64) -> URL? {
        guard limit.isEnabled, currentOwner == nil || currentOwner == owner else { return nil }
        let file = artworkFile(owner: owner, songID: songID)
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, (values.fileSize ?? 0) > 0 else { return nil }
        return file
    }

    func storeArtwork(data: Data, coverURL: URL?, owner: Int64, songID: Int64) async {
        guard limit.isEnabled, !data.isEmpty, currentOwner == nil || currentOwner == owner else { return }
        let artworkDir = artworkDirectory(owner)
        let file = artworkFile(owner: owner, songID: songID)
        let task = enqueueStorage { [weak self] in
            guard let self, self.limit.isEnabled, self.currentOwner == nil || self.currentOwner == owner else { return }
            do {
                try FileManager.default.createDirectory(at: artworkDir, withIntermediateDirectories: true)
                try data.write(to: file, options: .atomic)
            } catch {
                return
            }
            let wasOwner = self.indexOwner == owner
            var index = wasOwner ? self.indexEntries : self.loadIndex(owner: owner)
            var changed = false
            if let coverURL {
                for (fileName, entry) in index where entry.songID == songID && entry.coverURL != coverURL {
                    var updated = entry
                    updated.coverURL = coverURL
                    index[fileName] = updated
                    changed = true
                }
            }
            let audioDir = self.audioDirectory(owner)
            if wasOwner && !changed {
                self.artworkRevision &+= 1
            } else {
                if changed || !wasOwner { self.persistIndex(index, owner: owner) }
                self.publishCachedSongs(index: index, owner: owner, audioDir: audioDir)
                self.artworkRevision &+= 1
            }
        }
        await task.value
    }

    func removeCachedSongs(_ songIDs: Set<Int64>) async {
        guard let owner = currentOwner, !songIDs.isEmpty else { return }
        let audioDir = audioDirectory(owner)
        let task = enqueueStorage { [weak self] in
            guard let self, self.currentOwner == owner else { return }
            var index = self.indexOwner == owner ? self.indexEntries : self.loadIndex(owner: owner)
            for (fileName, entry) in Array(index) where songIDs.contains(entry.songID) {
                try? FileManager.default.removeItem(at: audioDir.appendingPathComponent(fileName))
                index.removeValue(forKey: fileName)
            }
            let remainingSongIDs = Set(index.values.map(\.songID))
            for songID in songIDs where !remainingSongIDs.contains(songID) {
                try? FileManager.default.removeItem(at: self.artworkFile(owner: owner, songID: songID))
            }
            self.persistIndex(index, owner: owner)
            self.publishCachedSongs(index: index, owner: owner, audioDir: audioDir)
            let bytes = await Self.directorySize(audioDir)
            if self.currentOwner == owner { self.cachedBytes = bytes }
        }
        await task.value
    }

    func refreshCachedSongs() async {
        guard let owner = currentOwner else {
            cachedSongs = []
            return
        }
        let audioDir = audioDirectory(owner)
        let task = enqueueStorage { [weak self] in
            guard let self, self.currentOwner == owner else { return }
            self.reloadCachedSongs(owner: owner, audioDir: audioDir)
        }
        await task.value
    }

    func recordCachedFileUse(owner: Int64, songID: Int64, stream: NeteaseMusicStream,
                             metadata: OnlineAudioCacheMetadata?) {
        guard limit.isEnabled, let metadata, let ext = Self.fileExtension(for: stream) else { return }
        let fileName = Self.cacheKey(songID: songID, quality: stream.quality, version: stream.contentVersion)
            + "." + ext
        let audioDir = audioDirectory(owner)
        let file = audioDir.appendingPathComponent(fileName)
        guard Self.isUsableFile(file, expectedBytes: stream.byteCount) else { return }
        enqueueStorage { [weak self] in
            guard let self, self.currentOwner == owner else { return }
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = Int64(values?.fileSize ?? 0)
            var index = self.indexOwner == owner ? self.indexEntries : self.loadIndex(owner: owner)
            if let existing = index[fileName], existing.songID == songID,
               existing.title == metadata.title, existing.artist == metadata.artist,
               existing.album == metadata.album, existing.coverURL == metadata.coverURL,
               existing.quality == stream.quality.rawValue, existing.byteCount == size {
                self.publishCachedSongs(index: index, owner: owner, audioDir: audioDir)
                return
            }
            let cachedAt = index[fileName]?.cachedAt ?? values?.contentModificationDate ?? Date()
            index[fileName] = CacheIndexEntry(
                songID: songID, title: metadata.title, artist: metadata.artist, album: metadata.album,
                coverURL: metadata.coverURL, duration: metadata.duration,
                quality: stream.quality.rawValue, byteCount: size, cachedAt: cachedAt
            )
            self.persistIndex(index, owner: owner)
            self.publishCachedSongs(index: index, owner: owner, audioDir: audioDir)
        }
    }

    // MARK: - Private

    @discardableResult
    private func enqueueStorage(_ operation: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = storageTask
        let task = Task { @MainActor in
            await previous?.value
            await operation()
        }
        storageTask = task
        return task
    }

    private func schedulePrune() {
        pruneTask?.cancel()
        guard let owner = currentOwner else { return }
        let audioDir = audioDirectory(owner)
        let byteLimit = limit.byteLimit
        pruneTask = enqueueStorage { [weak self] in
            guard !Task.isCancelled else { return }
            let bytes = await Self.pruneDirectory(audioDir, byteLimit: byteLimit, preserving: nil)
            guard !Task.isCancelled, let self, self.currentOwner == owner else { return }
            self.cachedBytes = bytes
            self.reloadCachedSongs(owner: owner, audioDir: audioDir)
        }
    }

    private func indexURL(owner: Int64) -> URL {
        accountDirectory(owner).appendingPathComponent("CacheIndex.json", isDirectory: false)
    }

    private func loadIndex(owner: Int64) -> [String: CacheIndexEntry] {
        guard let data = try? Data(contentsOf: indexURL(owner: owner)),
              let index = try? JSONDecoder().decode([String: CacheIndexEntry].self, from: data) else { return [:] }
        return index
    }

    private func persistIndex(_ index: [String: CacheIndexEntry], owner: Int64) {
        guard let data = try? JSONEncoder().encode(index) else { return }
        try? FileManager.default.createDirectory(at: accountDirectory(owner), withIntermediateDirectories: true)
        try? data.write(to: indexURL(owner: owner), options: .atomic)
    }

    private func reloadCachedSongs(owner: Int64, audioDir: URL) {
        let index = loadIndex(owner: owner)
        publishCachedSongs(index: index, owner: owner, audioDir: audioDir)
    }

    private func publishCachedSongs(index: [String: CacheIndexEntry], owner: Int64, audioDir: URL) {
        var index = index
        var songs: [OnlineCachedSong] = []
        songs.reserveCapacity(index.count)
        for (fileName, entry) in index {
            let file = audioDir.appendingPathComponent(fileName)
            guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true, let size = values.fileSize, size > 0 else {
                index.removeValue(forKey: fileName)
                continue
            }
            songs.append(OnlineCachedSong(
                id: fileName, songID: entry.songID, title: entry.title, artist: entry.artist,
                album: entry.album, coverURL: entry.coverURL, duration: entry.duration,
                quality: entry.quality, byteCount: Int64(size), cachedAt: entry.cachedAt
            ))
        }
        if indexOwner == owner {
            if index.count != indexEntries.count { persistIndex(index, owner: owner) }
        } else {
            persistIndex(index, owner: owner)
        }
        indexOwner = owner
        indexEntries = index
        cachedSongs = songs.sorted { $0.cachedAt > $1.cachedAt }
    }

    private func recordCompletedFile(owner: Int64, audioDir: URL, fileName: String, songID: Int64,
                                     quality: String?, metadata: OnlineAudioCacheMetadata?) {
        guard let metadata else {
            reloadCachedSongs(owner: owner, audioDir: audioDir)
            return
        }
        let file = audioDir.appendingPathComponent(fileName)
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize, size > 0 else {
            reloadCachedSongs(owner: owner, audioDir: audioDir)
            return
        }
        var index = indexOwner == owner ? indexEntries : loadIndex(owner: owner)
        index[fileName] = CacheIndexEntry(
            songID: songID, title: metadata.title, artist: metadata.artist, album: metadata.album,
            coverURL: metadata.coverURL, duration: metadata.duration,
            quality: quality, byteCount: Int64(size), cachedAt: Date()
        )
        persistIndex(index, owner: owner)
        publishCachedSongs(index: index, owner: owner, audioDir: audioDir)
    }

    private func accountDirectory(_ owner: Int64) -> URL {
        root.appendingPathComponent(String(owner), isDirectory: true)
    }

    private func audioDirectory(_ owner: Int64) -> URL {
        accountDirectory(owner).appendingPathComponent("Audio", isDirectory: true)
    }

    private func artworkDirectory(_ owner: Int64) -> URL {
        accountDirectory(owner).appendingPathComponent("Artwork", isDirectory: true)
    }

    private func artworkFile(owner: Int64, songID: Int64) -> URL {
        artworkDirectory(owner).appendingPathComponent("\(songID).img")
    }

    nonisolated static func cacheKey(songID: Int64, quality: NeteaseMusicQuality, version: String?) -> String {
        let raw = "\(songID):\(version ?? quality.rawValue)"
        return SHA256.hash(data: Data(raw.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func fileExtension(for stream: NeteaseMusicStream) -> String? {
        let candidate = (stream.fileExtension ?? stream.url.pathExtension).lowercased()
        if candidate == "mp4" { return "m4a" }
        if ["flac", "mp3", "m4a", "aac", "wav"].contains(candidate) { return candidate }
        return nil
    }

    nonisolated private static func isUsableFile(_ url: URL, expectedBytes: Int64?) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              let size = values.fileSize, size > 0 else { return false }
        if let expectedBytes, expectedBytes > 0 {
            return Int64(size) == expectedBytes
        }
        return true
    }

    @concurrent
    private static func prepareOwnerStorage(
        root: URL,
        accountDir: URL,
        audioDir: URL,
        byteLimit: Int64,
        stalePartialCutoff: Date
    ) async -> Int64 {
        let manager = FileManager.default
        if let entries = try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            for entry in entries where entry.standardizedFileURL != accountDir.standardizedFileURL {
                try? manager.removeItem(at: entry)
            }
        }
        try? manager.removeItem(at: accountDir.appendingPathComponent("Pending", isDirectory: true))
        let partialDir = accountDir.appendingPathComponent("Partial", isDirectory: true)
        if let stalePartials = try? manager.contentsOfDirectory(
            at: partialDir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            for entry in stalePartials {
                let modified = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                if modified < stalePartialCutoff {
                    try? manager.removeItem(at: entry)
                }
            }
        }
        if byteLimit <= 0 {
            try? manager.removeItem(at: audioDir)
            try? manager.removeItem(at: audioDir.deletingLastPathComponent().appendingPathComponent("Artwork", isDirectory: true))
            return 0
        }
        return await pruneDirectory(audioDir, byteLimit: byteLimit, preserving: nil)
    }

    @concurrent
    private static func commitCompletedPartial(
        partialURL: URL,
        audioDir: URL,
        destination: URL,
        expectedBytes: Int64?,
        expectedChecksum: String?,
        maxSingleFileBytes: Int64,
        byteLimit: Int64,
        reportedSize: Int64
    ) async -> Int64? {
        let manager = FileManager.default
        guard manager.fileExists(atPath: partialURL.path) else { return nil }
        defer { try? manager.removeItem(at: partialURL) }
        do {
            let values = try partialURL.resourceValues(forKeys: [.fileSizeKey])
            let actualSize = Int64(values.fileSize ?? 0)
            guard actualSize > 0, actualSize <= maxSingleFileBytes else {
                return nil
            }
            if reportedSize > 0, actualSize != reportedSize {
                return nil
            }
            if let expectedBytes, expectedBytes > 0, actualSize != expectedBytes {
                return nil
            }
            if let expectedChecksum {
                let digest = try md5Digest(of: partialURL)
                guard digest == expectedChecksum else {
                    return nil
                }
            }
            try manager.createDirectory(at: audioDir, withIntermediateDirectories: true)
            let stagedURL = audioDir.appendingPathComponent(".\(UUID().uuidString).tmp")
            defer { try? manager.removeItem(at: stagedURL) }
            do {
                try manager.moveItem(at: partialURL, to: stagedURL)
            } catch {
                try manager.copyItem(at: partialURL, to: stagedURL)
            }
            try? manager.setAttributes([.modificationDate: Date()], ofItemAtPath: stagedURL.path)
            _ = try manager.replaceItemAt(destination, withItemAt: stagedURL)
            return await pruneDirectory(audioDir, byteLimit: byteLimit, preserving: destination)
        } catch {
            return nil
        }
    }

    nonisolated private static func md5Digest(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = Insecure.MD5()
        while let chunk = try handle.read(upToCount: 256 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    @concurrent
    private static func pruneDirectory(_ directory: URL, byteLimit: Int64, preserving protectedFile: URL?) async -> Int64 {
        let manager = FileManager.default
        guard let urls = try? manager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }

        struct Entry {
            let url: URL
            let size: Int64
            let modified: Date
        }

        var entries: [Entry] = []
        var total: Int64 = 0
        for url in urls {
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
                  values.isRegularFile == true,
                  let size = values.fileSize else { continue }
            let size64 = Int64(size)
            total += size64
            entries.append(Entry(url: url, size: size64, modified: values.contentModificationDate ?? .distantPast))
        }

        guard byteLimit > 0 else {
            for entry in entries {
                try? manager.removeItem(at: entry.url)
            }
            return 0
        }

        if total > byteLimit {
            let sorted = entries.sorted { $0.modified < $1.modified }
            let protectedPath = protectedFile?.standardizedFileURL.path
            for entry in sorted where total > byteLimit {
                if let protectedPath, entry.url.standardizedFileURL.path == protectedPath { continue }
                try? manager.removeItem(at: entry.url)
                total -= entry.size
            }
        }
        return max(0, total)
    }

    @concurrent
    private static func directorySize(_ directory: URL) async -> Int64 {
        directorySizeSync(directory)
    }

    nonisolated private static func directorySizeSync(_ directory: URL) -> Int64 {
        let manager = FileManager.default
        guard let enumerator = manager.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }

        var total: Int64 = 0
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true,
                  let size = values.fileSize else { continue }
            total += Int64(size)
        }
        return total
    }

    @concurrent
    private static func removeDirectory(_ directory: URL) async {
        try? FileManager.default.removeItem(at: directory)
    }
}
