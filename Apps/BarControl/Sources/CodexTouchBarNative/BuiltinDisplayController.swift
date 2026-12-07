import AppKit
import CoreGraphics
import Darwin
import Foundation

struct BuiltinDisplayRecord: Equatable, Sendable {
    let id: CGDirectDisplayID
    let isBuiltin: Bool
    let isActive: Bool
    let isOnline: Bool
    let isAsleep: Bool
    let isMirrored: Bool
    let isMain: Bool
    let vendor: UInt32
    let model: UInt32
    let pixelWidth: Int
    let pixelHeight: Int

    /// A hardware-mirrored secondary may be online without appearing active.
    var isEnabled: Bool { isActive || (isBuiltin && isAsleep) || (isOnline && isMirrored) }

    /// macOS may create this virtual placeholder after all physical outputs go away.
    var isVirtual: Bool {
        !isBuiltin && vendor == 0x756E_6B6E && model == 0x7669_7274 // "unkn" / "virt"
    }

    /// Sidecar reports an Apple vendor and the four-character model `iPad`.
    /// Its virtual display session is torn down when this app disables the
    /// MacBook panel, even when Sidecar is currently extended rather than mirrored.
    var isSidecar: Bool {
        !isBuiltin && vendor == 0x6161_706C && model == 0x6950_6164 // "aapl" / "iPad"
    }

    var isLitExternal: Bool {
        !isBuiltin && !isVirtual && isActive && !isAsleep
    }

    var isEmptyExternalSlot: Bool {
        !isBuiltin && !isOnline && pixelWidth <= 1 && pixelHeight <= 1
    }
}

enum BuiltinDisplaySafetyPolicy {
    static func canDisable(_ builtin: BuiltinDisplayRecord?, among displays: [BuiltinDisplayRecord]) -> Bool {
        guard let builtin, builtin.isBuiltin, builtin.isEnabled, !builtin.isAsleep else { return false }
        guard !displays.contains(where: \.isSidecar) else { return false }
        // Disabling the built-in panel while it is in Sidecar's hardware mirror
        // set can tear down the Sidecar session along with the mirrored panel.
        guard !builtin.isMirrored else { return false }
        return displays.contains(where: \.isLitExternal)
    }

    static func shouldRestore(disabled: Bool, among displays: [BuiltinDisplayRecord]) -> Bool {
        disabled && !displays.contains(where: \.isLitExternal)
    }

    static func hasExternalPrimary(_ displays: [BuiltinDisplayRecord]) -> Bool {
        displays.contains { $0.isLitExternal && $0.isMain }
    }
}

/// Isolated bridge to the undocumented CoreGraphics/SkyLight display-enable API.
/// The app never disables a display unless CGSGetDisplayList is also available,
/// because the disabled built-in panel must remain addressable for recovery.
private final class BuiltinDisplayPrivateAPI: @unchecked Sendable {
    typealias ConfigureEnabled = @convention(c) (CGDisplayConfigRef?, CGDirectDisplayID, Int32) -> Int32
    typealias GetDisplayList = @convention(c) (
        UInt32, UnsafeMutablePointer<CGDirectDisplayID>?, UnsafeMutablePointer<UInt32>?
    ) -> Int32
    typealias DetectDisplays = @convention(c) () -> Int32

    static let shared = BuiltinDisplayPrivateAPI()

    private let handles: [UnsafeMutableRawPointer]
    private let configureEnabled: ConfigureEnabled?
    private let getDisplayList: GetDisplayList?
    private let detectDisplays: DetectDisplays?
    private let transactionLock = NSLock()

    var isAvailable: Bool { configureEnabled != nil && getDisplayList != nil }

    private init() {
        var loaded: [UnsafeMutableRawPointer] = []
        for path in [
            "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",
            "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics",
        ] {
            if let handle = dlopen(path, RTLD_LAZY) { loaded.append(handle) }
        }
        handles = loaded

        func resolve<T>(_ names: [String], as type: T.Type) -> T? {
            for handle in loaded {
                for name in names {
                    if let symbol = dlsym(handle, name) {
                        return unsafeBitCast(symbol, to: type)
                    }
                }
            }
            return nil
        }

        configureEnabled = resolve(
            ["CGSConfigureDisplayEnabled", "SLSConfigureDisplayEnabled"],
            as: ConfigureEnabled.self
        )
        getDisplayList = resolve(["CGSGetDisplayList", "SLSGetDisplayList"], as: GetDisplayList.self)
        detectDisplays = resolve(["CGSDetectDisplays", "SLSDetectDisplays"], as: DetectDisplays.self)
    }

