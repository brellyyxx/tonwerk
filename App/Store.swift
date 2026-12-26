import Network
import SwiftUI

struct SongBatch: Identifiable { let id = UUID(); var songs: [Song] }

@MainActor @Observable
final class Store {
    static let shared = Store()

    private(set) var api: API?
    private(set) var hasNetwork = true
    private(set) var isCellular = false
    var offlineMode = UserDefaults.standard.bool(forKey: "offlineMode") {
        didSet { UserDefaults.standard.set(offlineMode, forKey: "offlineMode"); if !offlineMode { History.shared.flush(); Downloads.shared.fill() } }
    }
    /// Gewählte Bibliothek auf dem Server, 0 = alle.
    var library = UserDefaults.standard.integer(forKey: "library") {
        didSet { UserDefaults.standard.set(library, forKey: "library"); songsCache = nil }
    }
    /// Ändert sich, wenn sichtbare Listen neu geladen werden müssen.
    var context: String { "\(isOffline)-\(library)" }
    var isOffline: Bool { offlineMode || !hasNetwork }
    var error: String?
    var addToPlaylist: SongBatch?
    var smartPlaylists: [SmartPlaylist] = Folder.load([SmartPlaylist].self, "smart.json") ?? [] {
        didSet { Folder.save(smartPlaylists, "smart.json") }
    }
    /// Änderungen aus dieser Sitzung, damit alle Ansichten sofort denselben Stand zeigen.
    private var stars: [String: Bool] = [:]
    private var ratings: [String: Int] = [:]
    @ObservationIgnored private var songsCache: [Song]?
    @ObservationIgnored private let monitor = NWPathMonitor()

    private init() {
        UserDefaults.standard.register(defaults: [
            "cellQuality": 192, "wifiOnly": true, "scrobble": true, "resumeAfterCall": true,
        ])
        // Bis 1.1 war ReplayGain nur ein Schalter.
        if UserDefaults.standard.bool(forKey: "replayGain") {
            UserDefaults.standard.set(1, forKey: "gainMode")
            UserDefaults.standard.removeObject(forKey: "replayGain")
        }
        api = Keychain.load().flatMap { try? JSONDecoder().decode(API.self, from: $0) }
        monitor.pathUpdateHandler = { path in
            let online = path.status == .satisfied, cellular = path.isExpensive
            Task { @MainActor in
                Store.shared.hasNetwork = online
                Store.shared.isCellular = cellular
                if online {
                    Downloads.shared.fill()
                    History.shared.flush()
                }
            }
        }
        monitor.start(queue: .main)
    }

    func login(address: String, user: String, password: String) async throws {
        let new = try API(address: address, user: user, password: password)
        try await new.call("ping")
        if !Keychain.save(try JSONEncoder().encode(new)) {
            error = "Der Zugang konnte nicht im Schlüsselbund gespeichert werden. Beim nächsten Start musst du dich neu anmelden."
        }
        offlineMode = false
        api = new
    }

    func logout() {
        Player.shared.clear()
        Downloads.shared.removeAll()
        _ = Keychain.save(nil)
        Downtify.shared.disconnect()
        History.shared.clear()
        History.shared.clearReports()
        Folder.empty(Folder.responses)
        Folder.empty(Folder.covers)
        library = 0
        (stars, ratings, songsCache, smartPlaylists) = ([:], [:], nil, [])
        api = nil
    }

    @discardableResult
    func call(_ endpoint: String, _ params: [(String, String)] = [], post: Bool = false) async throws -> Payload {
        guard let api else { throw APIError.offline }
        let filtered = ["getAlbumList2", "getArtists", "search3", "getRandomSongs", "getStarred2", "getSongsByGenre"].contains(endpoint)
        let folder = library != 0 && filtered ? [("musicFolderId", "\(library)")] : []
        return try await api.call(endpoint, params + folder, post: post, offline: isOffline)
    }

