import XCTest

/** Coming back to Kinema while a video floats: by leaving, and by its button. */
final class ReturnTests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private lazy var out = URL(fileURLWithPath: env["SHOTS"] ?? "/tmp/probe")
    private lazy var app = XCUIApplication(bundleIdentifier: env["TARGET"]!)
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
        check("browsing after coming back", browsing(), false)
        away(); app.activate(); sleep(3); shot("05-back-again")
        check("browsing after coming back a second time", browsing(), false)

        // Its button: it keeps floating then.
        let button = app.buttons["Picture in Picture"].firstMatch
        if !button.waitForExistence(timeout: 1) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        if button.waitForExistence(timeout: 3) {
            shot("06-controls")
            button.tap(); sleep(4); shot("07-floating")
            check("browsing with Picture in Picture by hand", browsing(), true)
            away(); app.activate(); sleep(3); shot("08-back-floating")
            check("browsing after coming back with it", browsing(), true)
            app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Settings'")).firstMatch.tap(); sleep(2)
            app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Playback'")).firstMatch.tap(); sleep(2)
            let toggle = app.switches["Open on the player"].firstMatch
            for _ in 0..<8 where !(toggle.exists && toggle.isHittable) { app.swipeUp(); sleep(1) }
            shot("09-settings")
            check("the switch is there", toggle.exists, true)
            if toggle.exists {
                toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
                sleep(1); say("the switch is now \(toggle.value ?? "?")")
            }
        } else { say("no Picture in Picture button here"); shot("06-no-button") }
        XCTAssertEqual(failures, 0)
    }
}
