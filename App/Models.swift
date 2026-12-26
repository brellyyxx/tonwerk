import Foundation

struct ReplayGain: Codable, Hashable { var trackGain, albumGain: Double? }

struct Song: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var album, artist, albumId, artistId, genre, coverArt, suffix, starred, created, played: String?
    var track, discNumber, year, duration, bitRate, samplingRate, bitDepth, userRating: Int?
    var playCount: Int?
    var replayGain: ReplayGain?
    /// Nur bei Radiosendern gesetzt.
    var streamUrl: String?

    var isRadio: Bool { streamUrl != nil }
    var isLossless: Bool { ["flac", "alac", "wav", "aiff", "aif", "ape", "wv"].contains(suffix?.lowercased() ?? "") }

    var qualityLabel: String {
        if isRadio { return "LIVE" }
        var parts = [(suffix ?? "?").uppercased()]
        if let depth = bitDepth, depth > 0, let rate = samplingRate {
            parts.append("\(depth)/\((Double(rate) / 1000).formatted(.number.precision(.fractionLength(0...1))))")
        } else if let bitRate { parts.append("\(bitRate) kbps") }
        return parts.joined(separator: " · ")
    }
}

struct Album: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var artist, artistId, coverArt, genre, starred: String?
    var songCount, duration, year, userRating: Int?
    var song: [Song]?
}

struct Artist: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var coverArt, starred: String?
    var albumCount: Int?
    var album: [Album]?
}

struct Playlist: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var coverArt: String?
    var songCount, duration: Int?
    var entry: [Song]?
}

struct Radio: Codable, Identifiable, Hashable {
    var id, name, streamUrl: String
    var song: Song { Song(id: "radio-\(id)", title: name, artist: "Radio", streamUrl: streamUrl) }
}

struct MusicFolder: Codable, Identifiable, Hashable { var id: Int; var name: String }
struct ScanStatus: Codable { var scanning: Bool; var count: Int? }

struct Genre: Codable, Hashable { var value: String; var songCount: Int? }

struct LyricLine: Codable, Hashable { var start: Int?; var value: String }
struct Lyrics: Codable { var synced: Bool; var offset: Int?; var line: [LyricLine]? }

/// Alle Antworten der Subsonic-API teilen sich diese Hülle.
struct Payload: Decodable {
    struct Failure: Decodable { var code: Int; var message: String? }
    struct SongList: Decodable { var song: [Song]? }
    struct AlbumList: Decodable { var album: [Album]? }
    struct Mixed: Decodable { var artist: [Artist]?; var album: [Album]?; var song: [Song]? }
    struct Artists: Decodable {
        struct Index: Decodable { var name: String; var artist: [Artist]? }
        var index: [Index]?
    }
    struct Playlists: Decodable { var playlist: [Playlist]? }
    struct Genres: Decodable { var genre: [Genre]? }
    struct Radios: Decodable { var internetRadioStation: [Radio]? }
    struct Folders: Decodable { var musicFolder: [MusicFolder]? }
    struct LyricsList: Decodable { var structuredLyrics: [Lyrics]? }

    var status: String
    var version, type, serverVersion: String?
    var error: Failure?
    var albumList2: AlbumList?
    var album: Album?
    var artists: Artists?
    var artist: Artist?
    var playlists: Playlists?
    var playlist: Playlist?
    var searchResult3, starred2: Mixed?
    var genres: Genres?
    var songsByGenre, randomSongs, similarSongs2: SongList?
    var internetRadioStations: Radios?
    var lyricsList: LyricsList?
    var musicFolders: Folders?
    var scanStatus: ScanStatus?
}

enum Quality: Int, CaseIterable, Identifiable {
    case original = 0, k320 = 320, k256 = 256, k192 = 192, k128 = 128
    var id: Int { rawValue }
    var label: String { self == .original ? "Original" : "MP3 \(rawValue) kbps" }

    private static let playable: Set = ["mp3", "m4a", "m4b", "mp4", "aac", "alac", "flac", "wav", "aif", "aiff"]

    /// MP3-Bitrate, in die der Server umwandeln muss; nil = Originaldatei unverändert.
    func transcodeRate(for song: Song) -> Int? {
        // iOS spielt z. B. Ogg/Opus/WMA nicht direkt ab.
        let playable = Self.playable.contains((song.suffix ?? "").lowercased())
        if self == .original { return playable ? nil : 320 }
        if playable, let rate = song.bitRate, rate > 0, rate <= rawValue { return nil }
        return rawValue
    }
}

struct SmartRule: Codable, Identifiable, Hashable {
    enum Field: String, Codable, CaseIterable {
        case title = "Titel", artist = "Interpret", album = "Album", genre = "Genre", suffix = "Format"
        case year = "Jahr", rating = "Bewertung", playCount = "Wiedergaben", minutes = "Dauer (Min.)"
        case addedDays = "Hinzugefügt vor (Tagen)", starred = "Favorit"
        var isText: Bool { [.title, .artist, .album, .genre, .suffix].contains(self) }
        var ops: [Op] {
            if isText { return [.contains, .containsNot, .equals] }
            return self == .starred ? [.isTrue, .isFalse] : [.atLeast, .atMost, .equals]
        }
    }
    enum Op: String, Codable {
        case contains = "enthält", containsNot = "enthält nicht", equals = "ist"
        case atLeast = "mindestens", atMost = "höchstens", isTrue = "ja", isFalse = "nein"
    }
    var id = UUID()
    var field = Field.genre
    var op = Op.contains
    var value = ""

