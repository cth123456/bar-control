import XCTest
@testable import CodexTouchBarNative

final class CableConnectionMonitorTests: XCTestCase {
    func testStartupDoesNotNotifyExistingHardware() {
        var state = CableAttachmentState()
        state.attach(id: 100, port: 1)
        state.attach(id: 101, port: 2)
        state.acknowledgeCurrent()
        XCTAssertEqual(state.takeNewPorts(enabled: true), [])
    }

    func testOneNotificationPerPortDespiteMultipleRegistryServices() {
        var state = CableAttachmentState()
        state.attach(id: 1, port: 1) // cable
        state.attach(id: 2, port: 1) // device
        XCTAssertEqual(state.takeNewPorts(enabled: true), [1])
        state.attach(id: 3, port: 1) // later PD negotiation
        XCTAssertEqual(state.takeNewPorts(enabled: true), [])
        state.detach(id: 3)
        XCTAssertEqual(state.takeNewPorts(enabled: true), [])
        state.attach(id: 4, port: 2)
        XCTAssertEqual(state.takeNewPorts(enabled: true), [2])
    }

    func testUnplugAndReplugSamePortNotifiesAgainEvenWithinCoalescingWindow() {
        var state = CableAttachmentState()
        state.attach(id: 1, port: 1)
        state.attach(id: 2, port: 1)
        XCTAssertEqual(state.takeNewPorts(enabled: true), [1])
        state.detach(id: 1)
        state.detach(id: 2)
        state.attach(id: 3, port: 1)
        XCTAssertEqual(state.takeNewPorts(enabled: true), [1])
        XCTAssertEqual(state.takeNewPorts(enabled: true), [])
    }

    func testDisabledEventsAreNotReplayedWhenEnabled() {
        var state = CableAttachmentState()
        state.attach(id: 1, port: 1)
        XCTAssertEqual(state.takeNewPorts(enabled: false), [])
        XCTAssertEqual(state.takeNewPorts(enabled: true), [])
        state.attach(id: 2, port: 2)
        state.acknowledgeCurrent() // enabling before the pending check fires
        XCTAssertEqual(state.takeNewPorts(enabled: true), [])
        state.detach(id: 1)
        state.attach(id: 3, port: 1)
        XCTAssertEqual(state.takeNewPorts(enabled: true), [1])
    }

    func testAlreadyRemovedPortDoesNotNotify() {
        var state = CableAttachmentState()
        state.attach(id: 1, port: 1)
        state.detach(id: 1)
        XCTAssertEqual(state.takeNewPorts(enabled: true), [])
    }

    func testSimultaneousPortsAreGroupedInStableOrder() {
        var state = CableAttachmentState()
        state.attach(id: 1, port: 2)
        state.attach(id: 2, port: 1)
        XCTAssertEqual(state.takeNewPorts(enabled: true), [1, 2])
    }

    func testDetachNotifiesOnceAfterLastServiceDisappears() {
        var state = CableAttachmentState()
        state.attach(id: 1, port: 1)
        state.attach(id: 2, port: 1)
        XCTAssertEqual(
            state.takeChanges(enabled: true),
            CablePortChanges(attached: [1], detached: [])
        )
        state.detach(id: 1)
        XCTAssertEqual(state.takeChanges(enabled: true), .none)
        state.detach(id: 2)
        XCTAssertEqual(
            state.takeChanges(enabled: true),
            CablePortChanges(attached: [], detached: [1])
        )
        XCTAssertEqual(state.takeChanges(enabled: true), .none)
    }

    func testDetachAndReplugBeforeCheckBecomesOneAttachNotification() {
        var state = CableAttachmentState()
        state.attach(id: 1, port: 1)
        XCTAssertEqual(state.takeChanges(enabled: true).attached, [1])
        state.detach(id: 1)
        state.attach(id: 2, port: 1)
        XCTAssertEqual(
            state.takeChanges(enabled: true),
            CablePortChanges(attached: [1], detached: [])
        )
    }

    func testDisabledChangesAreDiscardedForBothAttachAndDetach() {
        var state = CableAttachmentState()
        state.attach(id: 1, port: 1)
        XCTAssertEqual(state.takeChanges(enabled: false), .none)
        state.detach(id: 1)
        XCTAssertEqual(state.takeChanges(enabled: false), .none)
        XCTAssertEqual(state.takeChanges(enabled: true), .none)
    }
}
