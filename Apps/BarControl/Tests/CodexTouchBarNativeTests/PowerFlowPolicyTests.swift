import XCTest
@testable import CodexTouchBarNative

final class PowerFlowPolicyTests: XCTestCase {
    func testBalancedStaysBalancedWhenBothDevicesAreAtLeastTwentyPercent() {
        XCTAssertEqual(
            PowerFlowPolicy.balanced.resolved(macBatteryPercent: 20, externalBatteryPercent: 20),
            .balanced
        )
        XCTAssertEqual(
            PowerFlowPolicy.balanced.resolved(macBatteryPercent: 80, externalBatteryPercent: 65),
            .balanced
        )
    }

    func testBalancedPrioritizesChargingWhenMacIsBelowTwentyPercent() {
        XCTAssertEqual(
            PowerFlowPolicy.balanced.resolved(macBatteryPercent: 19, externalBatteryPercent: 80),
            .charging
        )
    }

    func testBalancedPrioritizesDischargingWhenExternalDeviceIsBelowTwentyPercent() {
        XCTAssertEqual(
            PowerFlowPolicy.balanced.resolved(macBatteryPercent: 80, externalBatteryPercent: 19),
            .discharging
        )
    }

    func testBalancedPrioritizesChargingWhenBothDevicesAreBelowTwentyPercent() {
        XCTAssertEqual(
            PowerFlowPolicy.balanced.resolved(macBatteryPercent: 19, externalBatteryPercent: 19),
            .charging
        )
    }

    func testManualPoliciesIgnoreBatteryThresholds() {
        XCTAssertEqual(
            PowerFlowPolicy.charging.resolved(macBatteryPercent: 80, externalBatteryPercent: 10),
            .charging
        )
        XCTAssertEqual(
            PowerFlowPolicy.discharging.resolved(macBatteryPercent: 10, externalBatteryPercent: 80),
            .discharging
        )
    }

    func testBalancedStaysBalancedWhenExternalBatteryIsUnavailable() {
        XCTAssertEqual(
            PowerFlowPolicy.balanced.resolved(macBatteryPercent: 10, externalBatteryPercent: nil),
            .charging
        )
        XCTAssertEqual(
            PowerFlowPolicy.balanced.resolved(macBatteryPercent: 80, externalBatteryPercent: nil),
            .balanced
        )
    }

    func testExistingLowIPadDoesNotImmediatelyUndoManualSelection() {
        var context = ManualPowerPolicyContext(macBattery: 31, deviceBattery: 8, macLow: 30, deviceLow: 30)
        for percent in [8, 8, 9, 15, 29] {
            XCTAssertFalse(context.hasNewThresholdEvent(
                macBattery: 31, deviceBattery: percent, macLow: 30, deviceLow: 30
            ))
        }
    }

    func testMacCrossingLowThresholdReleasesManualOverride() {
        var context = ManualPowerPolicyContext(macBattery: 31, deviceBattery: 8, macLow: 30, deviceLow: 30)
        XCTAssertFalse(context.hasNewThresholdEvent(macBattery: 30, deviceBattery: 8, macLow: 30, deviceLow: 30))
        XCTAssertTrue(context.hasNewThresholdEvent(macBattery: 29, deviceBattery: 8, macLow: 30, deviceLow: 30))
    }

    func testDeviceRecoveryAndNewLowBothTriggerRules() {
        var context = ManualPowerPolicyContext(macBattery: 60, deviceBattery: 8, macLow: 30, deviceLow: 30)
        XCTAssertTrue(context.hasNewThresholdEvent(macBattery: 60, deviceBattery: 30, macLow: 30, deviceLow: 30))
        XCTAssertFalse(context.hasNewThresholdEvent(macBattery: 60, deviceBattery: 31, macLow: 30, deviceLow: 30))
        XCTAssertTrue(context.hasNewThresholdEvent(macBattery: 60, deviceBattery: 29, macLow: 30, deviceLow: 30))
    }

    func testUnknownBatteryIsNotMistakenForThresholdRecovery() {
        var context = ManualPowerPolicyContext(macBattery: 60, deviceBattery: 8, macLow: 30, deviceLow: 30)
        XCTAssertFalse(context.hasNewThresholdEvent(macBattery: nil, deviceBattery: nil, macLow: 30, deviceLow: 30))
        XCTAssertFalse(context.hasNewThresholdEvent(macBattery: 60, deviceBattery: 8, macLow: 30, deviceLow: 30))
        XCTAssertTrue(context.hasNewThresholdEvent(macBattery: 29, deviceBattery: nil, macLow: 30, deviceLow: 30))
    }

    func testInitiallyUnknownDeviceEstablishesBaselineWithoutUndoingClick() {
        var context = ManualPowerPolicyContext(macBattery: 60, deviceBattery: nil, macLow: 30, deviceLow: 30)
        XCTAssertFalse(context.hasNewThresholdEvent(macBattery: 60, deviceBattery: 8, macLow: 30, deviceLow: 30))
        XCTAssertTrue(context.hasNewThresholdEvent(macBattery: 60, deviceBattery: 30, macLow: 30, deviceLow: 30))
    }

    func testManualContextSurvivesRestart() throws {
        let original = ManualPowerPolicyContext(macBattery: 31, deviceBattery: 8, macLow: 30, deviceLow: 30)
        var restored = try JSONDecoder().decode(ManualPowerPolicyContext.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(restored, original)
        XCTAssertFalse(restored.hasNewThresholdEvent(macBattery: 31, deviceBattery: 8, macLow: 30, deviceLow: 30))
        XCTAssertTrue(restored.hasNewThresholdEvent(macBattery: 29, deviceBattery: 8, macLow: 30, deviceLow: 30))
    }
}
