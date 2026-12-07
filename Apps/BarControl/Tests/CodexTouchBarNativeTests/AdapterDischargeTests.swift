import XCTest
@testable import CodexTouchBarNative

@MainActor
final class AdapterDischargeTests: XCTestCase {
    func testNoPowerAllocationPolicyMayDisconnectTheWallCharger() {
        for policy in PowerFlowPolicy.allCases {
            for batteryPercent in [nil, 0, 19, 20, 80, 100] as [Int?] {
                XCTAssertFalse(
                    AdapterDischargeController.shouldKeepCut(
                        policy: policy,
                        macBatteryPercent: batteryPercent
                    ),
                    "\(policy) at \(String(describing: batteryPercent))% must leave wall charging alone"
                )
            }
        }
    }

    func testHelperPathIsAbsolute() {
        XCTAssertTrue(AdapterDischargeController.helperPath.hasPrefix("/Library/"))
    }
}
