import Foundation

/// The user's library on the device: favourites, recently played, downloads index, and the queue
/// to restore on the next launch. Small JSON files in Application Support, written atomically.
@MainActor
final class Library: ObservableObject {
    static let shared = Library()

    @Published private(set) var favorites: [Track] = []
    @Published private(set) var recent: [Track] = []
    @Published private(set) var downloaded: [Track] = []
    @Published private(set) var playlists: [LocalPlaylist] = []
    @Published private(set) var plays: [PlayEvent] = []
    @Published private(set) var podcasts: [SavedPodcast] = []
    @Published private(set) var albums: [SavedAlbum] = []
    /// PlaylistUIEvent.Favorite: YouTube playlists hearted on their page ("Playlists favoritas").
    @Published private(set) var likedPlaylists: [SavedAlbum] = []
    /// SongEntity's artist/album columns and AlbumEntity.year, per videoId: what the stats need for
    /// top artists, top albums and the decade chart (filled from YouTube Music after each listen).
    @Published private(set) var songMeta: [String: InnerTube.SongMeta] = [:]
    /// ArtistEntity.thumbnails, per channelId (top artists mosaic).
    @Published private(set) var artistThumbs: [String: URL] = [:]
    private var metaInFlight = Set<String>()

    /// An album the user hearted (AlbumEntity.liked): Library → Álbuns favoritos.
    struct SavedAlbum: Identifiable, Codable, Hashable {
        var id: String { browseId }
        let browseId: String
        let title: String
        let artist: String
        let thumbnail: URL?
    }

    /// A podcast show the user hearted (PodcastsEntity.isFavorite): Library → Podcasts favoritos.
    struct SavedPodcast: Identifiable, Codable, Hashable {
        var id: String { browseId }
        let browseId: String
        let title: String
        let author: String
        let thumbnail: URL?
    }

    /// One listen: what, when, and for how long (only listens of 10 s or more are kept).
    struct PlayEvent: Codable, Hashable {
        let track: Track
        let date: Date
        let seconds: Double
    }

    /// Settings → Histórico: local tracking on (default) or off, and wiping it.
    static var trackingEnabled: Bool { UserDefaults.standard.object(forKey: "history.tracking") as? Bool ?? true }

    func clearHistory() {
        plays.removeAll()
        recent.removeAll()
        save(plays, "plays")
        save(recent, "recent")
    }

    func recordPlay(_ track: Track, seconds: Double) {
        guard Self.trackingEnabled, seconds >= 10 else { return }
        plays.append(PlayEvent(track: track, date: Date(), seconds: seconds))
        ensureMeta(track)
        if plays.count > 20000 { plays.removeFirst(plays.count - 20000) }
        save(plays, "plays")
    }

    struct LocalPlaylist: Identifiable, Codable, Hashable {
        var id = UUID()
        var name: String
        var tracks: [Track]
        /// LocalPlaylistEntity.inLibrary ("Criado em").
        var createdAt: Date? = nil
        /// PairSongLocalPlaylist.inPlaylist, per videoId: drives "Mais antigas/recentes primeiro".
        var addedAt: [String: Date]? = nil
        /// File name (in the library folder) of a cover the user picked ("Editar miniatura").
        var coverFile: String? = nil
        /// The YouTube Music playlist this one is synced with, and each row's setVideoId there.
        var youtubePlaylistId: String? = nil
        var setVideoIds: [String: String]? = nil
    }

    func coverURL(_ playlist: LocalPlaylist) -> URL? { playlist.coverFile.map { dir.appendingPathComponent($0) } }

    private let dir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("library", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }()

    private init() {
        favorites = load("favorites") ?? []
        recent = load("recent") ?? []
        downloaded = load("downloaded") ?? []
        playlists = load("playlists") ?? []
        plays = load("plays") ?? []
        podcasts = load("podcasts") ?? []
        albums = load("albums") ?? []
        likedPlaylists = load("likedPlaylists") ?? []
        songMeta = load("songmeta") ?? [:]
        artistThumbs = load("artistthumbs") ?? [:]
    }

    /// Looks up the artist, album and release year of a played song once (SongEntity + AlbumEntity).
    func ensureMeta(_ track: Track) {
        guard songMeta[track.id] == nil, metaInFlight.insert(track.id).inserted else { return }
        Task {
            defer { metaInFlight.remove(track.id) }
            guard let meta = try? await InnerTube.shared.songMeta(track.id) else { return }
            songMeta[track.id] = meta
            save(songMeta, "songmeta")
        }
    }

