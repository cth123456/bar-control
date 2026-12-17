import XCTest
@testable import CodexTouchBarNative

final class TouchBarBrightnessPolicyTests: XCTestCase {
    func testOnePercentManualChangesAreAppliedButMaintenanceDoesNotLoop() {
        XCTAssertTrue(TouchBarBrightnessPolicy.shouldAdjust(current: 0.8, target: 0.81, targetChanged: true, userRequested: true))
        XCTAssertTrue(TouchBarBrightnessPolicy.shouldAdjust(current: 0.81, target: 0.8, targetChanged: true, userRequested: true))
        XCTAssertFalse(TouchBarBrightnessPolicy.shouldAdjust(current: 0.805, target: 0.81, targetChanged: true))
        XCTAssertFalse(TouchBarBrightnessPolicy.shouldAdjust(current: .nan, target: 0.81, targetChanged: true, userRequested: true))
    }

    func testManualPercentPersistsAsIntegerAndReadsAsNumber() {
        let suite = "TouchBarBrightnessTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(61, forKey: TouchBarBrightnessPolicy.manualPercentKey)
        let stored = (defaults.object(forKey: TouchBarBrightnessPolicy.manualPercentKey) as? NSNumber)?.doubleValue
        XCTAssertEqual(stored, 61)
        XCTAssertEqual(TouchBarBrightnessPolicy.clampedPercent(stored ?? 80), 61)
    }

    func testManualBrightnessOverridesIdleAndAutomatic() {
        XCTAssertEqual(TouchBarBrightnessPolicy.targetBrightness(automatic: true, manualPercent: 35, idle: false), 0.35)
        XCTAssertEqual(TouchBarBrightnessPolicy.targetBrightness(automatic: true, manualPercent: 35, idle: true), 0.35)
        XCTAssertEqual(TouchBarBrightnessPolicy.targetBrightness(automatic: false, manualPercent: 62, idle: true), 0.62)
        XCTAssertNil(TouchBarBrightnessPolicy.targetBrightness(automatic: false, manualPercent: nil, idle: false))
        XCTAssertEqual(TouchBarBrightnessPolicy.targetBrightness(automatic: true, manualPercent: nil, idle: true), 0.8)
    }

    func testAutomaticActiveAndIdleTargetsAreIndependentlyCustomizable() {
        XCTAssertEqual(
            TouchBarBrightnessPolicy.targetBrightness(automatic: true, manualPercent: nil, idle: false,
                                                       activePercent: 72, idlePercent: 34),
            0.72
        )
        XCTAssertEqual(
            TouchBarBrightnessPolicy.targetBrightness(automatic: true, manualPercent: nil, idle: true,
                                                       activePercent: 72, idlePercent: 34),
            0.34
        )
        XCTAssertEqual(
            TouchBarBrightnessPolicy.targetBrightness(automatic: true, manualPercent: 49, idle: true,
                                                       activePercent: 72, idlePercent: 34),
            0.49
        )
    }

    func testAutomaticBrightnessDefaultsAndStoredBandsRemainIndependent() {
        let suite = "TouchBarAutomaticBrightnessTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(TouchBarBrightnessPolicy.storedPercent(
            key: TouchBarBrightnessPolicy.automaticActivePercentKey,
            fallback: TouchBarBrightnessPolicy.defaultActivePercent, defaults: defaults
        ), 100)
        XCTAssertEqual(TouchBarBrightnessPolicy.storedPercent(
            key: TouchBarBrightnessPolicy.automaticIdlePercentKey,
            fallback: TouchBarBrightnessPolicy.defaultIdlePercent, defaults: defaults
        ), 80)

        defaults.set(67, forKey: TouchBarBrightnessPolicy.automaticActivePercentKey)
        defaults.set(29, forKey: TouchBarBrightnessPolicy.automaticIdlePercentKey)
        XCTAssertEqual(TouchBarBrightnessPolicy.storedPercent(
            key: TouchBarBrightnessPolicy.automaticActivePercentKey, fallback: 100, defaults: defaults
        ), 67)
        XCTAssertEqual(TouchBarBrightnessPolicy.storedPercent(
            key: TouchBarBrightnessPolicy.automaticIdlePercentKey, fallback: 80, defaults: defaults
        ), 29)
    }

    func testManualValuesCannotBlackOutTheBarOrExceedMaximum() {
        XCTAssertEqual(TouchBarBrightnessPolicy.clampedPercent(-10), 1)
        XCTAssertEqual(TouchBarBrightnessPolicy.clampedPercent(101), 100)
        XCTAssertEqual(TouchBarBrightnessPolicy.clampedPercent(.nan), 80)
        XCTAssertEqual(TouchBarBrightnessPolicy.clampedPercent(44.6), 45)
        XCTAssertTrue(TouchBarBrightnessPolicy.shouldAdjust(current: 0.8, target: 0.35, targetChanged: true))
        XCTAssertFalse(TouchBarBrightnessPolicy.shouldAdjust(current: 0.349, target: 0.35, targetChanged: true))
    }
    func testPhysicalBrightnessFloorAndIdleTransitionRespectQuantization() {
        XCTAssertTrue(TouchBarBrightnessPolicy.shouldAdjust(current: 0, target: 1, targetChanged: false))
        XCTAssertFalse(TouchBarBrightnessPolicy.shouldAdjust(current: 0.991, target: 1, targetChanged: false))
        XCTAssertTrue(TouchBarBrightnessPolicy.shouldAdjust(current: 0.991, target: 0.8, targetChanged: true))
        XCTAssertFalse(TouchBarBrightnessPolicy.shouldAdjust(current: 0.991, target: 0.8, targetChanged: false))
        XCTAssertTrue(TouchBarBrightnessPolicy.shouldAdjust(current: 0.9, target: 0.8, targetChanged: false, enforceTarget: true))
        XCTAssertFalse(TouchBarBrightnessPolicy.shouldAdjust(current: 0.805, target: 0.8, targetChanged: false, enforceTarget: true))
        XCTAssertFalse(TouchBarBrightnessPolicy.shouldAdjust(current: -1, target: 1, targetChanged: true))
        XCTAssertFalse(TouchBarBrightnessPolicy.shouldAdjust(current: .nan, target: 1, targetChanged: true))
        XCTAssertFalse(TouchBarBrightnessPolicy.shouldAdjust(current: 0, target: 1.1, targetChanged: true))
    }

    func testTypingAndMouseUsePreventDimmingWithoutTouchingAModule() {
        XCTAssertFalse(TouchBarBrightnessPolicy.isIdle(touchBarIdle: 300, macIdle: 0.1, delay: 15))
        XCTAssertFalse(TouchBarBrightnessPolicy.isIdle(touchBarIdle: 300, macIdle: 14.9, delay: 15))
        XCTAssertTrue(TouchBarBrightnessPolicy.isIdle(touchBarIdle: 300, macIdle: 15, delay: 15))
    }

    func testTouchBarDetailsAndScrollingKeepItBrightWhileMacInputIsIdle() {
        XCTAssertFalse(TouchBarBrightnessPolicy.isIdle(touchBarIdle: 0, macIdle: 300, delay: 15))
        XCTAssertTrue(TouchBarBrightnessPolicy.isIdle(touchBarIdle: 15, macIdle: 300, delay: 15))
        XCTAssertTrue(TouchBarBrightnessPolicy.isIdle(touchBarIdle: 30, macIdle: .infinity, delay: 15))
    }
}
