import XCTest
@testable import CodexTouchBarNative

final class BuiltinDisplayControllerTests: XCTestCase {
    private func display(
        _ id: UInt32,
        builtin: Bool = false,
        active: Bool = true,
        online: Bool = true,
        asleep: Bool = false,
        mirrored: Bool = false,
        main: Bool = false,
        vendor: UInt32 = 0x1234,
        model: UInt32 = 0x5678
    ) -> BuiltinDisplayRecord {
        BuiltinDisplayRecord(
            id: id,
            isBuiltin: builtin,
            isActive: active,
            isOnline: online,
            isAsleep: asleep,
            isMirrored: mirrored,
            isMain: main,
            vendor: vendor,
            model: model,
            pixelWidth: 1920,
            pixelHeight: 1080
        )
    }

    func testHardwareMirroredBuiltinIsProtectedFromDisable() {
        let internalPanel = display(1, builtin: true, active: false, mirrored: true)
        let sidecar = display(4, active: true, mirrored: true, main: true)

        XCTAssertTrue(internalPanel.isEnabled)
        XCTAssertFalse(BuiltinDisplaySafetyPolicy.canDisable(internalPanel, among: [internalPanel, sidecar]))
        XCTAssertTrue(BuiltinDisplaySafetyPolicy.hasExternalPrimary([internalPanel, sidecar]))
    }

    func testExtendedExternalPrimaryAllowsBuiltinDisable() {
        let internalPanel = display(1, builtin: true, active: true)
        let sidecar = display(4, active: true, mirrored: false, main: true)

        XCTAssertTrue(BuiltinDisplaySafetyPolicy.canDisable(internalPanel, among: [internalPanel, sidecar]))
    }

    func testSidecarExtensionIsProtectedEvenWhenNotMirrored() {
        let internalPanel = display(1, builtin: true, active: true)
        let sidecar = display(
            7,
            active: true,
            mirrored: false,
            main: true,
            vendor: 0x6161_706C,
            model: 0x6950_6164
        )

        XCTAssertTrue(sidecar.isSidecar)
        XCTAssertFalse(BuiltinDisplaySafetyPolicy.canDisable(internalPanel, among: [internalPanel, sidecar]))
    }

    func testClamshellSleepIsNotMistakenForExplicitBlackout() {
        let sleepingBuiltin = display(1, builtin: true, active: false, online: false, asleep: true)
        let external = display(4, active: true, main: true)

        XCTAssertTrue(sleepingBuiltin.isEnabled)
        XCTAssertFalse(BuiltinDisplaySafetyPolicy.canDisable(sleepingBuiltin, among: [sleepingBuiltin, external]))
    }

    func testCannotDisableTheLastUsableDisplay() {
        let internalPanel = display(1, builtin: true, active: true, main: true)

        XCTAssertFalse(BuiltinDisplaySafetyPolicy.canDisable(internalPanel, among: [internalPanel]))
        XCTAssertTrue(BuiltinDisplaySafetyPolicy.shouldRestore(disabled: true, among: [internalPanel]))
    }

    func testSleepingExternalDoesNotSatisfySafetyGuard() {
        let internalPanel = display(1, builtin: true, active: true, main: true)
        let sleepingExternal = display(4, active: false, asleep: true)

        XCTAssertFalse(BuiltinDisplaySafetyPolicy.canDisable(internalPanel, among: [internalPanel, sleepingExternal]))
        XCTAssertTrue(BuiltinDisplaySafetyPolicy.shouldRestore(disabled: true, among: [internalPanel, sleepingExternal]))
    }

    func testVirtualFallbackDoesNotPreventInternalRestore() {
        let virtual = display(
            99,
            vendor: 0x756E_6B6E,
            model: 0x7669_7274
        )
        let internalPanel = display(1, builtin: true, active: true, main: true)

        XCTAssertTrue(virtual.isVirtual)
        XCTAssertFalse(virtual.isLitExternal)
        XCTAssertFalse(BuiltinDisplaySafetyPolicy.canDisable(internalPanel, among: [internalPanel, virtual]))
        XCTAssertTrue(BuiltinDisplaySafetyPolicy.shouldRestore(disabled: true, among: [internalPanel, virtual]))
    }

    func testRestorePolicyOnlyActsWhenWeIntendThePanelToBeOff() {
        let external = display(4, main: true)

        XCTAssertFalse(BuiltinDisplaySafetyPolicy.shouldRestore(disabled: false, among: [external]))
        XCTAssertFalse(BuiltinDisplaySafetyPolicy.shouldRestore(disabled: true, among: [external]))
        XCTAssertTrue(BuiltinDisplaySafetyPolicy.shouldRestore(disabled: true, among: []))
    }
}
