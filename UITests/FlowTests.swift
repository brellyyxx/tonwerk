import XCTest

/// Läuft gegen einen echten Navidrome-Server, den ci/server.sh startet.
final class FlowTests: XCTestCase {
    let app = XCUIApplication()

    func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func waitFor(_ e: XCUIElement, _ t: TimeInterval = 20) {
        XCTAssertTrue(e.waitForExistence(timeout: t), "fehlt: \(e)")
    }

    func elapsed() -> Int {
        let parts = app.staticTexts["elapsed"].label.split(separator: ":").compactMap { Int($0) }
        return parts.reduce(0) { $0 * 60 + $1 }
    }

    /// Prüft, dass die Wiedergabe wirklich läuft.
    func assertAdvances(_ message: String) {
        let start = elapsed()
        let moved = expectation(for: NSPredicate { _, _ in self.elapsed() >= start + 2 }, evaluatedWith: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 20), .completed, message)
    }

    func openAlbum(_ name: String) {
        app.tabBars.buttons["Mediathek"].tap()
        app.staticTexts["Alben"].firstMatch.tap()
        let tile = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        waitFor(tile)
        tile.tap()
        waitFor(app.buttons["playAll"])
    }

    /// Wartet auf den Titelwechsel und liefert die letzte Position des alten Titels.
    func positionAtChange() -> Int {
        let title = app.staticTexts["nowTitle"].label, limit = Date.now.addingTimeInterval(45)
        var last = 0
        while Date.now < limit {
            let now = elapsed()
            if app.staticTexts["nowTitle"].label != title { return last }
            last = now
        }
        XCTFail("Titel wechselt nicht")
        return last
    }

    /// Läuft nach testFlow und nutzt dessen Anmeldung.
    func testZCrossfadeAndEqualizer() {
        continueAfterFailure = false
        app.launchArguments = ["-crossfade", "10", "-eqOn", "YES", "-offlineMode", "NO"]
        app.launch()
        for album in ["Ogg Album", "Flac Album"] {
            openAlbum(album)
            // Download aus testFlow entfernen, damit FLAC wirklich gestreamt wird.
            let local = app.buttons["Download entfernen"].firstMatch
            if local.exists { local.tap(); waitFor(app.buttons["Herunterladen"].firstMatch) }
            app.buttons["playAll"].tap()
            app.buttons["miniPlayer"].tap()
            waitFor(app.staticTexts["nowTitle"])
            assertAdvances("\(album) spielt nicht")
            app.buttons["equalizer"].tap()
            waitFor(app.staticTexts["Wirkt auf den laufenden Titel."])
            shot("08-equalizer")
            app.buttons["Fertig"].tap()

            // Titel dauern 30 s, mit 10 s Überblendung beginnt der nächste bei 20 s.
            for _ in 1...2 {
                let position = positionAtChange()
                XCTAssertTrue((18...22).contains(position), "\(album): Wechsel bei \(position) s")
                assertAdvances("\(album) spielt nach dem Überblenden nicht")
            }
            // Pause mitten in der Überblendung, danach normal weiter.
            app.buttons["playPause"].tap()
            let paused = elapsed()
            sleep(3)
            XCTAssertLessThanOrEqual(elapsed(), paused + 1)
            app.buttons["playPause"].tap()
            assertAdvances("\(album) spielt nach der Pause nicht")
            app.swipeDown(velocity: .fast)
            app.navigationBars.buttons.firstMatch.tap()
            app.navigationBars.buttons.firstMatch.tap()
        }
        app.tabBars.buttons["Einstellungen"].tap()
        for (i, page) in ["Server & Mediathek", "Wiedergabe & Audio", "Darstellung", "Songtexte", "Scrobbeln & Statistik", "Downloads & Speicher"].enumerated() {
            let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", page)).firstMatch
            waitFor(row)
            row.tap()
            waitFor(app.navigationBars[page])
            sleep(1)
            if page == "Server & Mediathek" { waitFor(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Navidrome'")).firstMatch) }
            if page == "Wiedergabe & Audio" {
                app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Equalizer'")).firstMatch.tap()
                waitFor(app.navigationBars["Equalizer"])
                app.navigationBars.buttons.firstMatch.tap()
                waitFor(app.navigationBars[page])
            }
            if page == "Darstellung" { app.buttons["Randlos"].tap() }
            if page == "Downloads & Speicher" {
                app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Geladene Musik'")).firstMatch.tap()
                waitFor(app.navigationBars["Downloads"])
                app.navigationBars.buttons.firstMatch.tap()
                waitFor(app.navigationBars[page])
            }
            shot("1\(i)-seite")
            if page == "Scrobbeln & Statistik" {
                app.buttons["Hörstatistik"].tap()
                waitFor(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Hörzeit, '")).firstMatch); sleep(1); shot("16-statistik")
                app.navigationBars.buttons.firstMatch.tap()
            }
            app.navigationBars.buttons.firstMatch.tap()
        }
        app.buttons["miniPlayer"].tap()
        waitFor(app.staticTexts["nowTitle"]); sleep(1); shot("17-randlos")
        app.buttons["Player schließen"].tap()
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    func testFlow() {
        continueAfterFailure = false
        app.launch()
        let address = app.textFields["address"]
        waitFor(address)
        address.tap(); address.typeText("http://127.0.0.1:4533")
        app.textFields["Benutzername"].tap(); app.textFields["Benutzername"].typeText("admin")
        app.secureTextFields.firstMatch.tap(); app.secureTextFields.firstMatch.typeText("ci-test-only")
        app.buttons["Verbinden"].tap()

        // iOS kann anbieten, das Passwort zu sichern.
        let later = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Not Now"]
        if later.waitForExistence(timeout: 5) { later.tap() }
        waitFor(app.staticTexts["Neu hinzugefügt"])
        sleep(2); shot("01-start")

        openAlbum("Flac Album"); sleep(1); shot("02-album")
        app.buttons["playAll"].tap()
        waitFor(app.buttons["miniPlayer"])
        app.buttons["miniPlayer"].tap()
        waitFor(app.staticTexts["nowTitle"])
        assertAdvances("FLAC spielt nicht")
        shot("03-player")

        app.buttons["Songtext"].tap()
        waitFor(app.buttons["activeLyric"]); shot("04-songtext")
        app.swipeDown(velocity: .fast)
        waitFor(app.buttons["Warteschlange"])
        app.buttons["Warteschlange"].tap()
        waitFor(app.navigationBars["Warteschlange"]); sleep(1); shot("05-warteschlange")
        app.buttons["Schließen"].tap()

        // Titelende: der nächste Titel startet von selbst.
        let first = app.staticTexts["nowTitle"].label
        app.sliders.firstMatch.adjust(toNormalizedSliderPosition: 0.9)
        let changed = expectation(for: NSPredicate { _, _ in self.app.staticTexts["nowTitle"].label != first }, evaluatedWith: nil)
        wait(for: [changed], timeout: 25)
        assertAdvances("Nächster Titel startet nicht")
        app.swipeDown(velocity: .fast)

        // Download
        app.buttons["Herunterladen"].firstMatch.tap()
        waitFor(app.buttons["Download entfernen"].firstMatch, 40)
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()

        // Ogg kann iOS nicht direkt: der Server wandelt um, Spulen startet den Stream neu.
        openAlbum("Ogg Album")
        app.buttons["playAll"].tap()
        app.buttons["miniPlayer"].tap()
        waitFor(app.staticTexts["nowTitle"])
        assertAdvances("Umgewandelter Stream spielt nicht")
        app.sliders.firstMatch.adjust(toNormalizedSliderPosition: 0.5)
        sleep(1)
        XCTAssertGreaterThan(elapsed(), 8)
        assertAdvances("Umgewandelter Stream spielt nach dem Spulen nicht")
        app.swipeDown(velocity: .fast)
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()

        // Offline aus dem Download spielen
        app.switches["Offline-Modus"].switches.firstMatch.tap()
        app.swipeUp()
        app.staticTexts["Downloads"].firstMatch.tap()
        waitFor(app.buttons["playAll"]); shot("06-downloads")
        app.buttons["playAll"].tap()
        app.buttons["miniPlayer"].tap()
        assertAdvances("Download spielt offline nicht")
        app.swipeDown(velocity: .fast)
        app.tabBars.buttons["Einstellungen"].tap(); sleep(1); shot("07-einstellungen")
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }
}
