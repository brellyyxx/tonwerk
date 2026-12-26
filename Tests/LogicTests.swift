import SwiftUI
import XCTest
@testable import Tonwerk

final class LogicTests: XCTestCase {
    func song(_ id: String, genre: String? = nil, year: Int? = nil, rating: Int? = nil, suffix: String? = "flac", bitRate: Int? = 900, created: String? = nil) -> Song {
        Song(id: id, title: id, genre: genre, suffix: suffix, created: created, year: year, bitRate: bitRate, userRating: rating)
    }

    func testSmartRules() {
        let songs = [song("a", genre: "Indie Rock", year: 2021, rating: 5), song("b", genre: "Rock", year: 2010, rating: 5),
                     song("c", genre: "Jazz", year: 2022), song("d", year: nil)]
        var p = SmartPlaylist(name: "x", rules: [SmartRule(field: .genre, op: .contains, value: "rock"), SmartRule(field: .year, op: .atLeast, value: "2020")], sort: .title)
        XCTAssertEqual(p.apply(to: songs).map(\.id), ["a"])
        p.matchAll = false
        XCTAssertEqual(p.apply(to: songs).map(\.id), ["a", "b", "c"])
        p.limit = 2
        XCTAssertEqual(p.apply(to: songs).map(\.id), ["a", "b"])
        XCTAssertFalse(SmartRule(field: .year, op: .atLeast, value: "abc").isValid)
    }

    func testAddedDays() {
        let now = ISO8601DateFormatter().date(from: "2026-01-31T12:00:00Z")!
        let rule = SmartRule(field: .addedDays, op: .atMost, value: "30")
        XCTAssertTrue(rule.matches(song("a", created: "2026-01-10T08:00:00.123456789Z"), now: now))
        XCTAssertFalse(rule.matches(song("b", created: "2025-12-01T08:00:00Z"), now: now))
    }

    func testQuality() {
        XCTAssertNil(Quality.original.transcodeRate(for: song("a")))
        XCTAssertEqual(Quality.original.transcodeRate(for: song("a", suffix: "opus")), 320)
        XCTAssertEqual(Quality.k192.transcodeRate(for: song("a")), 192)
        XCTAssertNil(Quality.k192.transcodeRate(for: song("a", suffix: "mp3", bitRate: 128)))
    }

    /// Pegeländerung in dB, die ein Sinuston durch den Equalizer erfährt.
    func level(_ frequency: Double, _ gains: [Double]) -> Double {
        let eq = EQProcessor()
        eq.prepare(sampleRate: 44100, channels: 1)
        eq.set(gains: gains)
        var samples = (0..<44100).map { Float(sin(2 * .pi * frequency * Double($0) / 44100) * 0.5) }
        eq.process(&samples, frames: samples.count, stride: 1, channel: 0)
        return 20 * log10(Double(samples[22050...].map(abs).max()!) / 0.5)
    }

    func testEqualizer() {
        let flat = Array(repeating: 0.0, count: 10)
        XCTAssertEqual(level(1000, flat), 0, accuracy: 0.05)
        var cut = flat
        cut[5] = -12
        XCTAssertEqual(level(1000, cut), -12, accuracy: 0.3)
        XCTAssertEqual(level(62, cut), 0, accuracy: 0.3)
        // Anhebung: Zielband bleibt auf Vollpegel, der Rest sinkt entsprechend.
        var boost = flat
        boost[5] = 12
        XCTAssertEqual(level(1000, boost), 0, accuracy: 0.3)
        XCTAssertEqual(level(62, boost), -12, accuracy: 0.3)
    }

    func testLyricsAndTop() {
        let lines = LyricsSource.parse(lrc: "[ar:Wer]\n[00:12.50][01:02]Refrain\r\n[00:05.00] Anfang \nohne Zeit")
        XCTAssertEqual(lines, [LyricLine(start: 5000, value: "Anfang"), LyricLine(start: 12500, value: "Refrain"), LyricLine(start: 62000, value: "Refrain")])
        XCTAssertEqual(History.top(["b", "a", "b", "c", "a", "b"], 2).map(\.key), ["b", "a"])
    }

