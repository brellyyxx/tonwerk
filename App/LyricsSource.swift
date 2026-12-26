import Foundation

enum LyricsSource {
    static func parse(lrc: String) -> [LyricLine] {
        var lines: [LyricLine] = []
        for row in lrc.split(whereSeparator: \.isNewline) {
            // Eine Zeile kann mehrere Zeitmarken tragen: [00:12.00][00:47.30]Text
            let stamps = row.matches(of: #/\[(\d+):(\d+(?:\.\d+)?)\]/#)
            guard let end = stamps.last?.range.upperBound else { continue }
            let text = row[end...].trimmingCharacters(in: .whitespaces)
            for s in stamps { lines.append(LyricLine(start: Int((Double(s.1)! * 60 + Double(s.2)!) * 1000), value: text)) }
        }
        return lines.sorted { ($0.start ?? 0) < ($1.start ?? 0) }
    }

    /// Erst der eigene Server, danach LRCLIB, falls in den Einstellungen erlaubt.
    @MainActor static func load(_ song: Song) async throws -> Lyrics? {
        let all = try await Store.shared.call("getLyricsBySongId", [("id", song.id)]).lyricsList?.structuredLyrics ?? []
        if let hit = all.first(where: \.synced) ?? all.first, hit.line?.isEmpty == false { return hit }
        guard UserDefaults.standard.bool(forKey: "onlineLyrics"), !Store.shared.isOffline, let artist = song.artist else { return nil }
        var url = URLComponents(string: "https://lrclib.net/api/get")!
        url.queryItems = [URLQueryItem(name: "track_name", value: song.title), URLQueryItem(name: "artist_name", value: artist)]
            + (song.album.map { [URLQueryItem(name: "album_name", value: $0)] } ?? [])
            + (song.duration.map { [URLQueryItem(name: "duration", value: "\($0)")] } ?? [])
        url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        struct Hit: Decodable { var syncedLyrics, plainLyrics: String? }
        let (data, response) = try await URLSession.shared.data(from: url.url!)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        let hit = try JSONDecoder().decode(Hit.self, from: data)
        if let synced = hit.syncedLyrics, !synced.isEmpty { return Lyrics(synced: true, line: parse(lrc: synced)) }
        return hit.plainLyrics.map { Lyrics(synced: false, line: $0.components(separatedBy: "\n").map { LyricLine(value: $0) }) }
    }
}
