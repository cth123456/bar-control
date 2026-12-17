import AppKit
import IOKit.pwr_mgt

/// Touch Bar 整条黑屏（含系统固定区）的恢复。
///
/// 触发场景：显示器重排 / 镜像切换 / 随航接入 / 系统待机唤醒后，
/// DFR 面板仍报 `displayState=2`、亮度读回也正常，但整条栏不再出图。
/// 实测只有“用户活动”（等同 `caffeinate -u`）能让 TouchBarServer 重新合成，
/// 单独 `turnOn` 或 `dimToStep:` 都不够。
@MainActor
enum TouchBarRecovery {
    struct Outcome {
        var declaredActivity = false
        var turnedOn = false
        var restoredDimming = false
        var displayState: Int?

        var changed: Bool { declaredActivity || turnedOn || restoredDimming }

        var summary: String {
            "activity=\(declaredActivity ? 1 : 0) on=\(turnedOn ? 1 : 0) "
                + "dim=\(restoredDimming ? 1 : 0) state=\(displayState.map(String.init) ?? "-")"
        }
    }

    /// 声明一次本地用户活动，让 DFR 面板与 TouchBarServer 重新合成。
    /// 不是电源断言：不阻止睡眠，只告诉系统“有人在场”。
    static func declareUserActivity() -> Bool {
        var assertionID: IOPMAssertionID = 0
        let result = IOPMAssertionDeclareUserActivity(
            "Bar Control Touch Bar wake" as CFString,
            kIOPMUserActiveLocal,
            &assertionID
        )
        guard result == kIOReturnSuccess else { return false }
        // 立即释放：活动信号已经送达，遗留断言会白占电源管理槽位。
        IOPMAssertionRelease(assertionID)
        return true
    }

    @discardableResult
    static func wakeDisplay(reason: String, power: TouchBarPower? = nil) -> Outcome {
        let client = power ?? TouchBarPower()
        var outcome = Outcome(displayState: client.displayState)
        outcome.declaredActivity = declareUserActivity()
        outcome.turnedOn = client.ensureVisible()
        outcome.displayState = client.displayState
        if outcome.displayState == 2 {
            outcome.restoredDimming = client.dimIfVisible(to: TouchBarPower.maximumBrightnessStep, force: true)
        }
        AppLog.write("touch bar wake reason=\(reason) \(outcome.summary)")
        return outcome
    }

    /// 重挂系统“App 控制条”模式。仅在还能看到模块栏但中间区空白、
    /// 或全局呈现模式被切成功能键时使用：内部会重启 ControlStrip。
    @discardableResult
    static func restoreAppControlMode(reason: String) -> Bool {
        let ok = ControlStrip.restoreAppControlMode()
        AppLog.write("touch bar restore app control mode reason=\(reason) ok=\(ok ? 1 : 0)")
        return ok
    }
}