    var isValid: Bool {
        if field == .starred { return true }
        return field.isText ? !value.trimmingCharacters(in: .whitespaces).isEmpty : number != nil
    }
    private var number: Double? { Double(value.replacingOccurrences(of: ",", with: ".")) }

    func matches(_ s: Song, now: Date = .now) -> Bool {
        switch field {
        case .title: return text(s.title)
        case .artist: return text(s.artist)
        case .album: return text(s.album)
        case .genre: return text(s.genre)
        case .suffix: return text(s.suffix)
        case .year: return compare(s.year.map(Double.init))
        case .rating: return compare(Double(s.userRating ?? 0))
        case .playCount: return compare(Double(s.playCount ?? 0))
        case .minutes: return compare(s.duration.map { Double($0) / 60 })
        case .addedDays:
            let day = s.created.flatMap { try? Date(String($0.prefix(10)), strategy: .iso8601.year().month().day()) }
            return compare(day.map { (now.timeIntervalSince($0) / 86400).rounded(.down) })
        case .starred: return (s.starred != nil) == (op == .isTrue)
        }
    }
    private func text(_ candidate: String?) -> Bool {
        let c = candidate ?? "", v = value.trimmingCharacters(in: .whitespaces)
        switch op {
        case .containsNot: return !c.localizedStandardContains(v)
        case .equals: return c.localizedCaseInsensitiveCompare(v) == .orderedSame
        default: return c.localizedStandardContains(v)
        }
    }
    private func compare(_ candidate: Double?) -> Bool {
        guard let candidate, let number else { return false }
        switch op {
        case .atLeast: return candidate >= number
        case .atMost: return candidate <= number
        default: return candidate == number
        }
    }
}

struct SmartPlaylist: Codable, Identifiable, Hashable {
    enum Sort: String, Codable, CaseIterable {
        case newest = "Neueste zuerst", title = "Titel", artist = "Interpret"
        case rating = "Beste Bewertung", plays = "Meistgespielt", random = "Zufall"
    }
    var id = UUID()
    var name = ""
    var matchAll = true
    var rules = [SmartRule()]
    var sort = Sort.newest
    var limit: Int?
    /// Playlist auf dem Server, die beim nächsten Speichern überschrieben wird.
    var serverID: String?

    var isValid: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && !rules.isEmpty && rules.allSatisfy(\.isValid)
    }

    func apply(to songs: [Song]) -> [Song] {
        var hits = songs.filter { s in
            matchAll ? rules.allSatisfy { $0.matches(s) } : rules.contains { $0.matches(s) }
        }
        switch sort {
        case .newest: hits.sort { ($0.created ?? "") > ($1.created ?? "") }
        case .title: hits.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .artist: hits.sort { ($0.artist ?? "").localizedStandardCompare($1.artist ?? "") == .orderedAscending }
        case .rating: hits.sort { ($0.userRating ?? 0) > ($1.userRating ?? 0) }
        case .plays: hits.sort { ($0.playCount ?? 0) > ($1.playCount ?? 0) }
        case .random: hits.shuffle()
        }
        return limit.map { Array(hits.prefix(max($0, 0))) } ?? hits
    }
}

enum SongSort: String, CaseIterable {
    case added = "Hinzugefügt", title = "Titel", artist = "Interpret", album = "Album", year = "Jahr"
    case duration = "Dauer", plays = "Wiedergaben", played = "Zuletzt gehört", rating = "Bewertung"

    /// Beschriftung für auf- und absteigend.
    var orders: (up: String, down: String) {
        switch self {
        case .added, .year, .played: ("Älteste zuerst", "Neueste zuerst")
        case .title, .artist, .album: ("A–Z", "Z–A")
        case .duration: ("Kürzeste zuerst", "Längste zuerst")
        case .plays: ("Wenigste zuerst", "Meiste zuerst")
        case .rating: ("Schlechteste zuerst", "Beste zuerst")
        }
    }
    var startsDown: Bool { ![.title, .artist, .album, .duration].contains(self) }

    func apply(to songs: [Song], down: Bool) -> [Song] {
        // Innerhalb gleicher Werte bleibt die Albumreihenfolge erhalten, auch bei Z–A.
        let base = songs.sorted { a, b in
            let order = (a.album ?? "").localizedStandardCompare(b.album ?? "")
            return order == .orderedSame ? (a.discNumber ?? 1, a.track ?? 0) < (b.discNumber ?? 1, b.track ?? 0) : order == .orderedAscending
        }
        func by<V>(_ value: (Song) -> V?, _ less: (V, V) -> Bool) -> [Song] {
            // Titel ohne Angabe stehen immer am Ende.
            let known = base.compactMap { s in value(s).map { (s, $0) } }.sorted { down ? less($1.1, $0.1) : less($0.1, $1.1) }.map(\.0)
            return known + base.filter { value($0) == nil }
        }
        let text: (String, String) -> Bool = { $0.localizedStandardCompare($1) == .orderedAscending }
        return switch self {
        case .added: by(\.created, <)
        case .title: by(\.title, text)
        case .artist: by(\.artist, text)
        case .album: by(\.album, text)
        case .year: by(\.year, <)
        case .duration: by(\.duration, <)
        case .plays: by({ $0.playCount ?? 0 }, <)
        case .played: by(\.played, <)
        case .rating: by({ $0.userRating ?? 0 }, <)
        }
    }
}
