import XCTest
@testable import CodexTouchBarNative

final class TouchBarPresentationPolicyTests: XCTestCase {
    func testLaunchAndWakeFollowOnlyThePersistentSwitch() {
        XCTAssertTrue(TouchBarPresentationPolicy.shouldPresentAtLaunch(persistent: true))
        XCTAssertFalse(TouchBarPresentationPolicy.shouldPresentAtLaunch(persistent: false))
        XCTAssertTrue(TouchBarPresentationPolicy.shouldRestoreAfterWake(persistent: true))
        XCTAssertFalse(TouchBarPresentationPolicy.shouldRestoreAfterWake(persistent: false))
    }

    func testSelfHealNeverStealsAnotherAppsTouchBar() {
        XCTAssertTrue(TouchBarPresentationPolicy.shouldSelfHeal(persistent: true, yieldingToApp: false))
        XCTAssertFalse(TouchBarPresentationPolicy.shouldSelfHeal(persistent: true, yieldingToApp: true))
        XCTAssertFalse(TouchBarPresentationPolicy.shouldSelfHeal(persistent: false, yieldingToApp: false))
        XCTAssertFalse(TouchBarPresentationPolicy.shouldSelfHeal(persistent: false, yieldingToApp: true))
    }

    func testNativeModeRepairRequiresOurBarToBeIntendedVisible() {
        XCTAssertTrue(TouchBarPresentationPolicy.shouldRepairNativeMode(mainBarShown: true, yieldingToApp: false))
        XCTAssertFalse(TouchBarPresentationPolicy.shouldRepairNativeMode(mainBarShown: false, yieldingToApp: false))
        XCTAssertFalse(TouchBarPresentationPolicy.shouldRepairNativeMode(mainBarShown: true, yieldingToApp: true))
    }

    func testAutoExpandOnlyWhenTouchBarIsFree() {
        XCTAssertTrue(TouchBarPresentationPolicy.shouldAutoExpand(
            persistent: true, yieldingToApp: false, systemOwnsTouchBar: false
        ))
        XCTAssertFalse(TouchBarPresentationPolicy.shouldAutoExpand(
            persistent: true, yieldingToApp: true, systemOwnsTouchBar: false
        ))
        XCTAssertFalse(TouchBarPresentationPolicy.shouldAutoExpand(
            persistent: true, yieldingToApp: false, systemOwnsTouchBar: true
        ))
        XCTAssertFalse(TouchBarPresentationPolicy.shouldAutoExpand(
            persistent: false, yieldingToApp: false, systemOwnsTouchBar: false
        ))
    }

    func testManualHideWindowExpiresAndCanBeForever() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let halfHour = ManualHideWindow(minutes: 30, startedAt: start)
        XCTAssertTrue(halfHour.isHidden(at: start.addingTimeInterval(60)))
        XCTAssertTrue(halfHour.isHidden(at: start.addingTimeInterval(29 * 60)))
        XCTAssertFalse(halfHour.isHidden(at: start.addingTimeInterval(31 * 60)))
        XCTAssertEqual(halfHour.label, "30 分钟")

        let forever = ManualHideWindow(
            minutes: ManualHideWindow.untilReopenedMinutes,
            startedAt: start
        )
        XCTAssertTrue(forever.isForever)
        XCTAssertNil(forever.until)
        XCTAssertTrue(forever.isHidden(at: start.addingTimeInterval(365 * 24 * 3600)))
        XCTAssertEqual(forever.label, "直到手动打开")
    }
}
