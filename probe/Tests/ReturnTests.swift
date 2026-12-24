import XCTest

/** Coming back to Kinema while a video floats: by leaving, and by its button. */
final class ReturnTests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private lazy var out = URL(fileURLWithPath: env["SHOTS"] ?? "/tmp/probe")
    private lazy var app = XCUIApplication(bundleIdentifier: env["TARGET"]!)
    private lazy var stay = env["STAY"] == "1"
    private var said = ""
    private var failures = 0

    private func say(_ text: String) {
        said += "RETURN \(text)\n"
        try? said.write(to: out.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
    }
    private func shot(_ step: String) {
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: out.appendingPathComponent("return-\(step).png"))
    }
    private func check(_ what: String, _ is_: Bool, _ wanted: Bool) {
        if is_ != wanted { failures += 1 }
        say("\(is_ == wanted ? "ok  " : "FAIL") \(what): \(is_) (wanted \(wanted))")
    }
    /** The tabs are there: the player isn't open. */
    private func browsing() -> Bool {
        // It is in the list behind the player, too, so it has to be one that can be tapped.
        let tab = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Library'")).firstMatch
        return tab.waitForExistence(timeout: 4) && tab.isHittable
    }
    private func away() { XCUIDevice.shared.press(.home); sleep(4) }

    func testReturn() throws {
        app.activate()
        sleep(2)
        shot("01-before")
        check("browsing before leaving", browsing(), false)
        away(); shot("02-home")
        let from = Date()
        app.activate()
        for i in 0..<4 {
            shot("03-back-\(i)")
            say(String(format: "picture %d after %.1f s", i, Date().timeIntervalSince(from)))
        }
        sleep(1); shot("04-back")
        check("browsing after coming back", browsing(), stay)
        away(); app.activate(); sleep(3); shot("05-back-again")
        check("browsing after coming back a second time", browsing(), stay)

        if stay { settings(); XCTAssertEqual(failures, 0); return }

        // Its button: it keeps floating then. The first tap may only bring the buttons back.
        let button = app.buttons["Picture in Picture"].firstMatch
        if !button.waitForExistence(timeout: 1) { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        if button.waitForExistence(timeout: 3) {
            let place = button.frame
            say("the button is at \(place)")
            for i in 0..<6 {
                app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: place.midX, dy: place.midY)).tap()
                usleep(1_500_000); shot("06-tap-\(i)")
                let there = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Library'")).firstMatch
                if there.exists && there.isHittable { say("floating after \(i + 1) taps"); break }
            }
            sleep(2); shot("07-floating")
            check("browsing with Picture in Picture by hand", browsing(), true)
            away(); app.activate(); sleep(3); shot("08-back-floating")
            check("browsing after coming back with it", browsing(), true)
        } else { failures += 1; say("no Picture in Picture button here"); shot("06-no-button") }
        XCTAssertEqual(failures, 0)
    }

    /** The switch is in Settings, and off as it was set. */
    private func settings() {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Settings'")).firstMatch.tap(); sleep(3)
        shot("08-settings")
        let page = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Playback'")).firstMatch
        if page.waitForExistence(timeout: 5) { page.tap(); sleep(2) }
        let toggle = app.switches["Open on the player"].firstMatch
        for _ in 0..<8 where !(toggle.exists && toggle.isHittable) { app.swipeUp(); sleep(1) }
        shot("09-settings")
        say("the switch is there: \(toggle.exists), \(toggle.exists ? "\(toggle.value ?? "?")" : "")")
    }
}
