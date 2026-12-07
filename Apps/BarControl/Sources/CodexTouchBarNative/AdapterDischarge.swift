import Foundation
import PowerTelemetrySupport

/// Restores a legacy charger disconnect made by an older Bar Control policy.
/// Current power-allocation policies never disconnect the wall charger.
@MainActor
final class AdapterDischargeController {
    static let shared = AdapterDischargeController()
    nonisolated static let helperPath = "/Library/PrivilegedHelperTools/barcontrol-power-helper"
    private static let ownedCutKey = "adapterCutOwnedByBarControl"

    private(set) var helperInstalled = false
    /// True when the charger is currently disconnected (reads CHIE).
    private(set) var isCut = false
    private(set) var lastError: String?
    private var isBusy = false
    private var lastCutAttemptAt = Date.distantPast
    private var lastAttemptedCut: Bool?
    private var lastFailureNoticeAt: [Bool: Date] = [:]

    private init() {
        refresh()
        if UserDefaults.standard.bool(forKey: Self.ownedCutKey) {
            // Restore any disconnect left by an older build, regardless of
            // the currently selected power-allocation policy.
            setCut(false, reason: "startup-restore")
        }
    }

    var ownedCut: Bool {
        UserDefaults.standard.bool(forKey: Self.ownedCutKey)
    }

    func refresh() {
        helperInstalled = FileManager.default.isExecutableFile(atPath: Self.helperPath)
        var raw: UInt8 = 0
        if bcpt_adapter_control_read(&raw) == 1 {
            isCut = raw != 0
        }
    }

    /// Applies a user-selected policy to the optional adapter cut.
    func handlePolicySelection(_ policy: PowerFlowPolicy, metrics: SystemMetrics) {
        reconcile(policy: policy, metrics: metrics, reason: "policy-selection")
    }

    /// Keeps the privileged adapter state aligned with automatic policy changes
    /// and safety thresholds. Unknown Mac battery level fails safe: do not cut.
    func maintainSafety(policy: PowerFlowPolicy, metrics: SystemMetrics) {
        reconcile(policy: policy, metrics: metrics, reason: "policy-maintenance")
    }

    private func reconcile(policy: PowerFlowPolicy, metrics: SystemMetrics, reason: String) {
        // Custom charge-band control owns CHIE while active; its MCL state machine
        // applies the adapter transition at the selected lower/upper thresholds.
        guard PowerFlowPolicyStore.chargeControlMode != .custom else { return }
        refresh()
        let shouldCut = Self.shouldKeepCut(
            policy: policy,
            macBatteryPercent: metrics.batteryPercent
        )
        guard shouldCut else {
            if ownedCut {
                setCut(false, reason: "\(reason)-restore")
            } else {
                lastError = nil
            }
            return
        }
        guard helperInstalled else {
            let error = "未安装放电组件"
            lastError = error
            reportFailure(cut: true, message: error)
            return
        }
        // Never claim or later restore a cut made by another utility.
        guard !isCut else { return }
        setCut(true, reason: reason)
    }

    static func shouldKeepCut(
        policy: PowerFlowPolicy,
        macBatteryPercent: Int?
    ) -> Bool {
        false
    }

    struct HelperResult: Sendable {
        let ok: Bool
        let message: String?
    }

    func setCut(_ cut: Bool, reason: String) {
        guard helperInstalled else {
            let error = "未安装放电组件"
            lastError = error
            AppLog.write("adapter-cut \(cut ? "on" : "off") skipped reason=\(reason) error=helper-missing")
            reportFailure(cut: cut, message: error)
            return
        }
        guard !isBusy else { return }
        let cooldown: TimeInterval = cut ? 15 : 5
        if lastAttemptedCut == cut, Date().timeIntervalSince(lastCutAttemptAt) < cooldown { return }
        isBusy = true
        lastAttemptedCut = cut
        lastCutAttemptAt = Date()
        Task { [weak self] in
            let result = await Self.runHelper(["discharge", cut ? "on" : "off"])
            guard let self else { return }
            self.isBusy = false
            var raw: UInt8 = 0
            let readBack = bcpt_adapter_control_read(&raw) == 1
            if result.ok, readBack, (raw != 0) == cut {
                self.lastError = nil
                self.isCut = raw != 0
                UserDefaults.standard.set(cut, forKey: Self.ownedCutKey)
                AppLog.write(
                    "adapter-cut \(cut ? "on" : "off") reason=\(reason) verified chie=\(raw)"
                )
            } else {
                self.lastError = Self.humanReadableFailure(result.message)
                if readBack {
                    self.isCut = raw != 0
                    UserDefaults.standard.set(raw != 0, forKey: Self.ownedCutKey)
                }
                AppLog.write(
                    "adapter-cut \(cut ? "on" : "off") failed reason=\(reason) helper=\(result.message ?? "nil") chie=\(readBack ? String(raw) : "unreadable")"
                )
                self.reportFailure(cut: cut, message: self.lastError ?? "放电辅助组件执行失败")
            }
        }
    }

