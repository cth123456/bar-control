import XCTest
@testable import CodexTouchBarNative

final class LoginItemControllerTests: XCTestCase {
    func testExplicitOffSurvivesLaunchReconciliation() {
        XCTAssertFalse(LoginItemController.requestedPreference(saved: false))
        XCTAssertTrue(LoginItemController.requestedPreference(saved: true))
        XCTAssertTrue(LoginItemController.requestedPreference(saved: nil),
                      "Existing installations historically enabled the login item")
    }
}
