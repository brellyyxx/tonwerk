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
