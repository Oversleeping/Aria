import FrontAMNavigation
import FrontAMPlayer
import SwiftUI
import UIKit

@MainActor
extension AppContainer {
    func playerActions(navigate: @escaping (LibraryRoute, LibraryNavigationPreview?) -> Void,
                       openAudioQualitySettings: (() -> Void)?,
                       openComments: @escaping (SongCommentsRequest) -> Void) -> PlayerActions {
        let openRoute: (LibraryRoute) -> Void = { navigate($0, nil) }
        return PlayerActions(
            isFavorite: { id in self.playerNavigationSong(id: id).map(self.resolvingFavorite)?.isFavorite == true },
            toggleFavorite: { id in
                guard let song = self.playerNavigationSong(id: id) else {
                    if OnlineSongIdentity.hasReservedPrefix(id), LibraryNetworkAccess.allowOnlineAction() {
                        self.toasts.show(.error("请登录原网易云账号后重试"))
                    }
                    return
                }
                self.songLibrary.setFavorite(id, !self.resolvingFavorite(song).isFavorite)
            },
            addToPlaylist: { id in
                guard let song = self.playerNavigationSong(id: id) else { return }
                if let prepareSongForLibraryAction = self.prepareSongForLibraryAction {
                    guard let prepared = prepareSongForLibraryAction(song) else { return }
                    self.playlistLibrary.pendingAddition = .init(songs: [prepared])
                } else { self.playlistLibrary.pendingAddition = .init(songs: [song]) }
            },
            openAlbum: { id in
                guard let song = self.playerNavigationSong(id: id) else { return }
                self.songActions.openAlbum(song) { route in navigate(route, self.songAlbumPreview(song, route: route)) }
            },
            openArtist: { id in
                guard let song = self.playerNavigationSong(id: id) else { return }
                if let ref = song.artistReferences.first(where: { (CatalogRouteIdentity.parseArtistID($0.id) ?? 0) > 0 }) { openRoute(.artist(ref.id)) }
                else if song.isNeteaseCatalogSong || self.catalog.downloadedOnlineSongID?(id) != nil {
                    guard NeteaseSongPayload.realText(song.artist) != nil else { return }
                    self.catalog.openSongArtist?(song, nil, openRoute)
                }
                else if let route = self.localArtistRoutes(for: song).first?.route { openRoute(route) }
            }, artistNames: { id in
                guard let song = self.playerNavigationSong(id: id) else { return [] }
                let refs = song.artistReferences
                    .filter { (CatalogRouteIdentity.parseArtistID($0.id) ?? 0) > 0 }
                    .map(\.name)
                if !refs.isEmpty { return refs }
                if song.isNeteaseCatalogSong || self.catalog.downloadedOnlineSongID?(id) != nil {
                    return NeteaseSongPayload.realText(song.artist).map { [$0] } ?? []
                }
                return self.localArtistRoutes(for: song).map(\.name)
            }, openNamedArtist: { id, name in
                guard let song = self.playerNavigationSong(id: id) else { return }
                guard NeteaseSongPayload.realText(name) != nil else { return }
                if let ref = song.artistReferences.first(where: {
                    (CatalogRouteIdentity.parseArtistID($0.id) ?? 0) > 0 && $0.name == name
                }) { openRoute(.artist(ref.id)) }
                else if song.isNeteaseCatalogSong || self.catalog.downloadedOnlineSongID?(id) != nil { self.catalog.openSongArtist?(song, name, openRoute) }
                else if let route = self.localArtistRoutes(for: song).first(where: { $0.name == name })?.route { openRoute(route) }
            }, prepareFavoriteFeedback: { LibraryHaptics.prepareSuccess() }, feedback: { LibraryHaptics.success() }, notify: { self.toasts.show(LibraryToast($0)) }, completesFavoriteSynchronously: { id in
                guard let song = self.visibleLibrarySong(id: id) else { return false }
                return !self.favoriteRequiresAccount(song)
            }, audioQuality: { id in
                guard self.player.hasCurrent, self.player.current.id == id else { return nil }
                let downloadedPath = self.songLibrary.downloadedFileID?(id)
                let isDownloaded = self.player.displaysDownloadedQuality(fileExists: downloadedPath != nil)
                if isDownloaded || !self.player.current.isOnline {
                    let fileURL: URL? = if self.player.isPlayingDownloadedResource, let loadedURL = self.player.loadedAudioFileURL {
                        loadedURL
                    } else if let downloadedPath {
                        self.runtime.root.appending(path: downloadedPath)
                    } else if !self.player.current.isOnline {
                        self.runtime.root.appending(path: id)
                    } else {
                        nil
                    }
                    let qualityTitle = self.player.actualQuality.flatMap { NeteaseMusicQuality(rawValue: $0)?.title }
                    let detail = isDownloaded ? (qualityTitle.map { "已下载 · \($0)" } ?? "已下载") : nil
                    if let fileURL, let localQuality = PlayerAudioQuality.localFile(fileURL, detail: detail) {
                        return localQuality
                    }
                    if isDownloaded {
                        return PlayerAudioQuality(title: qualityTitle ?? "已下载",
                                                  detail: qualityTitle != nil ? "已下载" : nil,
                                                  kind: .localFile)
                    }
                    return nil
                }
                guard let value = self.player.actualQuality,
                      let quality = NeteaseMusicQuality(rawValue: value) else { return nil }
                let kind: PlayerAudioQuality.Kind = switch quality {
                    case .standard: .standard
                    case .high: .high
                    case .lossless: .lossless
                    case .hiRes: .hiRes
                }
                return PlayerAudioQuality(title: quality.title, kind: kind)
            }, openAudioQualitySettings: openAudioQualitySettings,
               openComments: { track in
                guard let song = self.playerResolvedSong(id: track.id),
                      let request = self.songCommentsRequest(for: song) else { return }
                openComments(request)
            }, canOpenComments: { track in
                guard let song = self.playerResolvedSong(id: track.id) else { return false }
                return self.songCommentsRequest(for: song) != nil
            }, playSimilar: { track in
                guard let song = self.playerResolvedSong(id: track.id) else { return }
                self.playSimilarSongs?(song)
            }, canPlaySimilar: { track in
                guard let song = self.playerResolvedSong(id: track.id) else { return false }
                return self.supportsSimilarSongs?(song) == true
            })
    }