    func snapshot() -> [BuiltinDisplayRecord] {
        let ids: [CGDirectDisplayID]
        if let getDisplayList {
            var storage = [CGDirectDisplayID](repeating: 0, count: 32)
            var count: UInt32 = 0
            let result = storage.withUnsafeMutableBufferPointer { buffer in
                getDisplayList(32, buffer.baseAddress, &count)
            }
            guard result == 0 else { return [] }
            ids = Array(storage.prefix(Int(min(count, 32))))
        } else {
            var storage = [CGDirectDisplayID](repeating: 0, count: 32)
            var count: UInt32 = 0
            guard CGGetOnlineDisplayList(32, &storage, &count) == .success else { return [] }
            ids = Array(storage.prefix(Int(min(count, 32))))
        }

        return ids.compactMap { id in
            let record = BuiltinDisplayRecord(
                id: id,
                isBuiltin: CGDisplayIsBuiltin(id) == 1,
                isActive: CGDisplayIsActive(id) == 1,
                isOnline: CGDisplayIsOnline(id) == 1,
                isAsleep: CGDisplayIsAsleep(id) == 1,
                isMirrored: CGDisplayIsInMirrorSet(id) == 1,
                isMain: CGDisplayIsMain(id) == 1,
                vendor: CGDisplayVendorNumber(id),
                model: CGDisplayModelNumber(id),
                pixelWidth: CGDisplayPixelsWide(id),
                pixelHeight: CGDisplayPixelsHigh(id)
            )
            return record.isEmptyExternalSlot ? nil : record
        }
    }

    func setEnabled(_ enabled: Bool, for displayID: CGDirectDisplayID, timeout: TimeInterval = 3) -> Bool {
        _ = requestEnabled(enabled, for: displayID)
        return waitForState(displayID, enabled: enabled, timeout: timeout)
    }

    /// Sends a configuration immediately and does not wait for WindowServer.
    /// Used by the unplug callback, where a built-in display ID can become
    /// invalid shortly after all external outputs disappear.
    func requestEnabled(_ enabled: Bool, for displayID: CGDirectDisplayID) -> Bool {
        guard let configureEnabled else { return false }

        transactionLock.lock()
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else {
            transactionLock.unlock()
            return false
        }

        let result = configureEnabled(config, displayID, enabled ? 1 : 0)
        guard result == CGError.success.rawValue else {
            CGCancelDisplayConfiguration(config)
            transactionLock.unlock()
            return false
        }

        // WindowServer can return an error while the requested state actually
        // takes effect. Verify the live display list instead of trusting only it.
        let completion = CGCompleteDisplayConfiguration(config, .forSession)
        transactionLock.unlock()
        return completion == .success
            || snapshot().first(where: { $0.id == displayID })?.isEnabled == enabled
    }

    func recoverEnable(_ displayID: CGDirectDisplayID) -> Bool {
        if setEnabled(true, for: displayID, timeout: 3) { return true }
        if let detectDisplays { _ = detectDisplays() }
        return setEnabled(true, for: displayID, timeout: 3)
    }

    func waitForState(_ displayID: CGDirectDisplayID, enabled: Bool, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let display = snapshot().first(where: { $0.id == displayID }), display.isEnabled == enabled {
                return true
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return snapshot().first(where: { $0.id == displayID })?.isEnabled == enabled
    }
}

/// The CoreGraphics reconfiguration callback is not guaranteed to run on the
/// main thread. This tiny lock-protected bridge lets the callback submit one
/// immediate restore request without touching AppKit or actor-isolated state.
private final class BuiltinDisplayRecoveryState: @unchecked Sendable {
    private let lock = NSLock()
    private var displayID: CGDirectDisplayID?
    private var disabled = false
    private var transitioning = false

    func update(displayID: CGDirectDisplayID?, disabled: Bool, transitioning: Bool) {
        lock.lock()
        self.displayID = displayID
        self.disabled = disabled
        self.transitioning = transitioning
        lock.unlock()
    }

