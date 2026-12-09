import XCTest

/// App Store captures on demo data (release kit, step 5). Runs only when SCREENSHOT_DIR is set:
/// `TEST_RUNNER_SCREENSHOT_DIR=$PWD/docs/app-store/raw xcodebuild test … -only-testing:LofomatixUITests/StoreShotsUITests`
/// Captures are named without a number (`home.png`); the framer adds `01-`, `02-`. Upload order is in
/// docs/app-store/captions.json: home, match, game, iq, play, series.
///
/// The demo live match (India chasing against Pakistan) is simulated from launch and ends after about a minute, so each
/// shot relaunches the app and captures within the first seconds.
final class StoreShotsUITests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard let path = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"], !path.isEmpty else {
            throw XCTSkip("SCREENSHOT_DIR not set")
        }
        dir = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    /// Fresh demo install: sample data, signed in, intro and team picker skipped, Indian English region.
    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "-resetData", "-demoData", "-skipTeamPicker",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_IN"] + extra
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 15), "home tab")
        return app
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        try? app.screenshot().pngRepresentation.write(to: dir.appendingPathComponent("\(name).png"))
    }

    func test1Home() {
        let app = launch()
        sleep(4)
        capture(app, "home")
    }

    func test2MatchCentre() {
        let app = launch(["-deepLink", "lofomatix://live/mock-live"])
        sleep(6)
        capture(app, "match")
        app.swipeUp()
        sleep(2)
        capture(app, "iq")
    }

    func test3Play() {
        let app = launch(["-deepLink", "lofomatix://play"])
        sleep(5)
        capture(app, "play")
    }

    func test4Game() {
        let app = launch(["-deepLink", "lofomatix://play/superover", "-autoBat"])
        sleep(10)
        capture(app, "game")
    }

    func test5Series() {
        let app = launch(["-deepLink", "lofomatix://series"])
        sleep(5)
        capture(app, "series")
    }
}
