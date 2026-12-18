import Foundation
import IOKit.pwr_mgt

enum PowerSleepGuardSettings {
    static let enabledKey = "powerSleepGuardEnabled.v1"

    static var isEnabled: Bool {
        get {
            guard UserDefaults.standard.object(forKey: enabledKey) != nil else { return true }
            return UserDefaults.standard.bool(forKey: enabledKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }
}

enum PowerSleepGuardPolicy {
    static let marginPercent = 10

    static func threshold(trickleLowerPercent: Int) -> Int {
        max(0, trickleLowerPercent - marginPercent)
    }

    static func shouldHold(
        enabled: Bool = true,
        batteryPercent: Int?,
        batteryIsCharging: Bool?,
        externalPower: Bool,
        trickleLowerPercent: Int
    ) -> Bool {
        guard enabled else { return false }
        if externalPower || batteryIsCharging == true {
            return true
        }
        guard let batteryPercent else {
            return false
        }
        return batteryPercent > threshold(trickleLowerPercent: trickleLowerPercent)
    }
}

@MainActor
final class PowerSleepGuard {
    static let shared = PowerSleepGuard()
    private static let assertionName = "Bar Control keep online"

    private var assertionID: IOPMAssertionID = 0
    private var lastObservationKey: String?

    private init() {}

    var isHolding: Bool {
        assertionID != 0
    }

    func update(metrics: SystemMetrics) {
        let enabled = PowerSleepGuardSettings.isEnabled
        let lower = PowerFlowPolicyStore.balancedLowerPercent
        let threshold = PowerSleepGuardPolicy.threshold(trickleLowerPercent: lower)
        let shouldHold = PowerSleepGuardPolicy.shouldHold(
            enabled: enabled,
            batteryPercent: metrics.batteryPercent,
            batteryIsCharging: metrics.batteryIsCharging,
            externalPower: metrics.externalPower,
            trickleLowerPercent: lower
        )
        let battery = metrics.batteryPercent.map(String.init) ?? "unknown"
        let charging = metrics.batteryIsCharging.map { $0 ? "true" : "false" } ?? "unknown"
        let observationKey = "\(enabled)|\(shouldHold)|\(charging)|\(metrics.externalPower)|\(threshold)"
        let changed = observationKey != lastObservationKey

        if !enabled {
            if assertionID != 0 {
                let id = assertionID
                assertionID = 0
                let result = IOPMAssertionRelease(id)
                AppLog.write("sleep-guard release reason=setting-disabled result=\(result)")
            } else if changed {
                AppLog.write("sleep-guard disabled")
            }
        } else if shouldHold {
            if assertionID == 0 {
                var id: IOPMAssertionID = 0
                let result = IOPMAssertionCreateWithName(
                    kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                    IOPMAssertionLevel(kIOPMAssertionLevelOn),
                    Self.assertionName as CFString,
                    &id
                )
                if result == kIOReturnSuccess {
                    assertionID = id
                    AppLog.write(
                        "sleep-guard hold battery=\(battery) threshold=\(threshold) "
                            + "charging=\(charging) external=\(metrics.externalPower) action=acquire"
                    )
                } else if changed {
                    AppLog.write(
                        "sleep-guard hold battery=\(battery) threshold=\(threshold) "
                            + "charging=\(charging) external=\(metrics.externalPower) "
                            + "action=acquire-failed result=\(result)"
                    )
                }
            } else if changed {
                AppLog.write(
                    "sleep-guard hold battery=\(battery) threshold=\(threshold) "
                        + "charging=\(charging) external=\(metrics.externalPower) action=maintain"
                )
            }
        } else if assertionID != 0 {
            let id = assertionID
            assertionID = 0
            let result = IOPMAssertionRelease(id)
            AppLog.write(
                "sleep-guard release battery=\(battery) threshold=\(threshold) "
                    + "charging=\(charging) external=\(metrics.externalPower) "
                    + "reason=not-charging-at-threshold result=\(result)"
            )
        } else if changed {
            AppLog.write(
                "sleep-guard idle battery=\(battery) threshold=\(threshold) "
                    + "charging=\(charging) external=\(metrics.externalPower)"
            )
        }
        lastObservationKey = observationKey
    }

    func release(reason: String) {
        guard assertionID != 0 else { return }
        let id = assertionID
        assertionID = 0
        let result = IOPMAssertionRelease(id)
        AppLog.write("sleep-guard release reason=\(reason) result=\(result)")
        lastObservationKey = nil
    }
}
