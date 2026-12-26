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