    func beginEmergencyRestore() -> CGDirectDisplayID? {
        lock.lock()
        defer { lock.unlock() }
        guard disabled, !transitioning, let displayID else { return nil }
        transitioning = true
        return displayID
    }

    func finishEmergencyRestore() {
        lock.lock()
        transitioning = false
        lock.unlock()
    }
}

@MainActor
final class BuiltinDisplayController {
    struct Outcome: Sendable {
        let success: Bool
        let message: String
    }

    static let shared = BuiltinDisplayController()

    private static let lastKnownDisplayIDKey = "builtinDisplay.lastKnownID.v1"
    private static let managedDisableIntentKey = "builtinDisplay.disabledByBarControl.v1"
    private static let recoveryNotification = Notification.Name("BarControlBuiltinDisplayRecovery")
    private let api = BuiltinDisplayPrivateAPI.shared
    private let recoveryState = BuiltinDisplayRecoveryState()
    private var stateObserver: NSObjectProtocol?
    private var recoveryObserver: NSObjectProtocol?
    private var watchdog: Timer?
    private var verificationTimer: Timer?
    private var callbackRegistered = false
    private var operationInFlight = false
    private var managedDisabledState = false
    private(set) var verificationPending = false
    var onStateChange: (@MainActor () -> Void)?

    private init() {}

    var isAPIAvailable: Bool { api.isAvailable }

    var isBuiltinDisabled: Bool {
        if let builtin = api.snapshot().first(where: \.isBuiltin) { return !builtin.isEnabled }
        return UserDefaults.standard.bool(forKey: Self.managedDisableIntentKey)
    }

    var canDisableBuiltin: Bool {
        let displays = api.snapshot()
        return BuiltinDisplaySafetyPolicy.canDisable(displays.first(where: \.isBuiltin), among: displays)
    }

    var settingsSubtitle: String {
        if !api.isAvailable { return "当前 macOS 不提供兼容的显示控制接口" }
        if verificationPending { return "试用中：请在外屏确认画面正常；20 秒后会自动恢复内屏" }
        if isBuiltinDisabled { return "内屏已关闭；外屏断开时尝试自动恢复" }
        if api.snapshot().contains(where: \.isSidecar) {
            return "当前连接着 iPad 随航；关闭内屏会让随航掉线，因此暂不可用"
        }
        if api.snapshot().first(where: \.isBuiltin)?.isMirrored == true {
            return "随航正与内屏镜像；请先改为扩展显示，避免关闭内屏时 iPad 画面中断"
        }
        if !canDisableBuiltin { return "连接并点亮外接显示器后可关闭" }
        if !isHostVerified { return "首次开启会短暂试用；未确认外屏正常时自动恢复" }
        return "关闭内屏并使用外接主屏；断开最后一台外屏时自动恢复"
    }

