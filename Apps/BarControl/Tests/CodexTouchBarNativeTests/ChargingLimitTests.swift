import XCTest
@testable import CodexTouchBarNative

final class ChargingLimitTests: XCTestCase {
    func testChargingPriorityRespectsConfiguredUpperLimit() {
        XCTAssertEqual(
            PowerFlowPolicy.charging.chargingLimitDecision(
                macBatteryPercent: 80,
                externalBatteryPercent: 10,
                balancedUpper: 90
            ),
            .hold(percent: 90)
        )
    }

    func testDischargingStopsChargingAtCurrentLevel() {
        // 优先放电 = 保持适配器供电、停止给电池充电：上限压到当前电量。
        XCTAssertEqual(
            PowerFlowPolicy.discharging.chargingLimitDecision(
                macBatteryPercent: 92,
                externalBatteryPercent: 90
            ),
            .hold(percent: 92)
        )
        // 低于固件下限时只能保持 80%。
        XCTAssertEqual(
            PowerFlowPolicy.discharging.chargingLimitDecision(
                macBatteryPercent: 55,
                externalBatteryPercent: 90
            ),
            .hold(percent: 80)
        )
    }

    func testSailingKeepsBatteryInsideBand() {
        // 达到上限：进入涓流放电阶段，目标切到下限。
        XCTAssertEqual(
            PowerFlowPolicy.balanced.chargingLimitDecision(
                macBatteryPercent: 91, externalBatteryPercent: 60, balancedLower: 80, balancedUpper: 90
            ),
            .hold(percent: 80)
        )
        XCTAssertEqual(
            PowerFlowPolicy.balanced.chargingLimitDecision(
                macBatteryPercent: 90, externalBatteryPercent: 60, balancedLower: 80, balancedUpper: 90
            ),
            .hold(percent: 80)
        )
        // 掉到下限：切回上限重新充。
        XCTAssertEqual(
            PowerFlowPolicy.balanced.chargingLimitDecision(
                macBatteryPercent: 80, externalBatteryPercent: 60, balancedLower: 80, balancedUpper: 90
            ),
            .hold(percent: 90)
        )
        XCTAssertEqual(
            PowerFlowPolicy.balanced.chargingLimitDecision(
                macBatteryPercent: 79, externalBatteryPercent: 60, balancedLower: 80, balancedUpper: 90
            ),
            .hold(percent: 90)
        )
        // 区间中间：保持当前迟滞阶段，不来回抖动。
        XCTAssertEqual(
            PowerFlowPolicy.balanced.chargingLimitDecision(
                macBatteryPercent: 85, externalBatteryPercent: 60, balancedLower: 80, balancedUpper: 90
            ),
            .hold(percent: 90)
        )
        XCTAssertEqual(
            PowerFlowPolicy.balanced.chargingLimitDecision(
                macBatteryPercent: 85, externalBatteryPercent: 60,
                balancedLower: 80, balancedUpper: 90, sailingActive: true
            ),
            .hold(percent: 80)
        )
    }

    func testBalancedHoldsAtConfigurableTarget() {
        XCTAssertEqual(
            PowerFlowPolicy.balanced.chargingLimitDecision(
                macBatteryPercent: 95, externalBatteryPercent: 65, balancedLower: 80, balancedUpper: 85
            ),
            .hold(percent: 80)
        )
        XCTAssertEqual(
            PowerFlowPolicy.balanced.chargingLimitDecision(
                macBatteryPercent: 95, externalBatteryPercent: 65, balancedLower: 85, balancedUpper: 90
            ),
            .hold(percent: 85)
        )
        // 50–79% 是自定义区间，决策本身保留用户值，不偷偷钳回 80%。
        XCTAssertEqual(
            PowerFlowPolicy.balanced.chargingLimitDecision(
                macBatteryPercent: 95, externalBatteryPercent: 65, balancedLower: 60, balancedUpper: 90
            ),
            .hold(percent: 60)
        )
    }

    func testEffectiveCustomLimitSupportsFiftyToSeventyNine() {
        XCTAssertEqual(ChargingLimitConstants.effectiveLimit(policyLimit: 50, maximum: 90, minimum: 50), 50)
        XCTAssertEqual(ChargingLimitConstants.effectiveLimit(policyLimit: 79, maximum: 90, minimum: 50), 79)
        XCTAssertEqual(ChargingLimitConstants.effectiveLimit(policyLimit: 50, maximum: 60, minimum: 50), 50)
    }

    func testBalancedBandHysteresisOnlyChangesAtEitherEndpoint() {
        XCTAssertTrue(PowerFlowPolicyStore.nextBalancedSailingState(
            batteryPercent: 90, lower: 50, upper: 90, wasSailing: false))
        XCTAssertTrue(PowerFlowPolicyStore.nextBalancedSailingState(
            batteryPercent: 70, lower: 50, upper: 90, wasSailing: true))
        XCTAssertFalse(PowerFlowPolicyStore.nextBalancedSailingState(
            batteryPercent: 50, lower: 50, upper: 90, wasSailing: true))
        XCTAssertFalse(PowerFlowPolicyStore.nextBalancedSailingState(
            batteryPercent: 70, lower: 50, upper: 90, wasSailing: false))
    }

    func testBalancedChargesWhenMacIsBelowTwentyPercent() {
        XCTAssertEqual(
            PowerFlowPolicy.balanced.chargingLimitDecision(
                macBatteryPercent: 19,
                externalBatteryPercent: 80
            ),
            .allowFullCharge
        )
        XCTAssertEqual(
            PowerFlowPolicy.balanced.chargingLimitDecision(
                macBatteryPercent: 19,
                externalBatteryPercent: 19
            ),
            .allowFullCharge
        )
    }

    func testBalancedHoldsWhenExternalBatteryIsLowButUnreadable() {
        // Below 80% the firmware charges regardless, so the hold value does
        // not need to change when the external device cannot be read.
        XCTAssertEqual(
            PowerFlowPolicy.balanced.chargingLimitDecision(
                macBatteryPercent: 19,
                externalBatteryPercent: nil
            ),
            .allowFullCharge
        )
        XCTAssertEqual(
            PowerFlowPolicy.balanced.chargingLimitDecision(
                macBatteryPercent: 80,
                externalBatteryPercent: nil,
                balancedLower: 80, balancedUpper: 85
            ),
            .hold(percent: 85)
        )
    }

    func testDecisionLimitPercentMatchesConstants() {
        XCTAssertEqual(ChargingLimitDecision.allowFullCharge.limitPercent, 100)
        XCTAssertEqual(ChargingLimitDecision.hold(percent: 80).limitPercent, 80)
    }

    @MainActor
    func testControllerReadsSnapshotWithoutCrashing() {
        let controller = ChargingLimitController.shared
        controller.refreshSnapshot()
        let summary = controller.summaryText
        XCTAssertFalse(summary.isEmpty)
        if !controller.snapshot.isSupported {
            XCTAssertEqual(summary, "不支持控制")
        }
    }
}
