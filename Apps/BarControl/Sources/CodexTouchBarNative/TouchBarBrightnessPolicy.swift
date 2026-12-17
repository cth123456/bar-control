import Foundation
import CoreGraphics

enum TouchBarBrightnessPolicy {
    static let manualEnabledKey = "touchBarManualBrightness.enabled.v1"
    static let manualPercentKey = "touchBarManualBrightness.percent.v1"
    static let automaticActivePercentKey = "touchBarAutomaticBrightness.activePercent.v1"
    static let automaticIdlePercentKey = "touchBarAutomaticBrightness.idlePercent.v1"
    static let defaultActivePercent = 100
    static let defaultIdlePercent = 80

    static func clampedPercent(_ value: Double) -> Int {
        guard value.isFinite else { return 80 }
        return Int(min(100, max(1, value)).rounded())
    }

    static func storedPercent(key: String, fallback: Int, defaults: UserDefaults = .standard) -> Int {
        guard let stored = defaults.object(forKey: key) as? NSNumber else {
            return clampedPercent(Double(fallback))
        }
        return clampedPercent(stored.doubleValue)
    }

    static func targetBrightness(
        automatic: Bool,
        manualPercent: Int?,
        idle: Bool,
        activePercent: Int = defaultActivePercent,
        idlePercent: Int = defaultIdlePercent
    ) -> Double? {
        if let manualPercent { return Double(clampedPercent(Double(manualPercent))) / 100 }
        guard automatic else { return nil }
        let percent = idle ? idlePercent : activePercent
        return Double(clampedPercent(Double(percent))) / 100
    }

    /// 系统亮度有量化误差（1.0 回读约 0.991），避免因此反复写入。
    static func shouldAdjust(
        current: Double,
        target: Double,
        targetChanged: Bool,
        userRequested: Bool = false,
        enforceTarget: Bool = false
    ) -> Bool {
        guard current.isFinite, target.isFinite,
              (0...1).contains(current), (0...1).contains(target) else { return false }
        // A new manual selection must be applied even for a single percent;
        // only subsequent maintenance uses the hardware quantization tolerance.
        if userRequested { return true }
        if targetChanged || enforceTarget { return abs(current - target) > 0.015 }
        return current + 0.015 < target
    }

    /// Mac 输入与触控栏输入任一仍然活跃，就不降到空闲档位。
    static func isIdle(touchBarIdle: TimeInterval, macIdle: TimeInterval, delay: TimeInterval) -> Bool {
        min(max(0, touchBarIdle), max(0, macIdle)) >= delay
    }

    /// 仅读取输入空闲时长，不监听或记录按键内容，不需要全局事件监控权限。
    static func macIdleTime() -> TimeInterval {
        let types: [CGEventType] = [
            .keyDown, .flagsChanged, .mouseMoved, .leftMouseDown, .rightMouseDown,
            .otherMouseDown, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel
        ]
        return types.map {
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0)
        }.filter { $0.isFinite && $0 >= 0 }.min() ?? .infinity
    }
}
