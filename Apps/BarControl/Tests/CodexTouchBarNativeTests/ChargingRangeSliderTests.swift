import XCTest
@testable import CodexTouchBarNative

@MainActor
final class ChargingRangeSliderTests: XCTestCase {
    func testCustomRangeUsesFiftyToOneHundredAndKeepsGap() {
        XCTAssertEqual(
            ChargingRangeSlider.normalized(lower: 50, upper: 100, range: 50...100).lower,
            50
        )
        XCTAssertEqual(
            ChargingRangeSlider.normalized(lower: 50, upper: 100, range: 50...100).upper,
            100
        )
        let movedLower = ChargingRangeSlider.normalized(lower: 99, upper: 90, range: 50...100, changed: .lower)
        XCTAssertEqual(movedLower.lower, 89)
        XCTAssertEqual(movedLower.upper, 90)
        let movedUpper = ChargingRangeSlider.normalized(lower: 90, upper: 90, range: 50...100, changed: .upper)
        XCTAssertEqual(movedUpper.lower, 90)
        XCTAssertEqual(movedUpper.upper, 91)
    }

    func testBalancedRangeModelRetainsBothEndpoints() {
        XCTAssertEqual(PowerFlowPolicyStore.balancedPercentRange, 50...100)
    }
}