    private func reportFailure(cut: Bool, message: String) {
        let now = Date()
        guard now.timeIntervalSince(lastFailureNoticeAt[cut] ?? .distantPast) >= 900 else { return }
        lastFailureNoticeAt[cut] = now
        PowerNotification.post(
            title: cut ? "优先放电未生效" : "充电器未能恢复",
            body: message,
            identifier: cut ? "barcontrol-adapter-cut-failed" : "barcontrol-adapter-restore-failed"
        )
    }

    /// The helper prints one JSON line; surface its "note" instead of the
    /// raw payload in the panel.
    nonisolated static func humanReadableFailure(_ message: String?) -> String {
        guard let message, !message.isEmpty else { return "放电辅助组件执行失败" }
        if message.contains("password is required") {
            return "放电组件未正确安装（请重装）"
        }
        if let data = message.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let note = object["note"] as? String,
           !note.isEmpty {
            return note
        }
        return message
    }

    // MARK: - One-time privileged install

    private static let sudoersTemplate = """
    # Bar Control 电源辅助组件：允许固定断电命令及经 helper 校验的低于 80% 上限。
    Cmnd_Alias BARCONTROL_POWER_WRITE = /Library/PrivilegedHelperTools/barcontrol-power-helper discharge on, /Library/PrivilegedHelperTools/barcontrol-power-helper discharge off
    Cmnd_Alias BARCONTROL_POWER_CUSTOM_LIMIT = /Library/PrivilegedHelperTools/barcontrol-power-helper charge-limit *
    Cmnd_Alias BARCONTROL_POWER_READ = /Library/PrivilegedHelperTools/barcontrol-power-helper status, /Library/PrivilegedHelperTools/barcontrol-power-helper probe, /Library/PrivilegedHelperTools/barcontrol-power-helper check-custom-limit
    ALL ALL = NOPASSWD: BARCONTROL_POWER_WRITE, BARCONTROL_POWER_CUSTOM_LIMIT, BARCONTROL_POWER_READ
    """

    /// Source binary: the app bundle's own copy, or the sibling build product
    /// when running from `.build/release` during development.
    nonisolated static func bundledHelperPath() -> String? {
        if let executable = Bundle.main.executableURL {
            let inBundle = executable.deletingLastPathComponent()
                .appendingPathComponent("barcontrol-power-helper").path
            if FileManager.default.isExecutableFile(atPath: inBundle) {
                return inBundle
            }
        }
        let argv0 = CommandLine.arguments.first ?? ""
        let sibling = URL(fileURLWithPath: argv0)
            .deletingLastPathComponent()
            .appendingPathComponent("BarControlPowerHelper").path
        if FileManager.default.isExecutableFile(atPath: sibling) {
            return sibling
        }
        return nil
    }

    /// Installs the helper + sudoers allowlist through one system
    /// authorization prompt (`osascript ... with administrator privileges`).
    /// Returns true on success; a user-cancelled prompt reports false.
    func installHelper() async -> Bool {
        guard let source = Self.bundledHelperPath() else {
            lastError = "找不到内置放电组件"
            AppLog.write("install-helper failed: bundled binary missing")
            return false
        }
        let tempDir = FileManager.default.temporaryDirectory
        let sudoersURL = tempDir.appendingPathComponent("barcontrol-sudoers-\(getpid())")
        let scriptURL = tempDir.appendingPathComponent("barcontrol-install-\(getpid()).sh")
        do {
            try Self.sudoersTemplate.write(to: sudoersURL, atomically: true, encoding: .utf8)
            let quoted = { (path: String) -> String in
                "'" + path.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
            }
            let script = """
            #!/bin/zsh
            set -euo pipefail
            /usr/sbin/visudo -c -f \(quoted(sudoersURL.path))
            /bin/mkdir -p /Library/PrivilegedHelperTools
            /usr/bin/ditto \(quoted(source)) \(quoted(Self.helperPath))
            /usr/sbin/chown root:wheel \(quoted(Self.helperPath))
            /bin/chmod 755 \(quoted(Self.helperPath))
            /usr/bin/install -m 440 -o root -g wheel \(quoted(sudoersURL.path)) /etc/sudoers.d/barcontrol-power-helper
            /bin/rm -f \(quoted(sudoersURL.path))
            echo INSTALL_OK
            """
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            let result = await Self.runOsascript(
                scriptPath: scriptURL.path,
                prompt: "Bar Control 需要更新电源辅助组件（用于 80% 以下的自定义充电区间）"
            )
            try? FileManager.default.removeItem(at: sudoersURL)
            try? FileManager.default.removeItem(at: scriptURL)
            if result.ok {
                refresh()
                AppLog.write("install-helper success installed=\(helperInstalled)")
                if helperInstalled {
                    let probe = await Self.runHelper(["probe"])
                    if !probe.ok {
                        lastError = "组件已安装，但系统拒绝写入（\(Self.humanReadableFailure(probe.message))）"
                        AppLog.write("install-helper probe failed: \(probe.message ?? "nil")")
                    } else {
                        lastError = nil
                    }
                }
            } else {
                lastError = result.message
                AppLog.write("install-helper failed: \(result.message ?? "unknown")")
            }
            return result.ok
        } catch {
            lastError = "安装准备失败：\(error.localizedDescription)"
            AppLog.write("install-helper error: \(error.localizedDescription)")
            return false
        }
    }