    /// Fills metadata for every played song that has none yet (older history), a few at a time.
    func backfillMeta() {
        let missing = Array(Set(plays.map(\.track)).filter { songMeta[$0.id] == nil }.prefix(40))
        missing.forEach(ensureMeta)
    }

    /// The artist's picture for the top-artists mosaic, fetched once per channel.
    func ensureArtistThumb(_ channelId: String) {
        guard artistThumbs[channelId] == nil, metaInFlight.insert(channelId).inserted else { return }
        Task {
            defer { metaInFlight.remove(channelId) }
            guard let page = try? await InnerTube.shared.artist(channelId), let url = page.thumbnail else { return }
            artistThumbs[channelId] = url
            save(artistThumbs, "artistthumbs")
        }
    }

    func isFavoritePodcast(_ browseId: String) -> Bool { podcasts.contains { $0.browseId == browseId } }

    func toggleFavoritePodcast(_ podcast: SavedPodcast) {
        if let i = podcasts.firstIndex(where: { $0.browseId == podcast.browseId }) { podcasts.remove(at: i) } else { podcasts.insert(podcast, at: 0) }
        save(podcasts, "podcasts")
    }

    func isLikedAlbum(_ browseId: String) -> Bool { albums.contains { $0.browseId == browseId } }

    func toggleLikedAlbum(_ album: SavedAlbum) {
        if let i = albums.firstIndex(where: { $0.browseId == album.browseId }) { albums.remove(at: i) } else { albums.insert(album, at: 0) }
        save(albums, "albums")
    }

    func isLikedPlaylist(_ id: String) -> Bool { likedPlaylists.contains { $0.browseId == id } }

    func toggleLikedPlaylist(_ playlist: SavedAlbum) {
        if let i = likedPlaylists.firstIndex(where: { $0.browseId == playlist.browseId }) { likedPlaylists.remove(at: i) } else { likedPlaylists.insert(playlist, at: 0) }
        save(likedPlaylists, "likedPlaylists")
    }

    func isSavedLocally(youtubePlaylistId id: String) -> Bool { playlists.contains { $0.youtubePlaylistId == id } }

    /// syncYouTubePlaylistToLocalPlaylist: a local copy linked to the YouTube playlist (its row
    /// ids recorded, its cover kept), so later edits mirror there.
    func saveYouTubePlaylist(id: String, title: String, thumbnail: URL?, tracks: [Track]) async {
        guard !isSavedLocally(youtubePlaylistId: id) else { return }
        let now = Date()
        var playlist = LocalPlaylist(name: title.isEmpty ? "Playlist" : title, tracks: tracks, createdAt: now,
                                     addedAt: Dictionary(tracks.map { ($0.id, now) }, uniquingKeysWith: { a, _ in a }))
        playlist.youtubePlaylistId = id
        if let thumbnail, let (data, _) = try? await URLSession.shared.data(from: thumbnail) {
            let file = "cover-\(playlist.id.uuidString)-\(Int(now.timeIntervalSince1970)).jpg"
            if (try? data.write(to: dir.appendingPathComponent(file), options: .atomic)) != nil { playlist.coverFile = file }
        }
        playlists.insert(playlist, at: 0)
        save(playlists, "playlists")
        if let rows = try? await InnerTube.shared.playlistRows(id) { mergeSetVideoIds(rows, into: playlist.id) }
    }

    // MARK: Own playlists

    @discardableResult
    func createPlaylist(_ name: String) -> LocalPlaylist {
        let playlist = LocalPlaylist(name: name.isEmpty ? "Nova playlist" : name, tracks: [], createdAt: Date(), addedAt: [:])
        playlists.insert(playlist, at: 0)
        save(playlists, "playlists")
        return playlist
    }

    /// Synced playlists mirror the change on YouTube Music; a failure there is logged and the
    /// local change stays (the original does the same).
    private func remote(_ id: UUID, _ work: @escaping (String) async throws -> Void) {
        guard let yt = playlists.first(where: { $0.id == id })?.youtubePlaylistId, Account.authHeaders() != nil else { return }
        Task { do { try await work(yt) } catch { AppLog.w("LocalPlaylist", "YouTube sync failed: \(error)") } }
    }

    func renamePlaylist(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard let i = playlists.firstIndex(where: { $0.id == id }), !name.isEmpty else { return }
        playlists[i].name = name
        save(playlists, "playlists")
        remote(id) { try await InnerTube.shared.renamePlaylist($0, title: name) }
    }