    /// Führt eine Aktion aus und zeigt Fehler an.
    func perform(_ work: @escaping @MainActor () async throws -> Void) {
        Task {
            do { try await work() } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }

    // MARK: Bibliothek

    func albums(_ type: String, size: Int = 20, offset: Int = 0, extra: [(String, String)] = []) async throws -> [Album] {
        try await call("getAlbumList2", [("type", type), ("size", "\(size)"), ("offset", "\(offset)")] + extra).albumList2?.album ?? []
    }

    func allAlbums() async throws -> [Album] {
        var all: [Album] = []
        while true {
            let page = try await albums("alphabeticalByName", size: 500, offset: all.count)
            all += page
            if page.count < 500 { return all }
        }
    }

    func allSongs(refresh: Bool = false) async throws -> [Song] {
        if let songsCache, !refresh { return songsCache }
        var all: [Song] = []
        while true {
            let page = try await call("search3", [("query", ""), ("artistCount", "0"), ("albumCount", "0"),
                                                  ("songCount", "500"), ("songOffset", "\(all.count)")]).searchResult3?.song ?? []
            all += page
            if page.count < 500 { break }
        }
        songsCache = all
        return all
    }

    func albumSongs(_ id: String) async throws -> [Song] { try await call("getAlbum", [("id", id)]).album?.song ?? [] }

    func artistSongs(_ id: String) async throws -> [Song] {
        guard let artist = try await call("getArtist", [("id", id)]).artist else { return [] }
        let albums = artist.album ?? []
        let parts = try await withThrowingTaskGroup(of: (Int, [Song]).self) { group in
            for (i, album) in albums.enumerated() { group.addTask { (i, try await self.albumSongs(album.id)) } }
            var parts = Array(repeating: [Song](), count: albums.count)
            for try await (i, songs) in group { parts[i] = songs }
            return parts
        }
        // Von Samplern anderer Interpreten nur die eigenen Titel.
        return zip(albums, parts).flatMap { album, songs in
            guard let owner = album.artistId, owner != id else { return songs }
            let own = songs.filter { $0.artistId == id || ($0.artist ?? "").localizedStandardContains(artist.name) }
            return own.isEmpty ? songs : own
        }
    }

    func randomSongs(_ count: Int = 100) async throws -> [Song] {
        if isOffline { return Array(Downloads.shared.songs.shuffled().prefix(count)) }
        return try await call("getRandomSongs", [("size", "\(count)")]).randomSongs?.song ?? []
    }

    // MARK: Favoriten und Bewertungen

    func isStarred(_ id: String, _ server: String?) -> Bool { stars[id] ?? (server != nil) }
    func rating(_ id: String, _ server: Int?) -> Int { ratings[id] ?? server ?? 0 }

    /// Song mit den Änderungen dieser Sitzung, z. B. für Regeln intelligenter Playlists.
    func current(_ song: Song) -> Song {
        var s = song
        s.userRating = rating(s.id, s.userRating)
        if let star = stars[s.id] { s.starred = star ? (s.starred ?? "now") : nil }
        return s
    }

    /// `param` ist id, albumId oder artistId.
    func setStar(_ on: Bool, _ id: String, param: String = "id", song: Song? = nil) {
        let old = stars[id]
        stars[id] = on
        perform {
            do { try await self.call(on ? "star" : "unstar", [(param, id)]) } catch { self.stars[id] = old; throw error }
            if on, let song, UserDefaults.standard.bool(forKey: "autoFavorites") { Downloads.shared.add([song]) }
        }
    }

    func setRating(_ value: Int, _ id: String) {
        let old = ratings[id]
        ratings[id] = value
        perform {
            do { try await self.call("setRating", [("id", id), ("rating", "\(value)")]) } catch { self.ratings[id] = old; throw error }
        }
    }

    // MARK: Intelligente Playlists

    func resolve(_ playlist: SmartPlaylist) async throws -> [Song] {
        playlist.apply(to: try await allSongs().map(current))
    }

    func saveSnapshot(_ playlist: SmartPlaylist, _ songs: [Song]) async throws {
        let ids = songs.map { ("songId", $0.id) }
        var result: Payload
        do {
            result = try await call("createPlaylist", [playlist.serverID.map { ("playlistId", $0) } ?? ("name", playlist.name)] + ids, post: true)
        } catch APIError.server(70, _) where playlist.serverID != nil {
            // Playlist wurde auf dem Server gelöscht: neu anlegen.
            result = try await call("createPlaylist", [("name", playlist.name)] + ids, post: true)
        }
        if let id = result.playlist?.id, let i = smartPlaylists.firstIndex(where: { $0.id == playlist.id }) {
            smartPlaylists[i].serverID = id
        }
    }
}