    func installedHelperSupportsCustomChargeLimit() async -> Bool {
        guard helperInstalled else { return false }
        return await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: Self.helperPath)
            process.arguments = ["version"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { return false }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let output = String(data: data, encoding: .utf8) ?? ""
            return process.terminationStatus == 0 && output.contains("custom-charge-limit")
        }.value
    }

    func ensureCustomChargeHelper() async -> Bool {
        if await installedHelperSupportsCustomChargeLimit() {
            let permission = await Self.runHelper(["check-custom-limit"])
            if permission.ok { return true }
        }
        guard await installHelper(), lastError == nil else { return false }
        guard await installedHelperSupportsCustomChargeLimit() else { return false }
        let permission = await Self.runHelper(["check-custom-limit"])
        return permission.ok
    }

    func setCustomChargeLimit(_ percent: Int) async -> HelperResult {
        guard (50..<80).contains(percent) else {
            return HelperResult(ok: false, message: "低于 80% 的辅助上限必须在 50–79%")
        }
        return await Self.runHelper(["charge-limit", String(percent)])
    }

    func setCutAndWait(_ cut: Bool, reason: String) async -> Bool {
        refresh()
        if isCut == cut { return true }
        guard helperInstalled else {
            lastError = "未安装电源辅助组件"
            return false
        }
        let result = await Self.runHelper(["discharge", cut ? "on" : "off"])
        var raw: UInt8 = 0
        let readBack = bcpt_adapter_control_read(&raw) == 1
        guard result.ok, readBack, (raw != 0) == cut else {
            lastError = Self.humanReadableFailure(result.message)
            AppLog.write("adapter-cut custom-range failed reason=\(reason) helper=\(result.message ?? "nil")")
            return false
        }
        isCut = cut
        lastError = nil
        UserDefaults.standard.set(cut, forKey: Self.ownedCutKey)
        AppLog.write("adapter-cut custom-range \(cut ? "on" : "off") reason=\(reason) verified")
        return true
    }

    nonisolated private static func runOsascript(
        scriptPath: String,
        prompt: String
    ) async -> HelperResult {
        await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            // Path and prompt only contain quotes/apostrophes we manage here.
            let escapedScript = scriptPath.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            let escapedPrompt = prompt.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            process.arguments = [
                "-e",
                "do shell script \"/bin/zsh '\(escapedScript)'\" with administrator privileges with prompt \"\(escapedPrompt)\""
            ]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            do {
                try process.run()
            } catch {
                return HelperResult(ok: false, message: error.localizedDescription)
            }
            let deadline = Date().addingTimeInterval(180)
            while process.isRunning, Date() < deadline {
                try? await Task.sleep(for: .milliseconds(200))
            }
            if process.isRunning {
                process.terminate()
                return HelperResult(ok: false, message: "授权超时")
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let text = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let ok = process.terminationStatus == 0 && (text?.contains("INSTALL_OK") ?? false)
            return HelperResult(ok: ok, message: text?.isEmpty == false ? text : nil)
        }.value
    }

    /// Blocking best-effort restore for applicationWillTerminate. Uses
    /// `sudo -n` so it can never prompt or hang waiting for a password.
    func restoreSynchronously() {
        guard ownedCut,
              FileManager.default.isExecutableFile(atPath: Self.helperPath) else {
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        process.arguments = ["-n", Self.helperPath, "discharge", "off"]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            AppLog.write("adapter-cut restore on quit failed: \(error.localizedDescription)")
            return
        }
        process.waitUntilExit()
        if process.terminationStatus == 0 {
            UserDefaults.standard.set(false, forKey: Self.ownedCutKey)
        }
        AppLog.write("adapter-cut restore on quit status=\(process.terminationStatus)")
    }

    nonisolated static func runHelper(_ arguments: [String]) async -> HelperResult {
        await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
            process.arguments = ["-n", helperPath] + arguments
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            do {
                try process.run()
            } catch {
                return HelperResult(ok: false, message: error.localizedDescription)
            }
            let deadline = Date().addingTimeInterval(5)
            while process.isRunning, Date() < deadline {
                try? await Task.sleep(for: .milliseconds(100))
            }
            if process.isRunning {
                process.terminate()
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let text = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let message = (text?.isEmpty == false) ? text : nil
            return HelperResult(ok: process.terminationStatus == 0, message: message)
        }.value
    }
}