    func setCover(_ id: UUID, image: Data) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        if let old = playlists[i].coverFile { try? FileManager.default.removeItem(at: dir.appendingPathComponent(old)) }
        let file = "cover-\(id.uuidString)-\(Int(Date().timeIntervalSince1970)).jpg"
        try? image.write(to: dir.appendingPathComponent(file), options: .atomic)
        playlists[i].coverFile = file
        save(playlists, "playlists")
        remote(id) { try await InnerTube.shared.setPlaylistThumbnail($0, image: image) }
    }

    func deletePlaylist(_ id: UUID) {
        if let file = playlists.first(where: { $0.id == id })?.coverFile { try? FileManager.default.removeItem(at: dir.appendingPathComponent(file)) }
        playlists.removeAll { $0.id == id }
        save(playlists, "playlists")
    }

    func add(_ track: Track, to id: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == id }), !playlists[i].tracks.contains(where: { $0.id == track.id }) else { return }
        playlists[i].tracks.append(track)
        playlists[i].addedAt = (playlists[i].addedAt ?? [:]).merging([track.id: Date()]) { $1 }
        save(playlists, "playlists")
        let pid = id
        remote(id) { yt in
            try await InnerTube.shared.addPlaylistItem(yt, videoId: track.id)
            // Learn the new row's setVideoId so it can be removed later.
            let rows = try await InnerTube.shared.playlistRows(yt)
            await MainActor.run { self.mergeSetVideoIds(rows, into: pid) }
        }
    }

    func remove(at offsets: IndexSet, from id: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        remove(Set(offsets.map { playlists[i].tracks[$0].id }), from: id)
    }

    /// Removes songs; on a synced playlist they also leave the YouTube playlist (deleteItem).
    func remove(_ videoIds: Set<String>, from id: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        let sets = playlists[i].setVideoIds ?? [:]
        playlists[i].tracks.removeAll { videoIds.contains($0.id) }
        for v in videoIds { playlists[i].addedAt?[v] = nil; playlists[i].setVideoIds?[v] = nil }
        save(playlists, "playlists")
        remote(id) { yt in
            for v in videoIds {
                guard let set = sets[v] else { AppLog.w("LocalPlaylist", "No setVideoId for \(v): can't delete from YouTube playlist"); continue }
                try await InnerTube.shared.removePlaylistItem(yt, videoId: v, setVideoId: set)
            }
        }
    }

    func move(from source: IndexSet, to destination: Int, in id: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].tracks.move(fromOffsets: source, toOffset: destination)
        save(playlists, "playlists")
    }

    /// Screenshot runs: a fixed sample playlist (same songs every run).
    func demoPlaylist() -> UUID {
        if let p = playlists.first(where: { $0.name == "Playlist de exemplo" }) { return p.id }
        let ids = ["lYBUbBu4W08", "kJQP7kiw5Fk", "JGwWNGJdvx8", "fJ9rUzIMcZQ", "hT_nvWreIhg"]
        let tracks = ids.enumerated().map { i, v in
            Track(id: v, title: "Música \(i + 1)", artist: "Artista", thumbnail: URL(string: "https://i.ytimg.com/vi/\(v)/hqdefault.jpg"), durationText: "3:3\(i)")
        }
        var p = LocalPlaylist(name: "Playlist de exemplo", tracks: tracks, createdAt: Date(timeIntervalSince1970: 1_764_000_000), addedAt: [:])
        for (i, t) in tracks.enumerated() { p.addedAt?[t.id] = Date(timeIntervalSince1970: 1_764_000_000 + Double(i) * 60) }
        playlists.insert(p, at: 0)
        save(playlists, "playlists")
        return p.id
    }

    /// Screenshot runs: a fixed listening history over the last 10 days (stats screen).
    func demoPlays(days: Int = 10) {
        // A longer sample (Wrapped shots) replaces a shorter one left by an earlier launch.
        let haveDays = Set(plays.map { Calendar.current.startOfDay(for: $0.date) }).count
        guard plays.isEmpty || haveDays < days else { return }
        let ids = ["lYBUbBu4W08", "kJQP7kiw5Fk", "JGwWNGJdvx8", "fJ9rUzIMcZQ", "hT_nvWreIhg"]
        let now = Date()
        var out: [PlayEvent] = []
        for day in 0..<days {
            for k in 0..<(3 + day % 4) {
                let v = ids[(day + k * k) % ids.count]
                let t = Track(id: v, title: "Música \(ids.firstIndex(of: v)! + 1)", artist: "Artista \(ids.firstIndex(of: v)! % 3 + 1)",
                              thumbnail: URL(string: "https://i.ytimg.com/vi/\(v)/hqdefault.jpg"), durationText: "3:30")
                let date = now.addingTimeInterval(-Double(day) * 86_400 - Double(k) * 3_700 - 3_600)
                out.append(PlayEvent(track: t, date: date, seconds: 150 + Double(k * 20)))
            }
        }
        plays = out.sorted { $0.date < $1.date }
        save(plays, "plays")
    }

    // MARK: Sync with YouTube Music (LocalPlaylistRepositoryImpl)

    func mergeSetVideoIds(_ rows: [InnerTube.PlaylistRow], into id: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        var sets = playlists[i].setVideoIds ?? [:]
        for r in rows { sets[r.track.id] = r.setVideoId }
        playlists[i].setVideoIds = sets
        save(playlists, "playlists")
    }

    /// syncLocalPlaylistToYouTubePlaylist: creates the YouTube playlist with every song, records
    /// the row ids, and carries a picked cover over.
    func syncToYouTube(_ id: UUID) async throws {
        guard let p = playlists.first(where: { $0.id == id }) else { return }
        let yt = try await InnerTube.shared.createPlaylist(title: p.name, videoIds: p.tracks.map(\.id))
        let rows = (try? await InnerTube.shared.playlistRows(yt)) ?? []
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].youtubePlaylistId = yt
        save(playlists, "playlists")
        mergeSetVideoIds(rows, into: id)
        if let url = coverURL(playlists[i]), let data = try? Data(contentsOf: url) {
            do { try await InnerTube.shared.setPlaylistThumbnail(yt, image: data) } catch { AppLog.w("LocalPlaylist", "cover not carried over: \(error)") }
        }
    }

    /// unsyncLocalPlaylist: forgets the link; the YouTube playlist stays.
    func unsync(_ id: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].youtubePlaylistId = nil
        playlists[i].setVideoIds = nil
        save(playlists, "playlists")
    }

    /// updateListTrackSynced: songs added on YouTube Music join the end of the local list.
    func pullFromYouTube(_ id: UUID) async throws {
        guard let yt = playlists.first(where: { $0.id == id })?.youtubePlaylistId else { return }
        let rows = try await InnerTube.shared.playlistRows(yt)
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        let have = Set(playlists[i].tracks.map(\.id))
        for r in rows where !have.contains(r.track.id) {
            playlists[i].tracks.append(r.track)
            playlists[i].addedAt = (playlists[i].addedAt ?? [:]).merging([r.track.id: Date()]) { $1 }
        }
        save(playlists, "playlists")
        mergeSetVideoIds(rows, into: id)
    }

    func isFavorite(_ track: Track) -> Bool { favorites.contains { $0.id == track.id } }

    func toggleFavorite(_ track: Track) {
        if let i = favorites.firstIndex(where: { $0.id == track.id }) { favorites.remove(at: i) } else {
            favorites.insert(track, at: 0)
            if UserDefaults.standard.bool(forKey: "download.liked") { Downloads.shared.download(track) }
        }
        save(favorites, "favorites")
    }

    func addRecent(_ track: Track) {
        recent.removeAll { $0.id == track.id }
        recent.insert(track, at: 0)
        if recent.count > 100 { recent.removeLast(recent.count - 100) }
        save(recent, "recent")
    }

    func markDownloaded(_ track: Track) {
        guard !downloaded.contains(where: { $0.id == track.id }) else { return }
        downloaded.insert(track, at: 0)
        save(downloaded, "downloaded")
    }

    func removeDownload(_ track: Track) {
        downloaded.removeAll { $0.id == track.id }
        save(downloaded, "downloaded")
        try? FileManager.default.removeItem(at: Downloads.fileURL(for: track.id))
    }

    /// Used by backup restore.
    func replaceAll(favorites: [Track], recent: [Track], downloaded: [Track], queue: SavedQueue?) {
        self.favorites = favorites
        self.recent = recent
        // Only songs whose file is actually on this device count as downloaded.
        self.downloaded = downloaded.filter { Downloads.localFile(for: $0.id) != nil }
        save(self.favorites, "favorites")
        save(self.recent, "recent")
        save(self.downloaded, "downloaded")
        if let queue { saveQueue(queue) }
    }

    // MARK: Saved queue

    struct SavedQueue: Codable {
        var tracks: [Track]
        var index: Int
        var position: Double
    }

    func saveQueue(_ queue: SavedQueue) { save(queue, "queue") }
    func savedQueue() -> SavedQueue? { load("queue") }

    // MARK: Files

    private func load<T: Decodable>(_ name: String) -> T? {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("\(name).json")) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func save<T: Encodable>(_ value: T, _ name: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: dir.appendingPathComponent("\(name).json"), options: .atomic)
    }
}