    private func playerResolvedSong(id: String) -> LibrarySongItem? {
        if let song = playerNavigationSong(id: id) { return song }
        if let queued = player.occurrences.first(where: { $0.song.id == id })?.song { return queued }
        if let historical = player.playbackHistory.first(where: { $0.song.id == id })?.song { return historical }
        return nil
    }

    private func songCommentsRequest(for song: LibrarySongItem) -> SongCommentsRequest? {
        guard let songID = song.onlineSongID ?? catalog.downloadedOnlineSongID?(song.id), songID > 0 else { return nil }
        return SongCommentsRequest(songID: songID, title: song.title, artist: song.artist)
    }

    private func collection(_ route: LibraryRoute) -> (title: String, songs: [LibrarySongItem])? {
        switch route {
        case .album(let id): albumDetail(id).map { ($0.title, $0.songs) }
        case .playlist(let id): playlistDetail(id).map { ($0.title, $0.songs) }
        case .artist(let id): (id, songs.filter { $0.albumArtist == id })
        case .libraryArtistAlbum(let artist, let album): libraryArtistAlbum(artist, albumID: album).map { ($0.title, $0.songs) }
        default: nil
        }
    }

    func playbackCollection(_ route: LibraryRoute) -> PlaybackCollectionReference? {
        switch route {
        case .album(let id):
            guard let detail = albumDetail(id) else { return nil }
            return .init(kind: .localAlbum, id: id, ownerID: nil, title: detail.title)
        case .playlist(let id), .downloadedPlaylist(let id):
            guard let item = playlistLibrary.playlist(id) else { return nil }
            if item.isSystem { return .init(kind: .favorites, id: id, ownerID: playbackAccountID, title: item.title) }
            return .init(kind: item.sourceOwnerID == nil ? .localPlaylist : .onlinePlaylist,
                         id: id, ownerID: item.sourceOwnerID, title: item.title)
        default: return nil
        }
    }

    func withCollection(_ route: LibraryRoute, beforeLoading: () -> Void = {},
                        perform: @escaping @MainActor ((title: String, songs: [LibrarySongItem])) -> Void) {
        guard let current = collection(route) else { return }
        guard case .playlist(let id) = route, let item = playlistLibrary.playlist(id),
              !item.isDownloadedSnapshot,
              item.sourceOwnerID != nil || playlistLibrary.onlineHasMore.contains(id) || (item.isSystem && playbackAccountID != nil),
              !playlistLibrary.loadedOnlinePlaylistIDs.contains(id) || playlistLibrary.onlineHasMore.contains(id) else {
            perform(current)
            return
        }
        if LibraryNetworkAccess.isOffline {
            let available = current.songs.filter { player.canPlayOffline($0) }
            guard !available.isEmpty else {
                _ = LibraryNetworkAccess.allowOnlineAction()
                return
            }
            perform((current.title, available))
            return
        }
        let owner = item.sourceOwnerID
        let accountID = playbackAccountID
        let complete = playlistLibrary.completeOnlinePlaylist
        let load = playlistLibrary.loadOnlinePlaylist
        guard complete != nil || load != nil else {
            toasts.show(.error("请登录网易云账号后重试"))
            return
        }
        beforeLoading()
        Task {
            let completed: Bool
            if let complete { completed = await complete(id) }
            else {
                await load?(id)
                completed = playlistLibrary.loadedOnlinePlaylistIDs.contains(id)
            }
            guard !Task.isCancelled, playlistLibrary.playlist(id)?.sourceOwnerID == owner,
                  playbackAccountID == accountID else { return }
            if let error = playlistLibrary.onlineErrors[id] {
                toasts.show(.error(error))
                return
            }
            guard completed, !playlistLibrary.onlineHasMore.contains(id),
                  !playlistLibrary.loadingPlaylistIDs.contains(id), let value = collection(route) else {
                toasts.show(.error("播放列表尚未完整加载，请重试"))
                return
            }
            perform(value)
        }
    }

