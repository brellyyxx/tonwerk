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

    /// Zieht ein Sheet an seiner Kopfzeile auf die angegebene Bildschirmhöhe.
    func drag(_ e: XCUIElement, to y: CGFloat) {
        e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: y)))
        sleep(1)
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
            // SwiftUI verschachtelt Menüs in zwei Knöpfe, tap() hält den äußeren für verdeckt.
            app.buttons["Mehr"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            waitFor(app.buttons["Schlaftimer"].firstMatch); sleep(1); shot("18-mehr")
            app.buttons["Equalizer"].firstMatch.tap()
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

    /// Letztes Lied über dem Mini-Player, Lieder eines Interpreten, Sortierung.
    func testZLibrary() {
        continueAfterFailure = false
        app.launchArguments = ["-offlineMode", "NO"]
        app.launch()
        openAlbum("Flac Album")
        waitFor(app.buttons["miniPlayer"])
        app.swipeUp(); app.swipeUp(); sleep(1); shot("30-album-ende")
        let last = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '3, Flac Titel 3'")).firstMatch
        waitFor(last)
        XCTAssertLessThanOrEqual(last.frame.maxY, app.buttons["miniPlayer"].frame.minY, "Letztes Lied liegt unter dem Mini-Player")
        app.swipeDown(); app.swipeDown()

        app.buttons["Testband"].firstMatch.tap()
        waitFor(app.buttons["Lieder"])
        app.buttons["Lieder"].tap()
        let rows = app.buttons.matching(NSPredicate(format: "label MATCHES '(Flac|Ogg) Titel [0-9], .*0:30'"))
        waitFor(rows.firstMatch); sleep(1); shot("31-interpret")
        XCTAssertEqual(rows.count, 3)
        for _ in 1...3 { app.navigationBars.buttons.firstMatch.tap(); sleep(1) }

        app.staticTexts["Titel"].firstMatch.tap()
        waitFor(rows.firstMatch); shot("32-titel")
        func choose(_ option: String) {
            app.buttons["Sortieren"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let item = app.buttons[option].firstMatch
            waitFor(item); sleep(1)
            if option == "Titel" { shot("33-sortieren") }
            item.tap(); sleep(1)
        }
        choose("Titel")
        XCTAssertTrue(rows.firstMatch.label.hasPrefix("Flac Titel 1"), rows.firstMatch.label)
        choose("Z–A")
        XCTAssertTrue(rows.firstMatch.label.hasPrefix("Ogg Titel 3"), rows.firstMatch.label)
        shot("34-sortiert")
    }

    /// Nur Bilder: helles Design und sehr große Schrift.
    func testZLook() {
        for (i, extra) in [["-appearance", "1"], ["-appearance", "2"], ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]].enumerated() {
            app.launchArguments = ["-offlineMode", "NO"] + extra
            app.launch()
            waitFor(app.staticTexts["Neu hinzugefügt"]); sleep(3); shot("4\(i)-start")
            if i == 1 {
                app.swipeLeft(); app.scrollViews.firstMatch.swipeUp(); sleep(1); shot("48-start-unten")
            }
            openAlbum(i == 1 ? "Klangfarben" : "Klares Wasser"); sleep(2); shot("5\(i)-album")
            for _ in 1...2 { app.navigationBars.buttons.firstMatch.tap(); sleep(1) }
            shot("6\(i)-mediathek")
            app.buttons["miniPlayer"].tap(); sleep(2); shot("7\(i)-player")
            app.buttons["Player schließen"].tap(); sleep(1)
        }
    }

    /// Echter Downtify-Server. Suche und Download hängen von YouTube ab, deshalb sind nur Anmeldung und Bedienung Pflicht.
    func testZZDowntify() throws {
        continueAfterFailure = false
        app.launchArguments = ["-offlineMode", "NO"]
        app.launch()
        app.tabBars.buttons["Einstellungen"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Downtify'")).firstMatch.tap()
        let address = app.textFields["downtifyAddress"]
        waitFor(address)
        address.tap(); address.typeText("http://127.0.0.1:8000")
        app.textFields["Benutzername"].tap(); app.textFields["Benutzername"].typeText("admin")
        app.secureTextFields.firstMatch.tap(); app.secureTextFields.firstMatch.typeText("falsch")
        app.buttons["Verbinden"].tap()
        waitFor(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Downtify lehnt'")).firstMatch)
        app.secureTextFields.firstMatch.tap()
        app.secureTextFields.firstMatch.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 10) + "downtify")
        app.buttons["Verbinden"].tap()
        let later = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Not Now"]
        if later.waitForExistence(timeout: 5) { later.tap() }
        waitFor(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Verbunden'")).firstMatch); shot("20-downtify")

        app.tabBars.buttons["Suche"].tap()
        app.buttons["Downtify"].firstMatch.tap(); sleep(1); shot("21-leer")
        app.searchFields.firstMatch.tap(); app.searchFields.firstMatch.typeText("https://www.deezer.com/album/302127")
        XCTAssertTrue(app.buttons["Alle 14 Titel laden"].waitForExistence(timeout: 60), "Album-Link wird nicht aufgelöst"); shot("28-link")
        app.buttons["Text löschen"].firstMatch.tap()
        app.searchFields.firstMatch.tap(); app.searchFields.firstMatch.typeText("Kevin MacLeod Monkeys Spinning Monkeys")
        let load = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Laden: '")).firstMatch
        let found = load.waitForExistence(timeout: 60)
        shot("22-treffer")
        try XCTSkipUnless(found, "YouTube-Suche liefert auf dem CI-Rechner nichts")

        // ci/server.sh legt für den ersten Treffer einen Ton in Downtifys Zwischenspeicher, der zweite geht nur als Ausschnitt.
        let hits = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Vorhören: '")), status = app.staticTexts["previewStatus"]
        hits.element(boundBy: 0).tap()
        let full = expectation(for: NSPredicate(format: "label MATCHES 'Vorhören · 0:0[2-9].*'"), evaluatedWith: status)
        wait(for: [full], timeout: 40); shot("26-vorhoeren")
        hits.element(boundBy: 1).tap()
        let clip = expectation(for: NSPredicate(format: "label MATCHES 'Ausschnitt · 0:0[2-9].*'"), evaluatedWith: status)
        let clipResult = XCTWaiter.wait(for: [clip], timeout: 150); shot("27-ausschnitt")
        if clipResult == .completed { app.buttons["Vorhören beenden"].tap() } else if app.alerts.firstMatch.exists { app.alerts.buttons["OK"].tap() }
        XCTAssertFalse(status.waitForExistence(timeout: 2))

        load.tap(); sleep(3); shot("23-laden")
        app.buttons["Text löschen"].firstMatch.tap()
        waitFor(app.staticTexts.matching(NSPredicate(format: "label ==[c] 'Warteschlange'")).firstMatch)
        let retry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Erneut laden: '")).firstMatch, limit = Date.now.addingTimeInterval(150)
        while !app.staticTexts["Fertig"].exists, !retry.exists, Date.now < limit { sleep(1) }
        let done = app.staticTexts["Fertig"].exists
        shot("24-warteschlange")
        try XCTSkipUnless(done, "YouTube-Download auf dem CI-Rechner nicht möglich")
        // Der Titel muss danach in Navidrome auftauchen.
        app.buttons["Mediathek"].firstMatch.tap()
        sleep(10)
        app.searchFields.firstMatch.tap(); app.searchFields.firstMatch.typeText("Monkeys")
        waitFor(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Monkeys Spinning'")).firstMatch, 30); shot("25-mediathek")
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
        waitFor(app.buttons["activeLyric"]); sleep(1); shot("04-songtext")
        let title = app.descendants(matching: .any)["lyricsTitle"].firstMatch
        let top = title.frame.minY
        drag(title, to: 0.1); shot("09-songtext-gross")
        XCTAssertLessThan(title.frame.minY, top - 100, "Songtext lässt sich nicht groß ziehen")
        for _ in 1...3 where title.exists { drag(title, to: 0.98) }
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
