import AppKit
import XCTest
@testable import CodexTouchBarNative

@MainActor
final class PowerFlowBranchLayoutTests: XCTestCase {
    private func metrics(
        externalPower: Bool = true,
        systemWatts: Double?,
        batteryWatts: Double?,
        usbOutputs: [USBPowerFlow] = [],
        cpuWatts: Double? = nil,
        gpuWatts: Double? = nil
    ) -> SystemMetrics {
        SystemMetrics(
            externalPower: externalPower,
            adapterLimitWatts: 70,
            inputWatts: systemWatts,
            inputVoltage: 20,
            inputCurrent: nil,
            systemWatts: systemWatts,
            batteryWatts: batteryWatts,
            batteryPercent: 90,
            batteryTemperature: 33,
            memoryPercent: 50,
            gpuPercent: 10,
            usbOutputs: usbOutputs,
            cpuWatts: cpuWatts,
            gpuWatts: gpuWatts
        )
    }

    func testAdapterConnectionKeepsZeroWattBatteryBranch() {
        let idle = metrics(systemWatts: 23.7, batteryWatts: 0)
        XCTAssertTrue(FrostedPowerFlowView.showsBatteryBranch(for: idle))
        let branches = FrostedPowerFlowView.mainBranchWatts(for: idle)
        XCTAssertEqual(branches.count, 2)
        XCTAssertEqual(branches[0], 0, accuracy: 0.0001)
        XCTAssertEqual(branches[1], 23.7, accuracy: 0.0001)
    }

    func testSecondLevelKeepsTwoVisibleCardsEvenWhenBothReadZero() {
        let heights = FrostedPowerFlowView.secondLevelCardHeights(
            batteryWatts: 0,
            systemWatts: 0
        )
        XCTAssertGreaterThan(heights.battery, 0)
        XCTAssertGreaterThan(heights.system, 0)
        XCTAssertEqual(heights.battery + heights.system, 456, accuracy: 0.01)
    }

    func testZeroWattGPUStaysVisibleBesideOtherHardware() {
        let zeroGPU = metrics(
            systemWatts: 22.7,
            batteryWatts: 0,
            gpuWatts: 0
        )
        XCTAssertEqual(
            FrostedPowerFlowView.displayedOutputNames(for: zeroGPU),
            ["GPU", "其他硬件"]
        )
        let watts = FrostedPowerFlowView.displayedOutputWatts(for: zeroGPU)
        XCTAssertEqual(watts.count, 2)
        XCTAssertEqual(watts[0], 0, accuracy: 0.0001)
        XCTAssertEqual(watts[1], 22.7, accuracy: 0.0001)
    }

    func testSingleReadableOutputGetsSecondTruthfulBranch() {
        let onlyOther = metrics(
            systemWatts: 22.7,
            batteryWatts: 0
        )
        XCTAssertEqual(
            FrostedPowerFlowView.displayedOutputNames(for: onlyOther),
            ["CPU", "其他硬件"]
        )
        let watts = FrostedPowerFlowView.displayedOutputWatts(for: onlyOther)
        XCTAssertEqual(watts.count, 2)
        XCTAssertTrue(watts[0].isNaN)
        XCTAssertEqual(watts[1], 22.7, accuracy: 0.0001)
    }

    func testSingleExternalOutputKeepsZeroWattInternalBranch() {
        let iPad = USBPowerFlow(
            portIndex: 1,
            name: "iPad",
            watts: 10,
            voltage: 5,
            current: 2
        )
        let onlyIPad = metrics(
            systemWatts: 10,
            batteryWatts: 0,
            usbOutputs: [iPad]
        )
        XCTAssertEqual(
            FrostedPowerFlowView.displayedOutputNames(for: onlyIPad),
            ["iPad", "其他硬件"]
        )
        let watts = FrostedPowerFlowView.displayedOutputWatts(for: onlyIPad)
        XCTAssertEqual(watts.count, 2)
        XCTAssertEqual(watts[0], 10, accuracy: 0.0001)
        XCTAssertEqual(watts[1], 0, accuracy: 0.0001)
    }

    func testAllZeroOutputLevelStillAllocatesVisibleWidths() {
        let widths = FrostedPowerFlowView.equalizedOutputWidths(
            preferredHeights: [96, 96],
            watts: [0, 0],
            maximumTotalHeight: 456
        )
        XCTAssertEqual(widths.count, 2)
        XCTAssertEqual(widths.reduce(0, +), 456, accuracy: 0.01)
        XCTAssertTrue(widths.allSatisfy { $0 > 0 })

        let starts = FrostedPowerFlowView.outputBranchStartWidths(for: [0, 0])
        XCTAssertEqual(starts.count, 2)
        XCTAssertTrue(starts.allSatisfy { $0 > 0 })
    }

    func testUnderpoweredInputKeepsBatteryAndZeroWattCharger() {
        let watts = FrostedPowerFlowView.underpoweredInputWatts(
            batteryPower: 3.47,
            chargerPower: 0
        )
        XCTAssertEqual(watts, [3.47, 0])
    }

    func testZeroWattBranchFormatsAsZeroWatts() {
        let view = FrostedPowerFlowView()
        XCTAssertEqual(view.watts(0), "0 W")
        XCTAssertEqual(view.watts(Double.nan), "-- W")
    }

    func testRenderZeroWattBranchesForInspection() throws {
        _ = NSApplication.shared
        let view = FrostedPowerFlowView()
        view.appearance = NSAppearance(named: .darkAqua)
        view.metrics = metrics(
            systemWatts: 22.7,
            batteryWatts: 0,
            gpuWatts: 0
        )
        view.frame.size = view.intrinsicContentSize
        let bitmap = try XCTUnwrap(
            view.bitmapImageRepForCachingDisplay(in: view.bounds)
        )
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let png = try XCTUnwrap(
            bitmap.representation(using: .png, properties: [:])
        )
        try png.write(to: URL(fileURLWithPath: "/tmp/barcontrol-power-zero-branches.png"))
    }
}
