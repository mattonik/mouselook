import XCTest
@testable import PointerLocker

@MainActor
final class MicrophoneAnswersTests: XCTestCase {
    private var savedDefaults: UserDefaults!

    override func setUp() {
        super.setUp()
        savedDefaults = Settings.defaults
        let suite = "MicrophoneAnswersTests.\(UUID())"
        Settings.defaults = UserDefaults(suiteName: suite)!
        Settings.defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        Settings.defaults = savedDefaults
        super.tearDown()
    }

    func testAnswersAreRememberedPerSite() {
        XCTAssertNil(Settings.microphoneAnswer(for: "play.geforcenow.com"))
        Settings.setMicrophoneAnswer(true, for: "play.geforcenow.com")
        Settings.setMicrophoneAnswer(false, for: "Example.com")
        XCTAssertEqual(Settings.microphoneAnswer(for: "play.geforcenow.com"), true)
        XCTAssertEqual(Settings.microphoneAnswer(for: "example.COM"), false)
        XCTAssertNil(Settings.microphoneAnswer(for: "figma.com"))
        XCTAssertEqual(Settings.microphone, .ask, "a site's answer must not change the global setting")
    }

    func testClearForgetsEverySite() {
        Settings.setMicrophoneAnswer(true, for: "a.com")
        Settings.clearMicrophoneAnswers()
        XCTAssertNil(Settings.microphoneAnswer(for: "a.com"))
    }
}