    func start() {
        guard !callbackRegistered else { return }
        callbackRegistered = true
        CGDisplayRegisterReconfigurationCallback(
            Self.displayCallback,
            Unmanaged.passUnretained(recoveryState).toOpaque()
        )
        stateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.evaluateExternalLoss() }
        }
        recoveryObserver = NotificationCenter.default.addObserver(
            forName: Self.recoveryNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.evaluateExternalLoss() }
        }

        let displays = api.snapshot()
        var currentBuiltinID: CGDirectDisplayID?
        if let builtin = displays.first(where: \.isBuiltin) {
            currentBuiltinID = builtin.id
            if builtin.isEnabled && UserDefaults.standard.bool(forKey: Self.managedDisableIntentKey) {
                clearManagedState()
            }
            UserDefaults.standard.set(Int(builtin.id), forKey: Self.lastKnownDisplayIDKey)
            managedDisabledState = UserDefaults.standard.bool(forKey: Self.managedDisableIntentKey)
                && !builtin.isEnabled
        } else {
            let storedID = UserDefaults.standard.integer(forKey: Self.lastKnownDisplayIDKey)
            currentBuiltinID = storedID > 0 ? CGDirectDisplayID(storedID) : nil
            managedDisabledState = currentBuiltinID != nil
                && UserDefaults.standard.bool(forKey: Self.managedDisableIntentKey)
        }
        recoveryState.update(displayID: currentBuiltinID, disabled: managedDisabledState, transitioning: false)
        updateWatchdog()
        if BuiltinDisplaySafetyPolicy.shouldRestore(disabled: managedDisabledState, among: displays) {
            Task { @MainActor in _ = await restoreInternalDisplay(reason: "launch-no-external") }
        } else if managedDisabledState && !isHostVerified {
            beginVerificationWindow()
        }
    }

    /// `forSession` display changes are normally reset by logout/reboot. Bar Control
    /// also restores the panel on quit so it never leaves a change it owns behind.
    func stopAndRestore() {
        onStateChange = nil
        watchdog?.invalidate()
        watchdog = nil
        verificationTimer?.invalidate()
        verificationTimer = nil
        verificationPending = false
        if let stateObserver { NotificationCenter.default.removeObserver(stateObserver) }
        stateObserver = nil
        if let recoveryObserver { NotificationCenter.default.removeObserver(recoveryObserver) }
        recoveryObserver = nil
        if callbackRegistered {
            CGDisplayRemoveReconfigurationCallback(
                Self.displayCallback,
                Unmanaged.passUnretained(recoveryState).toOpaque()
            )
            callbackRegistered = false
        }
        if managedDisabledState {
            _ = restoreSynchronously(reason: "app-terminate")
        }
    }

    func setBuiltinDisabled(_ disabled: Bool) async -> Outcome {
        guard !operationInFlight else { return Outcome(success: false, message: "显示器切换正在进行，请稍候") }
        guard api.isAvailable else {
            return Outcome(success: false, message: "当前 macOS 缺少显示控制接口；未更改任何显示器")
        }

        let displays = api.snapshot()
        let builtin = displays.first(where: \.isBuiltin)
        if disabled {
            if displays.contains(where: \.isSidecar) {
                return Outcome(
                    success: false,
                    message: "当前连接着 iPad 随航。刚才的实机验证确认，关闭内屏会让 Sidecar 显示器掉线；本次没有更改显示器。"
                )
            }
            if builtin?.isMirrored == true {
                return Outcome(
                    success: false,
                    message: "当前 iPad 随航与 Mac 内屏处于镜像模式。关闭内屏会让系统结束这组镜像，先把 iPad 改为扩展显示后再关闭内屏；本次没有更改显示器。"
                )
            }
            guard BuiltinDisplaySafetyPolicy.canDisable(builtin, among: displays), let builtin else {
                return Outcome(success: false, message: "请先连接并点亮至少一台外接显示器；当前没有关闭内屏")
            }
            UserDefaults.standard.set(Int(builtin.id), forKey: Self.lastKnownDisplayIDKey)
            UserDefaults.standard.set(true, forKey: Self.managedDisableIntentKey)
        } else if let builtin, builtin.isEnabled {
            clearManagedState()
            return Outcome(success: true, message: "MacBook 内建屏幕已经开启")
        }

        guard let displayID = disabled ? builtin?.id : builtInDisplayID() ?? builtin?.id else {
            return Outcome(success: false, message: "系统找不到内建屏幕的恢复标识")
        }

        operationInFlight = true
        managedDisabledState = true
        recoveryState.update(displayID: displayID, disabled: !disabled, transitioning: true)
        let api = self.api
        // Submit the private configuration on the main process before yielding.
        // If the user quits while state verification is waiting, stopAndRestore()
        // already knows this app owns the transition and can undo it synchronously.
        _ = api.requestEnabled(!disabled, for: displayID)
        let applied = await Task.detached(priority: .userInitiated) {
            api.waitForState(displayID, enabled: !disabled, timeout: 4)
        }.value
        operationInFlight = false

        if disabled {
            let after = api.snapshot()
            let panelOff = after.first(where: { $0.id == displayID })?.isEnabled == false
            let externalStillLit = after.contains(where: \.isLitExternal)
            let externalIsPrimary = BuiltinDisplaySafetyPolicy.hasExternalPrimary(after)
            if applied && panelOff && externalStillLit && externalIsPrimary {
                managedDisabledState = true
                recoveryState.update(displayID: displayID, disabled: true, transitioning: false)
                updateWatchdog()
                if !isHostVerified { beginVerificationWindow() }
                AppLog.write("built-in display disabled id=\(displayID) externalPrimary=true")
                notifyStateChanged()
                return Outcome(
                    success: true,
                    message: verificationPending
                        ? "内屏已关闭。请在 20 秒内确认外屏画面正常；否则内屏会自动恢复。"
                        : "内屏已关闭，外接屏现为主屏"
                )
            }

            _ = api.requestEnabled(true, for: displayID)
            let rollbackSucceeded = await Task.detached(priority: .userInitiated) {
                api.waitForState(displayID, enabled: true, timeout: 4)
            }.value
            if rollbackSucceeded {
                clearManagedState()
            } else {
                managedDisabledState = true
                recoveryState.update(displayID: displayID, disabled: true, transitioning: false)
                updateWatchdog()
                if !isHostVerified { beginVerificationWindow() }
                AppLog.write("built-in display rollback unconfirmed id=\(displayID)")
            }
            let reason = !externalStillLit
                ? "关闭后没有检测到仍点亮的外接屏"
                : (!externalIsPrimary
                    ? "系统没有将外接屏设为主屏"
                    : "内屏关闭状态没有通过系统读回验证")
            let recovery = rollbackSucceeded
                ? "Bar Control 已确认恢复内屏。"
                : "内屏恢复尚未确认；Bar Control 会继续重试。必要时运行紧急恢复命令。"
            return Outcome(success: false, message: "\(reason)。\(recovery)")
        }

        if applied {
            clearManagedState()
            AppLog.write("built-in display enabled id=\(displayID) reason=user")
            notifyStateChanged()
            return Outcome(success: true, message: "MacBook 内建屏幕已恢复")
        }

        AppLog.write("built-in display restore failed id=\(displayID)")
        managedDisabledState = true
        recoveryState.update(displayID: displayID, disabled: true, transitioning: false)
        updateWatchdog()
        return Outcome(
            success: false,
            message: "系统未确认内建屏幕恢复。可在终端运行：'/Applications/Bar Control.app/Contents/MacOS/CodexTouchBarNative' --restore-internal-display；或注销/重启 Mac。"
        )
    }

    @discardableResult
    func restoreSynchronously(reason: String) -> Bool {
        guard let displayID = builtInDisplayID() else { return false }
        if let current = api.snapshot().first(where: { $0.id == displayID }), current.isEnabled {
            clearManagedState()
            return true
        }
        recoveryState.update(displayID: displayID, disabled: true, transitioning: true)
        let restored = api.recoverEnable(displayID)
        if restored {
            AppLog.write("built-in display restored reason=\(reason) id=\(displayID)")
            clearManagedState()
            notifyStateChanged()
        } else {
            managedDisabledState = true
            recoveryState.update(displayID: displayID, disabled: true, transitioning: false)
            updateWatchdog()
            AppLog.write("built-in display restore failed reason=\(reason) id=\(displayID)")
        }
        return restored
    }

    private func evaluateExternalLoss() async {
        guard managedDisabledState, !operationInFlight else { return }
        let displays = api.snapshot()
        if displays.first(where: \.isBuiltin)?.isEnabled == true {
            clearManagedState()
            notifyStateChanged()
            return
        }
        guard BuiltinDisplaySafetyPolicy.shouldRestore(disabled: true, among: displays) else {
            return
        }
        _ = await restoreInternalDisplay(reason: "external-display-lost")
    }

    private func restoreInternalDisplay(reason: String) async -> Bool {
        guard !operationInFlight, let displayID = builtInDisplayID() else { return false }
        if let current = api.snapshot().first(where: { $0.id == displayID }), current.isEnabled {
            clearManagedState()
            notifyStateChanged()
            return true
        }
        operationInFlight = true
        recoveryState.update(displayID: displayID, disabled: true, transitioning: true)
        let api = self.api
        _ = api.requestEnabled(true, for: displayID)
        let success = await Task.detached(priority: .userInitiated) {
            api.waitForState(displayID, enabled: true, timeout: 4)
        }.value
        operationInFlight = false
        if success {
            AppLog.write("built-in display restored reason=\(reason) id=\(displayID)")
            clearManagedState()
        } else {
            managedDisabledState = true
            recoveryState.update(displayID: displayID, disabled: true, transitioning: false)
            updateWatchdog()
            AppLog.write("built-in display restore failed reason=\(reason) id=\(displayID)")
        }
        notifyStateChanged()
        return success
    }

    private func watchdogTick() {
        guard managedDisabledState, !operationInFlight else { return }
        Task { @MainActor in await evaluateExternalLoss() }
    }

    private func updateWatchdog() {
        guard managedDisabledState else {
            watchdog?.invalidate()
            watchdog = nil
            return
        }
        guard watchdog == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.watchdogTick() }
        }
        watchdog = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func builtInDisplayID() -> CGDirectDisplayID? {
        if let builtin = api.snapshot().first(where: \.isBuiltin) { return builtin.id }
        let stored = UserDefaults.standard.integer(forKey: Self.lastKnownDisplayIDKey)
        return stored > 0 ? CGDirectDisplayID(stored) : nil
    }

    private func clearManagedState() {
        managedDisabledState = false
        verificationPending = false
        verificationTimer?.invalidate()
        verificationTimer = nil
        UserDefaults.standard.removeObject(forKey: Self.lastKnownDisplayIDKey)
        UserDefaults.standard.removeObject(forKey: Self.managedDisableIntentKey)
        recoveryState.update(displayID: nil, disabled: false, transitioning: false)
        updateWatchdog()
    }

    var isHostVerified: Bool {
        UserDefaults.standard.string(forKey: "builtinDisplay.verifiedHost.v1") == Self.currentHostVerificationKey
    }

    func confirmFirstUse() -> Bool {
        guard verificationPending, isBuiltinDisabled,
              BuiltinDisplaySafetyPolicy.hasExternalPrimary(api.snapshot()) else { return false }
        UserDefaults.standard.set(Self.currentHostVerificationKey, forKey: "builtinDisplay.verifiedHost.v1")
        verificationPending = false
        verificationTimer?.invalidate()
        verificationTimer = nil
        AppLog.write("built-in display host verified modelAndBuild=\(Self.currentHostVerificationKey)")
        notifyStateChanged()
        return true
    }

    private func beginVerificationWindow() {
        guard !isHostVerified, managedDisabledState else { return }
        verificationTimer?.invalidate()
        verificationPending = true
        let timer = Timer(timeInterval: 20, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.verificationPending else { return }
                _ = await self.restoreInternalDisplay(reason: "first-use-verification-timeout")
            }
        }
        verificationTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        notifyStateChanged()
    }

    private static var currentHostVerificationKey: String {
        var size = 0
        var model = "unknown-model"
        if sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 1 {
            var buffer = [CChar](repeating: 0, count: size)
            if sysctlbyname("hw.model", &buffer, &size, nil, 0) == 0 {
                let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
                model = String(decoding: bytes, as: UTF8.self)
            }
        }
        let systemVersion = NSDictionary(contentsOfFile: "/System/Library/CoreServices/SystemVersion.plist")
        let build = systemVersion?["ProductBuildVersion"] as? String
            ?? ProcessInfo.processInfo.operatingSystemVersionString
        return "\(model)|\(build)"
    }

    private func notifyStateChanged() {
        onStateChange?()
    }

    private static let displayCallback: CGDisplayReconfigurationCallBack = { _, flags, userInfo in
        guard !flags.contains(.beginConfigurationFlag), let userInfo else { return }
        let recovery = Unmanaged<BuiltinDisplayRecoveryState>.fromOpaque(userInfo).takeUnretainedValue()
        guard let displayID = recovery.beginEmergencyRestore() else { return }
        let displays = BuiltinDisplayPrivateAPI.shared.snapshot()
        if BuiltinDisplaySafetyPolicy.shouldRestore(disabled: true, among: displays) {
            // Submit the re-enable transaction immediately, before WindowServer
            // drops the last external display's ID. The main-thread watchdog
            // verifies the result and retries if needed.
            _ = BuiltinDisplayPrivateAPI.shared.requestEnabled(true, for: displayID)
        }
        recovery.finishEmergencyRestore()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: BuiltinDisplayController.recoveryNotification, object: nil)
        }
    }

    static func restoreFromCommandLine() -> Int32 {
        let restored = BuiltinDisplayController.shared.restoreSynchronously(reason: "cli-emergency")
        print(restored ? "内建屏幕已开启" : "内建屏幕恢复失败；请注销或重启 Mac")
        return restored ? 0 : 1
    }
}