    var menuActions: CollectionMenuActions {
        CollectionMenuActions(
            play: { route, shuffled in
                if self.catalog.handles(route) { self.catalog.actions.play(route, shuffled); return }
                var acknowledged = false
                self.withCollection(route, beforeLoading: {
                    LibraryHaptics.impact()
                    acknowledged = true
                }) { collection in
                    self.player.requestPlay(collection.songs, from: collection.title, shuffled: shuffled,
                                            collection: self.playbackCollection(route), givesFeedback: !acknowledged)
                }
            },
            playNext: { route in
                if self.catalog.handles(route) { self.catalog.actions.playNext(route); return }
                self.withCollection(route) { collection in
                    guard !collection.songs.isEmpty else { return }
                    self.player.insertNext(collection.songs)
                    self.toasts.show(.playingNext)
                }
            },
            playLater: { route in
                if self.catalog.handles(route) { self.catalog.actions.playLater(route); return }
                self.withCollection(route) { collection in
                    guard !collection.songs.isEmpty else { return }
                    self.player.appendLater(collection.songs)
                    self.toasts.show(.addedToQueue)
                }
            },
            toggleFavorite: { route in
                if self.catalog.handles(route) { self.catalog.actions.toggleFavorite(route); return }
                switch route {
                case .playlist(let id):
                    self.playlistLibrary.toggleFavorite(id)
                case .album(let id): self.favoriteAlbums.toggle(id)
                case .artist(let id): self.favoriteArtists.toggle(id)
                case .libraryArtist(let id): self.toggleLibraryArtistFavorite(id)
                default: break
                }
            },
            usesHostDeletionConfirmation: { route in
                guard case .playlist(let id) = route else { return false }
                return self.playlistLibrary.playlist(id)?.isAccountEditable == true
            },
            usesManagedCollectionActions: CatalogRouteIdentity.isCatalogID,
            togglePin: { route in
                switch route {
                case .playlist(let id):
                    self.playlistLibrary.togglePin(id)
                case .album(let id): self.pinnedAlbums.toggle(id)
                case .libraryArtist(let id):
                    guard let artist = self.libraryArtist(id) else { return }
                    self.artistPreferences.togglePin(id, name: artist.name, owner: self.libraryArtistOwner)
                default: break
                }
            },
            addToPlaylist: { route in
                if self.catalog.handles(route) { self.catalog.actions.addToPlaylist(route); return }
                self.withCollection(route) { collection in
                    self.playlistLibrary.pendingAddition = .init(songs: collection.songs)
                }
            },
            playbackSource: { self.player.isPlaying ? self.player.sourceTitle : nil },
            requestMove: { self.playlistLibrary.pendingMove = self.playlistLibrary.playlist($0) },
            showsPlaylistEditingActions: { id in
                if self.playlistLibrary.canDeleteDownloaded(id) { return false }
                if case .account = PlaylistRouteIdentity(id) { return self.playlistLibrary.playlist(id)?.isAccountEditable == true }
                return true
            },
            canDelete: { route in
                if self.catalog.handles(route) { return false }
                return switch route {
                case .playlist(let id): self.playlistLibrary.playlist(id)?.isAccountEditable == true || self.playlistLibrary.canDelete(id) || self.playlistLibrary.canUnsubscribe(id) || self.playlistLibrary.canDeleteDownloaded(id)
                case .album: true
                default: false
                }
            },
            isDownloaded: { route in
                if let value = self.collectionDownloads.downloadedState?(route) { return value }
                if case .album(let id) = route { return self.isAlbumDownloaded(id) }
                return false
            },
            edit: { route in
                guard case .playlist(let id) = route else { return }
                self.playlistLibrary.pendingEdit = self.playlistLibrary.playlist(id)
            },
            requestDelete: { route in
                guard case .playlist(let id) = route else { return }
                self.playlistLibrary.pendingDeletion = self.playlistLibrary.playlists.first { $0.id == id }
            },
            delete: { route in
                switch route {
                case .playlist(let id):
                    if !self.playlistLibrary.canUnsubscribe(id) { LibraryHaptics.mediumImpact() }
                    if self.playlistLibrary.playlist(id)?.isAccountEditable == true {
                        self.playlistLibrary.pendingDeletion = self.playlistLibrary.playlist(id)
                    } else { self.playlistLibrary.deletePlaylist(id) }
                case .album(let id):
                    LibraryHaptics.mediumImpact()
                    let removed = self.albumSongs(id)
                    self.deletedAlbums.insert(id)
                    self.removeDeletedSongReferences(removed)
                    self.pinnedAlbums.remove(id)
                default: break
                }
            },
            notify: { self.toasts.show($0) },
            defersQueueNotice: true,
            removeDownload: { route in
                if self.collectionDownloads.remove?(route) == true { return }
                if case .album(let id) = route { self.downloads.requestRemoval(self.albumSongs(id)) }
            },
            download: { route in
                if self.collectionDownloads.download?(route) == true { return }
                if case .album(let id) = route { self.downloads.download(self.albumSongs(id)) }
            },
            canDownload: { self.collectionDownloads.canDownload?($0) ?? false },
            canRemoveDownload: { self.collectionDownloads.canRemoveDownload?($0) ?? false },
            stopDownload: { route in
                if case .album(let id) = route, !CatalogRouteIdentity.isCatalogID(id) {
                    self.downloads.stop(self.albumSongs(id))
                } else {
                    self.collectionDownloads.stop?(route)
                }
            },
            downloads: downloads
        )
    }

    func favoriteRequiresAccount(_ song: LibrarySongItem) -> Bool {
        song.isOnline || song.displaySource.isCatalogGuest || catalog.downloadedOnlineSongID?(song.id) != nil
    }

