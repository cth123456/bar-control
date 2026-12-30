import Foundation
import IOKit

struct CablePortChanges: Equatable, Sendable {
    let attached: [Int]
    let detached: [Int]

    static let none = CablePortChanges(attached: [], detached: [])
    var isEmpty: Bool { attached.isEmpty && detached.isEmpty }
}

/// Registry identities stay stable while live watts and PD properties change.
/// Several services published on one port represent one physical connection.
struct CableAttachmentState {
    private var services: [UInt64: Int] = [:]
    private var announcedPorts = Set<Int>()
    private var pendingDetachedPorts = Set<Int>()

    var attachedPorts: Set<Int> { Set(services.values) }

    mutating func attach(id: UInt64, port: Int) {
        services[id] = port
        pendingDetachedPorts.remove(port)
    }

    mutating func detach(id: UInt64) {
        guard let port = services.removeValue(forKey: id) else { return }
        guard !services.values.contains(port), announcedPorts.contains(port) else { return }
        announcedPorts.remove(port)
        pendingDetachedPorts.insert(port)
    }

    mutating func acknowledgeCurrent() {
        announcedPorts = attachedPorts
        pendingDetachedPorts.removeAll()
    }

    mutating func takeChanges(enabled: Bool) -> CablePortChanges {
        let attached = attachedPorts.subtracting(announcedPorts).sorted()
        let detached = pendingDetachedPorts.subtracting(attachedPorts).sorted()
        announcedPorts = attachedPorts
        pendingDetachedPorts.removeAll()
        guard enabled else { return .none }
        return CablePortChanges(attached: attached, detached: detached)
    }

    mutating func takeNewPorts(enabled: Bool) -> [Int] {
        takeChanges(enabled: enabled).attached
    }
}

/// Event driven on a utility queue, including while a menu is open. No polling.
final class CableConnectionMonitor: @unchecked Sendable {
    static let enabledKey = "cableConnectionNotifications.enabled.v1"
    private static let matchingClasses = [
        "IOPortTransportComponentCCUSBPDSOPp",
        "IOPortTransportComponentCCUSBPDSOP",
        "IOPortFeaturePowerSource",
    ]

    var onEvent: (@Sendable (CablePortChanges) -> Void)?
    private let queue = DispatchQueue(label: "local.codex.BarControl.cable-watch", qos: .utility)
    private var notificationPort: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private var state = CableAttachmentState()
    private var pendingCheck: DispatchWorkItem?
    private var enabled = false

    func start() {
        queue.async { [weak self] in self?.startOnQueue() }
    }

    func setEnabled(_ enabled: Bool) {
        queue.async { [weak self] in
            guard let self else { return }
            self.enabled = enabled
            // Hardware events still refresh the diagram when banners are off.
            // Banner permission is checked at delivery, not at observation.
        }
    }

    func stop() {
        queue.sync {
            pendingCheck?.cancel()
            pendingCheck = nil
            if let notificationPort {
                IONotificationPortSetDispatchQueue(notificationPort, nil)
                IONotificationPortDestroy(notificationPort)
            }
            notificationPort = nil
            iterators.forEach { IOObjectRelease($0) }
            iterators.removeAll()
            state = CableAttachmentState()
        }
    }

    private func startOnQueue() {
        guard notificationPort == nil,
              let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        notificationPort = port
        enabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        IONotificationPortSetDispatchQueue(port, queue)
        for className in Self.matchingClasses {
            for removal in [false, true] {
                guard let matching = IOServiceMatching(className) else { continue }
                var iterator: io_iterator_t = 0
                let result = IOServiceAddMatchingNotification(
                    port, removal ? kIOTerminatedNotification : kIOMatchedNotification,
                    matching, removal ? Self.removedCallback : Self.matchedCallback,
                    Unmanaged.passUnretained(self).toOpaque(), &iterator
                )
                guard result == KERN_SUCCESS else {
                    AppLog.write("cable watch registration failed class=\(className) removal=\(removal) code=\(result)")
                    continue
                }
                iterators.append(iterator)
                drain(iterator, removal: removal)
            }
        }
        state.acknowledgeCurrent()
        AppLog.write("cable watch started baselinePorts=\(state.attachedPorts.sorted()) enabled=\(enabled)")
    }

    private static let matchedCallback: IOServiceMatchingCallback = { refcon, iterator in
        guard let refcon else { return }
        Unmanaged<CableConnectionMonitor>.fromOpaque(refcon).takeUnretainedValue()
            .servicesChanged(iterator, removal: false)
    }

    private static let removedCallback: IOServiceMatchingCallback = { refcon, iterator in
        guard let refcon else { return }
        Unmanaged<CableConnectionMonitor>.fromOpaque(refcon).takeUnretainedValue()
            .servicesChanged(iterator, removal: true)
    }

    private func servicesChanged(_ iterator: io_iterator_t, removal: Bool) {
        drain(iterator, removal: removal)
        guard notificationPort != nil, pendingCheck == nil else { return }
        // Bounded delay even if negotiation keeps publishing more services.
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingCheck = nil
            let changes = self.state.takeChanges(enabled: true)
            guard !changes.isEmpty else { return }
            AppLog.write("cable watch changes attached=\(changes.attached) detached=\(changes.detached)")
            DispatchQueue.main.async { [weak self] in self?.onEvent?(changes) }
        }
        pendingCheck = work
        queue.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func drain(_ iterator: io_iterator_t, removal: Bool) {
        var service = IOIteratorNext(iterator)
        while service != 0 {
            var id: UInt64 = 0
            if IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS {
                if removal {
                    state.detach(id: id)
                } else if let port = Self.portNumber(service) {
                    state.attach(id: id, port: port)
                }
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
    }

    private static func portNumber(_ service: io_service_t) -> Int? {
        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let values = properties?.takeRetainedValue() as? [String: Any] else { return nil }
        if let source = values["PowerSourceName"] as? String, source != "USB-PD" { return nil }
        return (values["ParentBuiltInPortNumber"] as? NSNumber)?.intValue
            ?? (values["ParentPortNumber"] as? NSNumber)?.intValue
    }
}
