import XCTest
@testable import CodexTouchBarNative

@MainActor
final class SidecarPilotEngineTests: XCTestCase {
    func testConfigurationRoundTripUsesSharedPath() {
        let original = SidecarPilotEngine.loadTargetDevice()
        defer { SidecarPilotEngine.saveTargetDevice(original) }
        SidecarPilotEngine.saveTargetDevice("测试 iPad")
        XCTAssertEqual(SidecarPilotEngine.loadTargetDevice(), "测试 iPad")
    }

    func testDiagnosticArchiveContainsExpectedFiles() throws {
        let archive = try SidecarPilotEngine.createDiagnosticArchive()
        defer { try? FileManager.default.removeItem(at: archive) }
        XCTAssertEqual(archive.pathExtension, "zip")
        XCTAssertGreaterThan(try Data(contentsOf: archive).count, 100)
    }

    func testSidecarPilotBundleReferencesAreGone() {
        let source = Bundle.main.bundleURL
            .deletingLastPathComponent()
            .appendingPathComponent("Contents/MacOS/CodexTouchBarNative")
        if let data = try? Data(contentsOf: source),
           let text = String(data: data, encoding: .utf8) {
            XCTAssertFalse(text.contains("/Applications/随航管家.app"))
        }
    }

    func testMissingSidecarDeviceSkipsPrivateConnectAndReconnectRetries() {
        XCTAssertEqual(
            SidecarPilotEngine.methodPlan(deviceDiscovered: false, orderedMethods: SidecarPilotEngine.Method.allCases),
            [.systemUI]
        )
    }

    func testDiscoveredSidecarDeviceKeepsConfiguredMethodOrder() {
        let order: [SidecarPilotEngine.Method] = [.reconnect, .direct, .systemUI]
        XCTAssertEqual(
            SidecarPilotEngine.methodPlan(deviceDiscovered: true, orderedMethods: order),
            order
        )
    }

    func testReconnectOnlyDisconnectsAnActuallyConnectedTarget() {
        XCTAssertFalse(SidecarPilotEngine.shouldDisconnectBeforeReconnect(targetIsConnected: false))
        XCTAssertTrue(SidecarPilotEngine.shouldDisconnectBeforeReconnect(targetIsConnected: true))
    }

    func testSidecarCoreWaitExceedsObservedDeviceTimeoutCallback() {
        XCTAssertEqual(SidecarPilotEngine.Method.direct.timeout, 20)
        XCTAssertEqual(SidecarPilotEngine.Method.reconnect.timeout, 20)
    }
}