    private var songActions: SongMenuActions {
        SongMenuActions(
            downloads: downloads,
            play: { songs, index, source in self.player.requestPlay(songs, startingAt: index, from: source, givesFeedback: false) },
            playNext: { self.player.insertNext([$0]) },
            toggleFavorite: { self.songLibrary.setFavorite($0.id, !self.resolvingFavorite($0).isFavorite) },
            removeFromFavorites: { self.songLibrary.setFavorite($0.id, false) },
            togglePin: { self.songLibrary.togglePin($0.id) },
            addToPlaylist: { song in
                if let prepareSongForLibraryAction = self.prepareSongForLibraryAction {
                    guard let prepared = prepareSongForLibraryAction(song) else { return }
                    self.playlistLibrary.pendingAddition = .init(songs: [prepared])
                } else { self.playlistLibrary.pendingAddition = .init(songs: [song]) }
            },
            playLater: { self.player.appendLater([$0]) },
            delete: { song in
                self.songLibrary.delete(song.id)
                self.removeDeletedSongReferences([song])
            },
            playbackSource: { self.player.isPlaying ? self.player.sourceTitle : nil },
            albumPreview: songAlbumPreview,
            openAlbum: { song, open in
                if let albumID = song.onlineAlbumID, albumID > 0 { open(.album(song.albumID)) }
                else if song.isNeteaseCatalogSong || self.catalog.downloadedOnlineSongID?(song.id) != nil { self.catalog.openSongAlbum?(song, open) }
                else if !LibraryMetadataPlaceholder.isMissing(song.album) { open(.album(song.albumID)) }
            },
            openArtist: { song, open in
                if let ref = song.artistReferences.first(where: { (CatalogRouteIdentity.parseArtistID($0.id) ?? 0) > 0 }) { open(.artist(ref.id)) }
                else if song.isNeteaseCatalogSong || self.catalog.downloadedOnlineSongID?(song.id) != nil {
                    guard NeteaseSongPayload.realText(song.artist) != nil else { return }
                    self.catalog.openSongArtist?(song, nil, open)
                }
            },
            notify: { self.toasts.show($0) },
            isAsynchronousFavorite: favoriteRequiresAccount,
            playSimilar: { self.playSimilarSongs?($0) },
            supportsSimilarSongs: { self.supportsSimilarSongs?($0) == true }
        )
    }

    private func removeDeletedSongReferences(_ songs: [LibrarySongItem]) {
        let local = Set(songs.filter { !favoriteRequiresAccount($0) }.map(\.id))
        playlistLibrary.removeSongsEverywhere(Set(songs.map(\.id)), removingLocalAnchors: local)
    }

    func songActions(for route: LibraryRoute) -> SongMenuActions {
        var actions = songActions
        actions.play = { songs, index, source in
            self.player.requestPlay(songs, startingAt: index, from: source, collection: self.playbackCollection(route), givesFeedback: false)
        }
        actions.playAfterPreparation = actions.play
        switch route {
        case .downloadedAlbum, .downloadedPlaylist, .downloadedCategory(.songs):
            actions.openAlbum = { song, open in
                guard self.downloadedAlbumDetail(song.albumID) != nil else { return }
                open(.downloadedAlbum(song.albumID))
            }
            actions.openArtist = { song, open in
                if let artist = self.downloadedArtists.first(where: { entry in entry.songs.contains { $0.id == song.id } }) {
                    open(.downloadedArtist(artist.id))
                }
            }
            actions.albumPreview = { _, route in
                guard case .downloadedAlbum(let id) = route, let detail = self.downloadedAlbumDetail(id) else { return nil }
                return LibraryNavigationPreview(route: route, ownerID: nil, title: detail.title, subtitle: detail.subtitle,
                                                artwork: detail.artwork, albumBackdrop: detail.albumBackdrop)
            }
        default: break
        }
        return actions
    }

    var app: some View {
        let playableOffline = player.hasOfflineCurrentSong || (player.hasCurrent && !player.current.isOnline)
        let showRestoredTrack = runtime.isInitialPresentationReady && (runtime.isInitialPlaybackReady || playableOffline)
        return AppShell(library: { [self] in
            LocalLibraryHome(container: self)
        }, detailDestination: { AnyView(LocalDestination(container: self, route: $0)) }, nowPlaying: player, playlistLibrary: playlistLibrary, toasts: toasts,
           referencePlayer: referencePlayer, referenceLibrary: referenceLibrary, makePlayerActions: playerActions,
           isInitialContentReady: showRestoredTrack, libraryRuntime: runtime, libraryPath: launchPath,
           isPlayerPresented: ["nowplaying", "paused", "queue"].contains(launchPage),
           playlistEditorSongs: { self.allSongs })
        .environment(\.frontAMPlaylistEditorInitialText, playlistEditorInitialText)
        .environment(\.libraryDownloads, downloads)
        .environment(\.collectionMenuActions, menuActions)
        .environment(\.songMenuActions, songActions)
        .environment(\.songRowPlayback, player)
        .environment(\.musicPickerSource, musicPickerSource)
    }

