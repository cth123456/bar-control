import XCTest
@testable import CodexTouchBarNative

final class PowerSleepGuardTests: XCTestCase {
    func testThresholdIsTenPointsBelowTrickleLower() {
        XCTAssertEqual(PowerSleepGuardPolicy.threshold(trickleLowerPercent: 70), 60)
        XCTAssertEqual(PowerSleepGuardPolicy.threshold(trickleLowerPercent: 80), 70)
        XCTAssertEqual(PowerSleepGuardPolicy.threshold(trickleLowerPercent: 90), 80)
        XCTAssertEqual(PowerSleepGuardPolicy.threshold(trickleLowerPercent: 50), 40)
        XCTAssertEqual(PowerSleepGuardPolicy.threshold(trickleLowerPercent: 5), 0)
    }

    func testHoldsAboveThresholdWhileDischargingOnBattery() {
        XCTAssertTrue(
            PowerSleepGuardPolicy.shouldHold(
                batteryPercent: 61,
                batteryIsCharging: false,
                externalPower: false,
                trickleLowerPercent: 70
            )
        )
    }

    func testReleasesAtThresholdWhenStillNotCharging() {
        XCTAssertFalse(
            PowerSleepGuardPolicy.shouldHold(
                batteryPercent: 60,
                batteryIsCharging: false,
                externalPower: false,
                trickleLowerPercent: 70
            )
        )
        XCTAssertFalse(
            PowerSleepGuardPolicy.shouldHold(
                batteryPercent: 59,
                batteryIsCharging: nil,
                externalPower: false,
                trickleLowerPercent: 70
            )
        )
    }

    func testHoldsWhenChargingOrExternalPowerEvenBelowThreshold() {
        XCTAssertTrue(
            PowerSleepGuardPolicy.shouldHold(
                batteryPercent: 60,
                batteryIsCharging: true,
                externalPower: false,
                trickleLowerPercent: 70
            )
        )
        XCTAssertTrue(
            PowerSleepGuardPolicy.shouldHold(
                batteryPercent: 59,
                batteryIsCharging: false,
                externalPower: true,
                trickleLowerPercent: 70
            )
        )
        XCTAssertTrue(
            PowerSleepGuardPolicy.shouldHold(
                batteryPercent: nil,
                batteryIsCharging: nil,
                externalPower: true,
                trickleLowerPercent: 70
            )
        )
    }

    func testUnknownBatteryWithoutPowerDoesNotHold() {
        XCTAssertFalse(
            PowerSleepGuardPolicy.shouldHold(
                batteryPercent: nil,
                batteryIsCharging: nil,
                externalPower: false,
                trickleLowerPercent: 70
            )
        )
    }

    func testDisabledGuardNeverHolds() {
        XCTAssertFalse(
            PowerSleepGuardPolicy.shouldHold(
                enabled: false,
                batteryPercent: 90,
                batteryIsCharging: true,
                externalPower: true,
                trickleLowerPercent: 70
            )
        )
    }

    func testLowerBandUsesItsOwnOffset() {
        XCTAssertTrue(
            PowerSleepGuardPolicy.shouldHold(
                batteryPercent: 41,
                batteryIsCharging: false,
                externalPower: false,
                trickleLowerPercent: 50
            )
        )
        XCTAssertFalse(
            PowerSleepGuardPolicy.shouldHold(
                batteryPercent: 40,
                batteryIsCharging: false,
                externalPower: false,
                trickleLowerPercent: 50
            )
        )
    }
}
