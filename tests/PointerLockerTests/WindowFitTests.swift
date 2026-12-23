import XCTest
@testable import PointerLocker

final class WindowFitTests: XCTestCase {
    private let screen = CGSize(width: 1194, height: 834)

    func testFullScreenInEitherOrientation() {
        XCTAssertTrue(WindowFit.isFullScreen(window: screen, screen: screen))
        XCTAssertTrue(WindowFit.isFullScreen(window: CGSize(width: 834, height: 1194), screen: screen))
    }

    func testSubPointRoundingStillCounts() {
        XCTAssertTrue(WindowFit.isFullScreen(window: CGSize(width: 1193.6, height: 834.2), screen: screen))
    }

    func testAResizedWindowIsNotFullScreen() {
        XCTAssertFalse(WindowFit.isFullScreen(window: CGSize(width: 900, height: 700), screen: screen))
        XCTAssertFalse(WindowFit.isFullScreen(window: CGSize(width: 1194, height: 700), screen: screen))
    }

    func testNoWindowYetIsNotFullScreen() {
        XCTAssertFalse(WindowFit.isFullScreen(window: .zero, screen: screen))
    }

    func testPromptTellsPeopleWhatToDo() {
        XCTAssertTrue(WindowFit.prompt.contains("Maximize"))
    }
}