    private var playlistEditorInitialText: (title: String, description: String)? {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-mockDescription"), index + 1 < arguments.count {
            return ("2", arguments[index + 1])
        }
        #endif
        return nil
    }

    func playSongs(_ songs: [LibrarySongItem], shuffled: Bool) {
        player.requestPlay(songs, from: "歌曲", shuffled: shuffled)
    }

    func playAlbums(_ ids: [String], shuffled: Bool) {
        if LibraryNetworkAccess.isOffline, ids.contains(where: CatalogRouteIdentity.isCatalogID) {
            let albums = Set(ids)
            let tracks = songs.filter { albums.contains($0.albumID) }.sorted(by: LibrarySongItem.albumOrder)
            guard !tracks.isEmpty else { _ = LibraryNetworkAccess.allowOnlineAction(); return }
            player.requestPlay(tracks, from: "专辑", shuffled: shuffled)
            return
        }
        if ids.contains(where: CatalogRouteIdentity.isCatalogID) {
            LibraryHaptics.impact()
            Task {
                do {
                    var songs: [LibrarySongItem] = []
                    for id in ids {
                        if CatalogRouteIdentity.isCatalogID(id), let load = catalog.loadAlbumSongs { songs += try await load(id) }
                        else { songs += albumDetail(id)?.songs ?? [] }
                    }
                    player.requestPlay(songs, from: "专辑", shuffled: shuffled, givesFeedback: false)
                } catch is CancellationError { } catch { toasts.show(.error(error.localizedDescription)) }
            }
            return
        }
        let tracks = ids.flatMap { albumDetail($0)?.songs ?? [] }
        player.requestPlay(tracks, from: "专辑", shuffled: shuffled)
    }

    @ViewBuilder fileprivate func destination(_ route: LibraryRoute) -> some View {
        switch route {
        case .category(.downloaded):
            DownloadedLibraryView(albums: downloadedAlbumRows, storageError: downloads.storageRestoreError,
                                  retryStorage: downloads.retryStorageRestore.map { retry in { Task { await retry() } } })
                .libraryRootAccountButton()
                .libraryRootLargeTitle()
                .environment(\.collectionMenuActions, downloadedMenuActions)
        case .downloadedCategory(.songs):
            SongsListView(songs: downloadedSongs, playAll: playSongs)
                .environment(\.songMenuActions, songActions(for: route))
        case .downloadedCategory(.albums):
            AlbumsGridView(albums: downloadedAlbumRows, playAll: { ids, shuffled in
                let tracks = self.downloadedAlbumSongs(ids)
                self.player.requestPlay(tracks, from: "专辑", shuffled: shuffled)
            })
            .environment(\.collectionMenuActions, downloadedMenuActions)
        case .downloadedCategory(.artists):
            ArtistsListView(artists: downloadedArtists, downloadedOnly: true)
        case .downloadedCategory(.playlists):
            PlaylistsListView(library: playlistLibrary, downloadedItems: downloadedPlaylists)
                .environment(\.collectionMenuActions, downloadedMenuActions)
        case .downloadedAlbum(let id):
            if let detail = downloadedAlbumDetail(id) {
                CollectionDetailView(detail: detail)
                    .environment(\.collectionMenuActions, downloadedMenuActions)
            } else { ContentUnavailableView("专辑已不可用", systemImage: "square.stack") }
        case .downloadedPlaylist(let id):
            let tracks = downloadedPlaylistSongs(id)
            RadarPlaylistDetailScope(
                playlistID: id,
                library: playlistLibrary,
                fallbackTheme: nil,
                disabled: false
            ) {
                PlaylistDetailView(playlistID: id, library: self.playlistLibrary, songs: [],
                                   loadsOnlineDetailOnAppearance: false, downloadedTracks: tracks)
                    .environment(\.collectionMenuActions, self.downloadedMenuActions)
            }
        case .downloadedArtist(let id):
            if let artist = downloadedArtists.first(where: { $0.id == id }) {
                LibraryArtistDetailView(artist: artist, beginPlay: { shuffled in
                    self.player.requestPlay(artist.songs, from: artist.name, shuffled: shuffled)
                    return nil
                }, downloadedOnly: true)
                    .environment(\.collectionMenuActions, downloadedMenuActions)
            } else { ContentUnavailableView("艺人已不可用", systemImage: "music.microphone") }
        case .downloadedCategory(.downloaded), .downloadedCategory(.cached): EmptyView()
        case .category(.songs):
            LocalFavoritesDetail(container: self)
                .environment(\.songMenuActions, songActions(for: .playlist("favorites")))
        case .category(.cached):
            LocalCachedSongsDetail(container: self)
        case .category(.albums): AlbumsGridView(albums: albums.map(withPinState), playAll: playAlbums)
        case .category(.artists): ArtistsListView(artists: libraryArtists)
        case .category(.playlists): PlaylistsListView(library: playlistLibrary)
        case .playlistFolder(let id): PlaylistsListView(library: playlistLibrary, folderID: id)
        case .album(let id): albumDetail(id).map { CollectionDetailView(detail: $0) }
        case .libraryArtist(let id):
            if let artist = libraryArtist(id) {
                LibraryArtistDetailView(artist: artist, beginPlay: { self.playLibraryArtist(id, shuffled: $0) },
                    isCatalogAlbum: { CatalogRouteIdentity.parseAlbumID($0) != nil })
            } else {
                ContentUnavailableView("艺人已不可用", systemImage: "music.microphone")
            }
        case .libraryArtistAlbum(let artist, let id):
            if let detail = libraryArtistAlbum(artist, albumID: id) {
                CollectionDetailView(detail: detail)
            } else {
                ContentUnavailableView("专辑已不可用", systemImage: "square.stack")
            }
        case .playlist(let id):
            if id == "favorites" { LocalFavoritesDetail(container: self) }
            else {
                RadarPlaylistDetailScope(
                    playlistID: id,
                    library: playlistLibrary,
                    fallbackTheme: nil,
                    disabled: false
                ) {
                    PlaylistDetailView(playlistID: id, library: self.playlistLibrary, songs: [], availableSongs: { self.allSongs },
                                       prepareAddition: { present in
                        self.withCollection(.playlist(id)) { present($0.songs) }
                    })
                }
            }
        case .artist, .artistSection, .searchCategory: EmptyView()
        }
    }

    var launchPage: String? {
        #if DEBUG
        return Self.parseMockPageArgument(ProcessInfo.processInfo.arguments)
        #else
        return nil
        #endif
    }

    static func parseMockPageArgument(_ arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: "-mockPage"), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    private var launchPath: [LibraryRoute] {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "-catalogArtist"), args.indices.contains(index + 1), Int64(args[index + 1]) != nil {
            return [.artist(CatalogRouteIdentity.artistID(args[index + 1]))]
        }
        guard let page = launchPage else { return [] }
        let pages: [String: [LibraryRoute]] = [
            "downloaded": [.category(.downloaded)],
            "songs": [.category(.songs)], "albums": [.category(.albums)], "artists": [.category(.artists)],
            "playlists": [.category(.playlists)], "album": [.category(.albums), .album("-斩断-")],
            "album-light": [.category(.albums), .album("月光入侵计划")],
            "album-night": [.category(.albums), .album("夜语花")],
            "playlist": [.category(.playlists), .playlist("test")],
            "favorites": [.category(.playlists), .playlist("favorites")],
            "folder": [.category(.playlists), .playlistFolder("111")],
        ]
        return pages[page] ?? []
        #else
        return []
        #endif
    }
}