    func testSongSort() {
        func song(_ id: String, _ album: String, _ track: Int, created: String? = nil, plays: Int? = nil) -> Song {
            Song(id: id, title: "T" + id, album: album, created: created, track: track, playCount: plays)
        }
        let songs = [song("1", "B", 2, created: "2024-01-01"), song("2", "B", 1, created: "2025-01-01", plays: 3), song("3", "A", 1)]
        XCTAssertEqual(SongSort.added.apply(to: songs, down: true).map(\.id), ["2", "1", "3"])
        XCTAssertEqual(SongSort.added.apply(to: songs, down: false).map(\.id), ["1", "2", "3"])
        XCTAssertEqual(SongSort.album.apply(to: songs, down: true).map(\.id), ["2", "1", "3"])
        XCTAssertEqual(SongSort.title.apply(to: songs, down: true).map(\.id), ["3", "2", "1"])
        XCTAssertEqual(SongSort.plays.apply(to: songs, down: true).map(\.id), ["2", "3", "1"])
    }

    /// Schrift muss auf jeder Coverfarbe lesbar sein.
    func testToneContrast() {
        func contrast(_ a: Double, _ b: Double) -> Double { (max(a, b) + 0.05) / (min(a, b) + 0.05) }
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        func srgb(_ v: Double) -> Double { v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055 }
        // Der ganze Farbraum in groben Stufen.
        for n in 0..<125 {
            let p = [n / 25, n / 5 % 5, n % 5].map { Double($0) / 4 }
            let tone = Tone(pixels: [p]), d = tone.fitted(dark: true), h = tone.fitted(dark: false)
            let dark = Tone.luminance(d.r, d.g, d.b), light = Tone.luminance(h.r, h.g, h.b)
            // secondaryLabel dunkel: 235/235/245 mit 60 %.
            let gray = zip([d.r, d.g, d.b], [235.0, 235, 245]).map { linear(srgb($0) * 0.4 + $1 / 255 * 0.6) }
            XCTAssertGreaterThanOrEqual(contrast(Tone.luminance(gray[0], gray[1], gray[2]), dark), 4.5, "\(p)")
            XCTAssertGreaterThanOrEqual(contrast(0, light), 12, "\(p)")
            // Player: weiße Schrift auf jeder der neun Farben.
            for c in Tone(pixels: Array(repeating: p, count: 9)).mesh { XCTAssertGreaterThanOrEqual(contrast(1, Tone.luminance(c[0], c[1], c[2])), 4.5, "\(p)") }
        }
        // Eine kräftige Fläche gewinnt gegen viel Grau.
        let mixed = Tone(pixels: Array(repeating: [0.5, 0.5, 0.5], count: 12) + Array(repeating: [0.9, 0.1, 0.1], count: 4))
        XCTAssertGreaterThan(mixed.red, mixed.blue * 3)
        XCTAssertEqual(Theme.label(on: .orange), .black)
        XCTAssertEqual(Theme.label(on: Color(red: 0, green: 0.2, blue: 0.8)), .white)
    }

    func testDowntify() throws {
        let raw: [String: Any] = ["song_id": "x1", "name": "Titel", "artists": ["A", "B"], "duration": 61, "extra": true]
        let song = try XCTUnwrap(DowntifySong(raw))
        XCTAssertEqual([song.id, song.title, song.artist], ["x1", "Titel", "A, B"])
        XCTAssertEqual(song.raw["extra"] as? Bool, true)
        XCTAssertNil(song.video)
        XCTAssertEqual(DowntifySong(["song_id": "abc_DEF-123", "name": "x"])?.video, "abc_DEF-123")
        XCTAssertNil(DowntifySong(["name": "ohne Kennung", "song_id": "", "url": ""]))
        let job = try XCTUnwrap(DowntifyJob(["song": raw, "status": "downloading", "progress": 42.5]))
        XCTAssertTrue(job.isActive)
        XCTAssertEqual(job.progress, 0.425, accuracy: 0.001)
        XCTAssertTrue(Downtify.isLink("https://open.spotify.com/track/1"))
        XCTAssertFalse(Downtify.isLink("http"))
    }

    func testLinksAndErrors() throws {
        let api = try API(address: " http://host:4533/music/ ", user: "a+b", password: "geheim")
        let link = api.link("search3", [("query", "AC/DC & c++")]).absoluteString
        XCTAssertTrue(link.hasPrefix("http://host:4533/music/rest/search3.view?u=a%2Bb&"), link)
        XCTAssertTrue(link.hasSuffix("query=AC/DC%20%26%20c%2B%2B"), link)
        XCTAssertFalse(link.contains("geheim"))
        XCTAssertThrowsError(try API(address: "ftp://x", user: "a", password: "b"))
        XCTAssertThrowsError(try API.decode(Data(#"{"subsonic-response":{"status":"failed","version":"1.16.1","error":{"code":40,"message":"x"}}}"#.utf8)))
    }
}