struct LocalLibraryHome: View {
    var container: AppContainer = .shared
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    var body: some View {
        LibraryStartupContent(runtime: container.runtime) {
            LibraryHomeView(pinned: container.pinned, recentlyAdded: container.recentlyAdded,
                            playlistLibrary: container.playlistLibrary,
                            reorderPinned: container.reorderPinned,
                            playSong: container.playLibrarySong,
                            songForMenu: container.songForMenu)
                #if DEBUG
                .navigationDiagnostics("library")
                #endif
                .alert("资料库状态", isPresented: Binding(
                    get: { container.runtime.pendingStatus != nil },
                    set: { if !$0 { container.runtime.acknowledgeStatus() } }
                ), presenting: container.runtime.pendingStatus) { _ in
                    Button("好", role: .cancel) {}
                } message: { status in
                    Text(status)
                }
                .safeAreaInset(edge: .bottom) {
                    if let error = container.playlistLibrary.persistenceError {
                        LibraryStatusMessage(message: error, title: "保存状态", isError: true)
                            .padding(.bottom, horizontalSizeClass == .regular && UIDevice.current.userInterfaceIdiom == .pad ? 90 : 0)
                    }
                }
        }
    }
}

private struct LocalDestination: View {
    var container: AppContainer = .shared
    let route: LibraryRoute
    @Environment(\.libraryZoomNamespace) private var zoomNamespace

    @ViewBuilder var body: some View {
        switch route {
        case .album, .playlist, .downloadedAlbum, .downloadedPlaylist:
            container.destination(route)
                .environment(\.songMenuActions, container.songActions(for: route))
                #if DEBUG
                .navigationDiagnostics(route.diagnosticPage)
                #endif
                .libraryZoomTransition(route, in: zoomNamespace)
        default:
            container.destination(route)
                #if DEBUG
                .navigationDiagnostics(route.diagnosticPage)
                #endif
        }
    }
}

struct LocalFavoritesDetail: View {
    var container: AppContainer = .shared
    @Environment(NeteaseAccount.self) private var account

    private struct LoadRequest: Equatable {
        let revision: UUID
        let playlistID: Int64
    }

    private var loadRequest: LoadRequest? {
        guard account.hasRestored, let music = account.music, music.userID != nil,
              let favorites = music.playlists.first(where: \.isFavorites) else { return nil }
        return LoadRequest(revision: music.sessionRevision, playlistID: favorites.id)
    }

    private static let updatedRelativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh-Hans")
        formatter.dateTimeStyle = .named
        return formatter
    }()

    /// 取本地最近一次加星与网易云喜欢歌单更新时间中较新者;两者都没有时返回 nil。
    static func updatedCaption(local: Date?, online: Date?, now: Date = .now) -> String? {
        guard let latest = [local, online].compactMap({ $0 }).max() else { return nil }
        guard now.timeIntervalSince(latest) >= 3600 else { return "刚刚更新" }
        return updatedRelativeFormatter.localizedString(for: latest, relativeTo: now) + "更新"
    }

    private func headed(_ detail: CollectionDetail) -> CollectionDetail {
        var detail = detail
        detail.subtitle = account.profile?.nickname ?? "我"
        detail.caption = Self.updatedCaption(
            local: container.songLibrary.favoriteSongs.first?.favoriteAddedAt,
            online: account.music?.playlists.first(where: \.isFavorites)?.updateTime)
        return detail
    }

    var body: some View {
        if let detail = container.playlistDetail("favorites").map(headed) {
            let library = container.playlistLibrary
            let request = loadRequest
            let awaitingOnlineDetail = request.map { request in
                !library.hasReceivedPlaylistDetail(for: "favorites")
                    && account.music?.playlistErrors[request.playlistID] == nil
                    && account.music?.error == nil
            } ?? false
            let awaitingDetail = detail.songs.isEmpty
                && (!container.runtime.isInitialLibraryReady || awaitingOnlineDetail)
            let loadError = request.flatMap { account.music?.playlistErrors[$0.playlistID] }
                ?? (detail.songs.isEmpty ? account.music?.error : nil)
            CollectionDetailView(
                detail: detail,
                awaitingDetail: awaitingDetail,
                loadError: loadError,
                retry: loadError.map { _ in
                    {
                        Task {
                            if let request, let music = account.music, music.sessionRevision == request.revision {
                                await library.loadOnlinePlaylist?("favorites")
                            } else { await loadFavorites(force: true) }
                        }
                    }
                },
                hasMoreSongs: library.onlineHasMore.contains("favorites"),
                totalSongCount: library.onlineTrackCounts["favorites"],
                onReachedEnd: {
                    guard let request, container.playlistLibrary.onlineHasMore.contains("favorites"),
                          account.music?.playlistErrors[request.playlistID] == nil,
                          account.music?.loadingPlaylists.contains(request.playlistID) == false else { return }
                    Task { await container.playlistLibrary.loadMoreOnlinePlaylist?("favorites") }
                },
                onPrepareCompleteCollection: {
                    _ = await container.playlistLibrary.prepareCompleteCollection("favorites")
                }
            )
                .task(id: request) {
                    guard request != nil else { return }
                    await loadFavorites()
                }
                .refreshable { await loadFavorites(force: true) }
        }
    }

    private func loadFavorites(force: Bool = false) async {
        guard let music = account.music else { return }
        let revision = music.sessionRevision
        await music.loadFavoritesPreview(force: force)
        guard revision == music.sessionRevision, !Task.isCancelled else { return }
        let playlistError = music.playlists.first(where: \.isFavorites).flatMap { music.playlistErrors[$0.id] }
        if let message = playlistError ?? music.error { container.toasts.show(.error(message)) }
    }
}

struct LocalCachedSongsDetail: View {
    var container: AppContainer = .shared
    @Environment(NeteaseAccount.self) private var account
    @State private var confirmsClear = false

    var body: some View {
        let music = account.music
        let owner = music?.userID
        let songs: [LibrarySongItem] = if let music, let owner {
            container.cachedLibrarySongs(owner: owner, music: music, account: account)
        } else {
            []
        }
        let totalBytes = music?.streamCache.cachedBytes ?? 0
        SongsListView(
            songs: songs,
            playAll: { songs, shuffled in
                container.player.requestPlay(songs, from: "已缓存", shuffled: shuffled)
            },
            title: "已缓存",
            emptyDescription: "播放在线歌曲时，会自动缓存到这里。",
            emptySymbol: "internaldrive",
            headerAccessory: songs.isEmpty ? nil : AnyView(cachedHeader(count: songs.count, bytes: totalBytes)),
            onDeleteCachedSong: { song in
                guard let songID = song.onlineSongID else { return }
                Task { await music?.streamCache.removeCachedSongs([songID]) }
            }
        )
        .environment(\.songMenuActions, container.songActions(for: .category(.cached)))
        .task(id: owner) {
            async let refresh: Void = music?.streamCache.refreshCachedSongs() ?? ()
            async let usage: Void = music?.streamCache.refreshUsage() ?? ()
            _ = await (refresh, usage)
            if let music, let owner {
                await container.backfillCachedArtwork(owner: owner, music: music, account: account)
            }
        }
        .alert("清空已缓存歌曲？", isPresented: $confirmsClear) {
            Button("清空", role: .destructive) {
                Task { await music?.streamCache.clearCache() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("仅移除在线播放产生的临时缓存，不会影响已下载的歌曲。")
        }
    }

    private func cachedHeader(count: Int, bytes: Int64) -> some View {
        HStack(spacing: 8) {
            Text("共 \(count) 首 · \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))")
            Spacer()
            Button("清空缓存", role: .destructive) { confirmsClear = true }
                .buttonStyle(.borderless)
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 20)
        .padding(.top, 16)
    }
}

extension AppContainer {
    func cachedLibrarySongs(owner: Int64, music: NeteaseMusicStore, account: NeteaseAccount) -> [LibrarySongItem] {
        _ = music.streamCache.artworkRevision
        return music.streamCache.latestCachedSongPerSong.map { entry in
            cachedLibrarySong(entry: entry, owner: owner, music: music, account: account)
        }
    }

    func cachedLibrarySong(entry: OnlineCachedSong, owner: Int64, music: NeteaseMusicStore,
                           account: NeteaseAccount) -> LibrarySongItem {
        let id = OnlineSongIdentity.format(owner: owner, song: entry.songID)
        let order = Int(entry.cachedAt.timeIntervalSince1970 * 1000)
        let favorite = account.songFavorite(entry.songID, owner: owner)
        let cachedArtwork = music.streamCache.cachedArtworkFileURL(owner: owner, songID: entry.songID)
            ?? entry.coverURL.flatMap { music.cachedArtworkURL($0) }
        let fallbackArtwork: Artwork
        if let cachedArtwork {
            fallbackArtwork = .file(cachedArtwork)
        } else if let coverURL = entry.coverURL {
            fallbackArtwork = .deferred(
                id: DeferredArtworkKey(domain: .music, session: music.sessionRevision, url: coverURL).rawValue,
                placeholder: .missing
            )
        } else {
            fallbackArtwork = .missing
        }
        if var live = songLibrary.song(id: id) {
            live.addedOrder = order
            if let favorite {
                live.isFavorite = favorite.isFavorite
                live.favoriteAddedAt = favorite.addedAt
            }
            if let cachedArtwork {
                live.artwork = .file(cachedArtwork)
                live.artworkURL = cachedArtwork
            } else if !Self.hasUsableArtwork(live.artwork), fallbackArtwork != .missing {
                live.artwork = fallbackArtwork
            }
            return live
        }
        return LibrarySongItem(
            id: id, title: entry.title, artist: entry.artist, album: entry.album,
            albumArtist: entry.artist, trackNumber: 0, artwork: fallbackArtwork,
            artworkURL: cachedArtwork, duration: Int(entry.duration),
            addedOrder: order, isFavorite: favorite?.isFavorite ?? false,
            favoriteAddedAt: favorite?.addedAt
        )
    }

    func backfillCachedArtwork(owner: Int64, music: NeteaseMusicStore, account: NeteaseAccount) async {
        let entries = music.streamCache.latestCachedSongPerSong
        guard !entries.isEmpty else { return }
        var unresolved: [Int64] = []
        for entry in entries {
            guard music.streamCache.cachedArtworkFileURL(owner: owner, songID: entry.songID) == nil else { continue }
            let id = OnlineSongIdentity.format(owner: owner, song: entry.songID)
            let live = player.occurrences.first(where: { $0.song.id == id })?.song ?? songLibrary.song(id: id)
            let localFile = live.flatMap(Self.localArtworkFile(for:))
            let remote = entry.coverURL
                ?? live.flatMap(Self.remoteArtworkURL(for:))
                ?? music.songs[entry.songID]?.artworkURL
                ?? account.home?.songCatalog.first(where: { $0.id == entry.songID })?.artworkURL
            if localFile != nil || remote != nil {
                await storeCachedArtwork(owner: owner, songID: entry.songID, localFile: localFile, remote: remote, music: music)
            } else {
                unresolved.append(entry.songID)
            }
        }
        guard !unresolved.isEmpty, !LibraryNetworkAccess.isOffline else { return }
        for start in stride(from: 0, to: unresolved.count, by: 50) {
            let chunk = Array(unresolved[start..<min(start + 50, unresolved.count)])
            guard let songs = try? await music.client.songs(ids: chunk, credential: music.credential) else { continue }
            for song in songs {
                guard let remote = song.artworkURL else { continue }
                await storeCachedArtwork(owner: owner, songID: song.id, localFile: nil, remote: remote, music: music)
            }
        }
    }

    private func storeCachedArtwork(owner: Int64, songID: Int64, localFile: URL?, remote: URL?,
                                    music: NeteaseMusicStore) async {
        if let localFile, let data = try? Data(contentsOf: localFile), !data.isEmpty {
            await music.streamCache.storeArtwork(data: data, coverURL: remote, owner: owner, songID: songID)
            return
        }
        guard let remote else { return }
        if let cached = music.cachedArtworkURL(remote),
           let data = try? Data(contentsOf: cached), !data.isEmpty {
            await music.streamCache.storeArtwork(data: data, coverURL: remote, owner: owner, songID: songID)
            return
        }
        guard !LibraryNetworkAccess.isOffline,
              let file = try? await music.artworkCache.imageURL(for: remote, scope: String(owner), demand: .prefetch),
              let data = try? Data(contentsOf: file), !data.isEmpty else { return }
        await music.streamCache.storeArtwork(data: data, coverURL: remote, owner: owner, songID: songID)
    }

    private static func hasUsableArtwork(_ artwork: Artwork) -> Bool {
        switch artwork {
        case .file(let url): FileManager.default.fileExists(atPath: url.path)
        case .missing: false
        default: true
        }
    }

    private static func localArtworkFile(for song: LibrarySongItem) -> URL? {
        if let url = song.artworkURL, url.isFileURL, FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        if case .file(let url) = song.artwork, FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        return nil
    }

    private static func remoteArtworkURL(for song: LibrarySongItem) -> URL? {
        if let url = song.artworkURL, url.scheme == "http" || url.scheme == "https" {
            return url
        }
        if let loadID = song.artwork.loadID,
           let key = DeferredArtworkKey(rawValue: loadID), key.domain == .music,
           let url = URL(string: key.payload), url.scheme == "http" || url.scheme == "https" {
            return url
        }
        return nil
    }
}

extension PinnedOrderID {
    init?(route: LibraryRoute) {
        switch route {
        case .playlist(let id): self.init(kind: .playlist, id: id)
        case .album(let id): self.init(kind: .album, id: id)
        case .libraryArtist(let artist):
            let owner: String? = if case .catalog(_, let owner) = artist { owner } else { nil }
            self.init(kind: .artist, id: artist.itemID, ownerID: owner)
        default: return nil
        }
    }
}
