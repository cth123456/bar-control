import Foundation
import PowerTelemetrySupport

/// Shared storage for the panel's three-state power policy. The value is the
/// user's standing preference and survives restarts.
enum PowerFlowPolicyStore {
    static let maximumChargeKey = "maximumChargePercent.v1"
    static var maximumChargePercent: Int {
        get {
            guard UserDefaults.standard.object(forKey: maximumChargeKey) != nil else { return 100 }
            return min(100, max(80, UserDefaults.standard.integer(forKey: maximumChargeKey)))
        }
        set { UserDefaults.standard.set(min(100, max(80, newValue)), forKey: maximumChargeKey) }
    }
    static let defaultsKey = "powerFlowPolicy.v2"
    static let chargeControlModeKey = "chargeControlMode.v1"
    static let savedSystemChargeLimitKey = "savedSystemChargeLimitBeforeCustom.v1"
    static let savedSystemChargeLimitEnabledKey = "savedSystemChargeLimitEnabledBeforeCustom.v1"
    static let balancedSailingKey = "balancedChargeSailing.v1"
    static let manualDischargeTargetKey = "powerFlowManualDischargeTarget.v1"
    static let balancedLowerKey = "balancedChargeLower.v1"
    static let balancedUpperKey = "balancedChargeUpper.v1"
    /// Custom sailing bands may use the full supported low-to-high user range.
    /// Native macOS charge control remains 80...100; values below 80 require
    /// the privileged custom-control path and must never be silently clamped.
    static let balancedPercentRange = 50...100
    static let autoReturnThresholdKey = "deviceAutoReturnPercent.v1"
    static let macLowPercentKey = "lowBatteryMacPercent.v1"
    static let deviceLowPercentKey = "lowBatteryDevicePercent.v1"
    static let autoReturnEnabledKey = "deviceAutoReturnEnabled.v1"
    static let manualOverrideKey = "powerFlowManualOverride.v1"
    static let manualBaseDevicePercentKey = "powerFlowManualBaseDevicePercent.v1"
    static let manualContextKey = "powerFlowManualContext.v1"

    enum ChargeControlMode: Int {
        case followSystem = 0
        case custom = 1
    }

    /// Existing installations default to following the native macOS limit.
    static var chargeControlMode: ChargeControlMode {
        get {
            guard UserDefaults.standard.object(forKey: chargeControlModeKey) != nil else {
                return .followSystem
            }
            return ChargeControlMode(rawValue: UserDefaults.standard.integer(forKey: chargeControlModeKey)) ?? .followSystem
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: chargeControlModeKey) }
    }

    static var savedSystemChargeLimit: Int? {
        get {
            guard UserDefaults.standard.object(forKey: savedSystemChargeLimitKey) != nil else { return nil }
            return min(100, max(80, UserDefaults.standard.integer(forKey: savedSystemChargeLimitKey)))
        }
        set {
            if let newValue {
                UserDefaults.standard.set(min(100, max(80, newValue)), forKey: savedSystemChargeLimitKey)
            } else {
                UserDefaults.standard.removeObject(forKey: savedSystemChargeLimitKey)
            }
        }
    }

    static var savedSystemChargeLimitEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: savedSystemChargeLimitEnabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: savedSystemChargeLimitEnabledKey) }
    }

    static var activeChargeLimit: Int {
        chargeControlMode == .custom ? balancedUpperPercent : maximumChargePercent
    }

    static var balancedSailingActive: Bool {
        get { UserDefaults.standard.bool(forKey: balancedSailingKey) }
        set { UserDefaults.standard.set(newValue, forKey: balancedSailingKey) }
    }

    static var manualDischargeTarget: Int? {
        get {
            guard UserDefaults.standard.object(forKey: manualDischargeTargetKey) != nil else { return nil }
            return min(100, max(0, UserDefaults.standard.integer(forKey: manualDischargeTargetKey)))
        }
        set {
            if let newValue {
                UserDefaults.standard.set(min(100, max(0, newValue)), forKey: manualDischargeTargetKey)
            } else {
                UserDefaults.standard.removeObject(forKey: manualDischargeTargetKey)
            }
        }
    }

    static func nextBalancedSailingState(
        batteryPercent: Int,
        lower: Int,
        upper: Int,
        wasSailing: Bool
    ) -> Bool {
        if batteryPercent >= upper { return true }
        if batteryPercent <= lower { return false }
        return wasSailing
    }

    /// 优先充电 / 优先放电时，接入设备充到该百分比后自动回到负载均衡。
    /// 低电量阈值：本机与有线设备各自默认 30%。
    static var macLowPercent: Int {
        get {
            let defaults = UserDefaults.standard
            guard defaults.object(forKey: macLowPercentKey) != nil else { return 30 }
            return min(60, max(10, defaults.integer(forKey: macLowPercentKey)))
        }
        set { UserDefaults.standard.set(min(60, max(10, newValue)), forKey: macLowPercentKey) }
    }

    static var deviceLowPercent: Int {
        get {
            let defaults = UserDefaults.standard
            guard defaults.object(forKey: deviceLowPercentKey) != nil else { return 30 }
            return min(60, max(10, defaults.integer(forKey: deviceLowPercentKey)))
        }
        set { UserDefaults.standard.set(min(60, max(10, newValue)), forKey: deviceLowPercentKey) }
    }

    static var autoReturnThreshold: Int {
        get {
            let defaults = UserDefaults.standard
            guard defaults.object(forKey: autoReturnThresholdKey) != nil else { return 80 }
            return min(100, max(50, defaults.integer(forKey: autoReturnThresholdKey)))
        }
        set { UserDefaults.standard.set(min(100, max(50, newValue)), forKey: autoReturnThresholdKey) }
    }

    static var autoReturnEnabled: Bool {
        get {
            let defaults = UserDefaults.standard
            guard defaults.object(forKey: autoReturnEnabledKey) != nil else { return true }
            return defaults.bool(forKey: autoReturnEnabledKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: autoReturnEnabledKey) }
    }

    /// 用户手动选过策略后置 true；只有低电量自动规则真正触发时才清除。
    static var manualOverride: Bool {
        get { UserDefaults.standard.bool(forKey: manualOverrideKey) }
        set { UserDefaults.standard.set(newValue, forKey: manualOverrideKey) }
    }

    static var manualContext: ManualPowerPolicyContext? {
        get {
            guard let data = UserDefaults.standard.data(forKey: manualContextKey) else { return nil }
            return try? JSONDecoder().decode(ManualPowerPolicyContext.self, from: data)
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: manualContextKey)
            } else {
                UserDefaults.standard.removeObject(forKey: manualContextKey)
            }
        }
    }

    static func recordManualSelection(macBattery: Int?, deviceBattery: Int?) {
        manualContext = ManualPowerPolicyContext(
            macBattery: macBattery, deviceBattery: deviceBattery,
            macLow: macLowPercent, deviceLow: deviceLowPercent
        )
        manualBaseDevicePercent = deviceBattery
        manualOverride = true
    }

    /// 手动选择时外接设备的电量；只有之后从阈值下升到阈值上才触发自动回切。
    static var manualBaseDevicePercent: Int? {
        get {
            let defaults = UserDefaults.standard
            guard defaults.object(forKey: manualBaseDevicePercentKey) != nil else { return nil }
            return defaults.integer(forKey: manualBaseDevicePercentKey)
        }
        set {
            if let newValue {
                UserDefaults.standard.set(newValue, forKey: manualBaseDevicePercentKey)
            } else {
                UserDefaults.standard.removeObject(forKey: manualBaseDevicePercentKey)
            }
        }
    }

    /// 读取某个区间端点；未设置或越界时退回默认值。
    private static func storedPercent(_ key: String, fallback: Int) -> Int {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: key) != nil else { return fallback }
        let stored = defaults.integer(forKey: key)
        return balancedPercentRange.contains(stored) ? stored : fallback
    }

    /// 负载均衡（航海模式）区间下限：降到这一档才重新充电。
    static var balancedLowerPercent: Int {
        get {
            let lower = storedPercent(balancedLowerKey, fallback: 80)
            let upper = storedPercent(balancedUpperKey, fallback: 90)
            return min(lower, upper - 1)
        }
        set {
            let clamped = min(balancedPercentRange.upperBound - 1,
                              max(balancedPercentRange.lowerBound, newValue))
            UserDefaults.standard.set(clamped, forKey: balancedLowerKey)
        }
    }

    /// 负载均衡（航海模式）区间上限：充到这一档就停止充电。
    static var balancedUpperPercent: Int {
        get {
            let lower = storedPercent(balancedLowerKey, fallback: 80)
            let upper = storedPercent(balancedUpperKey, fallback: 90)
            return max(upper, lower + 1)
        }
        set {
            let clamped = min(balancedPercentRange.upperBound,
                              max(balancedPercentRange.lowerBound + 1, newValue))
            UserDefaults.standard.set(clamped, forKey: balancedUpperKey)
        }
    }

    static var current: PowerFlowPolicy {
        get {
            guard UserDefaults.standard.object(forKey: defaultsKey) != nil else {
                return .balanced
            }
            return PowerFlowPolicy(
                rawValue: UserDefaults.standard.integer(forKey: defaultsKey)
            ) ?? .balanced
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey)
        }
    }
}

/// Conditions already true when the user clicks are not new automatic events.
/// Unknown readings do not count as threshold crossings. Each side establishes
/// its baseline when first readable, and survives app restarts via the store.
struct ManualPowerPolicyContext: Codable, Equatable, Sendable {
    private var macWasLow: Bool?
    private var deviceWasLow: Bool?

    init(macBattery: Int?, deviceBattery: Int?, macLow: Int, deviceLow: Int) {
        macWasLow = macBattery.map { $0 < macLow }
        deviceWasLow = deviceBattery.map { $0 < deviceLow }
    }

    mutating func hasNewThresholdEvent(
        macBattery: Int?, deviceBattery: Int?, macLow: Int, deviceLow: Int
    ) -> Bool {
        let macIsLow = macBattery.map { $0 < macLow }
        let deviceIsLow = deviceBattery.map { $0 < deviceLow }
        let macChanged = macWasLow != nil && macIsLow != nil && macWasLow != macIsLow
        let deviceChanged = deviceWasLow != nil && deviceIsLow != nil && deviceWasLow != deviceIsLow
        if let macIsLow { macWasLow = macIsLow }
        if let deviceIsLow { deviceWasLow = deviceIsLow }
        return macChanged || deviceChanged
    }
}

enum ChargingLimitConstants {
    /// Native macOS MCL floor. Custom mode has a separate privileged path below it.
    static let minimumHoldPercent = 80
    static let fullChargePercent = 100

    static func effectiveLimit(policyLimit: Int, maximum: Int, minimum: Int = 80) -> Int {
        min(policyLimit, min(100, max(minimum, maximum)))
    }
}

/// The concrete charge-control action taken on the Mac.
///
/// Native macOS MCL controls 80–100%. Custom limits below 80% use the
/// privileged PowerUIAgent/CHIE path and are applied separately.
enum ChargingLimitDecision: Equatable, Sendable {
    case allowFullCharge
    case hold(percent: Int)

    var limitPercent: Int {
        switch self {
        case .allowFullCharge: ChargingLimitConstants.fullChargePercent
        case .hold(let percent): percent
        }
    }
}

extension PowerFlowPolicy {
    /// 优先充电 / 优先放电时，有线设备（iPad 等）充到阈值后回到负载均衡。
    /// 阈值和开关都可在菜单里调整；未知电量不触发。
    enum LowBatteryPriority: Equatable {
        case keep
        case charging
        case discharging
        case bothLow
    }

    /// 谁的电量最低就优先保谁：本机低 → 优先充电；
    /// 只有外接设备低 → 优先放电；都低 → 优先保本机并提示；
    /// 都回到阈值以上 → 回负载均衡。
    static func lowBatteryPriority(
        macBattery: Int?,
        deviceBattery: Int?,
        macLow: Int = PowerFlowPolicyStore.macLowPercent,
        deviceLow: Int = PowerFlowPolicyStore.deviceLowPercent
    ) -> LowBatteryPriority {
        let macLowNow = macBattery.map { $0 < macLow } ?? false
        let deviceLowNow = deviceBattery.map { $0 < deviceLow } ?? false
        switch (macLowNow, deviceLowNow) {
        case (true, true): return .bothLow
        case (true, false): return .charging
        case (false, true): return .discharging
        case (false, false): return .keep
        }
    }

    /// Maps the selected policy plus live battery numbers onto the single
    /// system lever. When the Mac cannot read an external battery the
    /// balanced policy simply keeps the healthy 80% hold.
    /// 三种模式共用系统 Manual Charge Limit：
    /// - 优先充电：优先保障本机，但仍遵守用户设定的最高充电量；
    /// - 负载均衡（航海模式）：在可配置上下限之间循环；
    /// - 优先放电：保持适配器供电，把上限压到当前电量，停止给电池充电。
    func chargingLimitDecision(
        macBatteryPercent: Int?,
        externalBatteryPercent: Int?,
        balancedLower: Int = PowerFlowPolicyStore.balancedLowerPercent,
        balancedUpper: Int = PowerFlowPolicyStore.balancedUpperPercent,
        sailingActive: Bool? = nil,
        minimumHoldPercent: Int = ChargingLimitConstants.minimumHoldPercent
    ) -> ChargingLimitDecision {
        let lower = min(ChargingLimitConstants.fullChargePercent - 1,
                        max(PowerFlowPolicyStore.balancedPercentRange.lowerBound, balancedLower))
        let upper = min(ChargingLimitConstants.fullChargePercent,
                        max(lower + 1, balancedUpper))
        switch self {
        case .charging:
            return .hold(percent: upper)
        case .balanced:
            // Hysteresis: once the upper edge is reached, lower the active MCL
            // to the lower edge until the battery falls there; then charge to upper.
            guard let percent = macBatteryPercent else { return .hold(percent: upper) }
            if percent < 20 { return .allowFullCharge }
            if percent >= upper { return .hold(percent: lower) }
            if percent <= lower { return .hold(percent: upper) }
            return .hold(percent: (sailingActive ?? false) ? lower : upper)
        case .discharging:
            // System mode bottoms out at 80; custom mode may use the privileged 50% floor.
            let current = macBatteryPercent ?? minimumHoldPercent
            return .hold(percent: max(minimumHoldPercent,
                                      min(ChargingLimitConstants.fullChargePercent, current)))
        }
    }
}

/// Applies the panel policy to the system Manual Charge Limit through the
/// private PowerUI framework. Reads are safe anywhere; writes only happen
/// when the computed target actually changes, so the app does not fight a
/// limit configured outside the panel.
@MainActor
final class ChargingLimitController {
    static let shared = ChargingLimitController()
    static let minimumHoldPercent = ChargingLimitConstants.minimumHoldPercent
    static let fullChargePercent = ChargingLimitConstants.fullChargePercent

    struct Snapshot: Equatable {
        var isSupported = false
        var isEnabled = false
        var limitPercent: Int?
    }

    private(set) var snapshot = Snapshot()
    private(set) var lastAppliedLimit: Int?
    /// True once the panel (or an already-present system limit of our
    /// target value) owns the limit, so auto rules may change it.
    private(set) var isActive = false
    private(set) var lastError: String?
    private var customApplyTask: Task<Void, Never>?
    private var pendingCustomTarget: (target: Int, battery: Int?, reason: String, forceCut: Bool)?
    private var systemOverrideRestore: (enabled: Bool, limit: Int)?
    private var systemOverrideTarget: Int?

    private init() {
        refreshSnapshot()
        if snapshot.isEnabled, snapshot.limitPercent == Self.minimumHoldPercent {
            // The system already holds the balanced target; adopt it without
            // writing anything so the panel can show "已接入" immediately.
            lastAppliedLimit = Self.minimumHoldPercent
            isActive = true
        }
    }

    func refreshSnapshot() {
        let supported = bcpt_charge_limit_supported() == 1
        var limit: Int32 = 0
        let readState = bcpt_charge_limit_read(&limit)
        snapshot = Snapshot(
            isSupported: supported,
            isEnabled: readState == 1,
            limitPercent: readState == 1 ? Int(limit) : nil
        )
        if PowerFlowPolicyStore.chargeControlMode == .followSystem, supported {
            if readState == 0, PowerFlowPolicyStore.current != .discharging {
                // A disabled native MCL is a real system choice, not an 80/100
                // value for Bar Control to re-enable behind the user's back.
                isActive = false
                lastAppliedLimit = nil
            }
            let systemValue = readState == 1 ? Int(limit) : 100
            let isOurTemporaryOverride = isActive && lastAppliedLimit == systemValue
            if !isOurTemporaryOverride {
                PowerFlowPolicyStore.maximumChargePercent = systemValue
            }
        }
    }

    /// Computes and applies the needed change. Pass `userInitiated: true`
    /// when the user just picked a policy segment in the panel; auto rules
    /// (20% thresholds) run with `false`.
    func update(
        policy: PowerFlowPolicy,
        metrics: SystemMetrics,
        userInitiated: Bool
    ) {
        if userInitiated {
            isActive = true
        }
        refreshSnapshot()
        if PowerFlowPolicyStore.chargeControlMode == .followSystem {
            // In system mode, the native setting is the source of truth. Only
            // override it temporarily for explicit priority-discharge, then
            // restore the system value when the policy returns to charge/balance.
            if policy == .discharging {
                if systemOverrideRestore == nil {
                    systemOverrideRestore = (snapshot.isEnabled, snapshot.limitPercent ?? 100)
                }
                if systemOverrideTarget == nil {
                    systemOverrideTarget = metrics.batteryPercent
                }
                let decision = policy.chargingLimitDecision(
                    macBatteryPercent: systemOverrideTarget ?? metrics.batteryPercent,
                    externalBatteryPercent: metrics.externalBatteryPercent,
                    balancedLower: 80,
                    balancedUpper: PowerFlowPolicyStore.maximumChargePercent
                )
                apply(decision, reason: userInitiated ? "policy" : "auto", batteryPercent: metrics.batteryPercent)
            } else if systemOverrideRestore != nil {
                let prior = systemOverrideRestore!
                let restored = prior.enabled
                    ? bcpt_charge_limit_set(Int32(prior.limit)) == 1
                    : bcpt_charge_limit_disable() == 1
                if restored {
                    systemOverrideRestore = nil
                    systemOverrideTarget = nil
                    lastAppliedLimit = nil
                    isActive = false
                    lastError = nil
                    refreshSnapshot()
                    AppLog.write("system charge policy restored enabled=\(prior.enabled) limit=\(prior.limit)")
                } else {
                    lastError = "恢复系统原有充电设置失败"
                }
            } else if isActive, lastAppliedLimit != nil {
                apply(.hold(percent: PowerFlowPolicyStore.maximumChargePercent), reason: "restore-system-limit",
                      batteryPercent: metrics.batteryPercent)
            }
            return
        }
        if PowerFlowPolicyStore.chargeControlMode == .custom { isActive = true }
        guard isActive else { return }
        if policy == .discharging {
            if PowerFlowPolicyStore.manualDischargeTarget == nil {
                PowerFlowPolicyStore.manualDischargeTarget = metrics.batteryPercent
            }
        } else {
            PowerFlowPolicyStore.manualDischargeTarget = nil
        }
        if policy == .balanced, let percent = metrics.batteryPercent {
            PowerFlowPolicyStore.balancedSailingActive = PowerFlowPolicyStore.nextBalancedSailingState(
                batteryPercent: percent,
                lower: PowerFlowPolicyStore.balancedLowerPercent,
                upper: PowerFlowPolicyStore.balancedUpperPercent,
                wasSailing: PowerFlowPolicyStore.balancedSailingActive
            )
        }
        let decision = policy.chargingLimitDecision(
            macBatteryPercent: policy == .discharging
                ? (PowerFlowPolicyStore.manualDischargeTarget ?? metrics.batteryPercent)
                : metrics.batteryPercent,
            externalBatteryPercent: metrics.externalBatteryPercent,
            sailingActive: PowerFlowPolicyStore.balancedSailingActive,
            minimumHoldPercent: PowerFlowPolicyStore.balancedPercentRange.lowerBound
        )
        apply(decision, reason: userInitiated ? "policy" : "auto", batteryPercent: metrics.batteryPercent,
              forceWallPowerCut: policy == .discharging)
    }

    @discardableResult
    func setSystemLimit(_ percent: Int) -> Bool {
        guard PowerFlowPolicyStore.chargeControlMode == .followSystem else { return false }
        let target = min(100, max(80, percent))
        guard snapshot.isSupported else {
            lastError = "本机不支持系统充电控制"
            return false
        }
        let success = bcpt_charge_limit_set(Int32(target)) == 1
        if success {
            PowerFlowPolicyStore.maximumChargePercent = target
            lastAppliedLimit = target
            systemOverrideRestore = nil
            systemOverrideTarget = nil
            isActive = true
            lastError = nil
            refreshSnapshot()
        } else {
            lastError = "macOS 未接受 \(target)% 系统上限"
        }
        AppLog.write("system charge limit set target=\(target) success=\(success)")
        return success
    }

    func setChargeControlMode(_ mode: PowerFlowPolicyStore.ChargeControlMode, metrics: SystemMetrics) async -> Bool {
        guard mode != PowerFlowPolicyStore.chargeControlMode else { return true }
        if mode == .custom {
            refreshSnapshot()
            let priorSetting = systemOverrideRestore ?? (snapshot.isEnabled, snapshot.limitPercent ?? 100)
            let prior = priorSetting.enabled ? priorSetting.limit : 100
            PowerFlowPolicyStore.savedSystemChargeLimit = prior
            PowerFlowPolicyStore.savedSystemChargeLimitEnabled = priorSetting.enabled
            if systemOverrideRestore != nil {
                let restored = priorSetting.enabled
                    ? bcpt_charge_limit_set(Int32(priorSetting.limit)) == 1
                    : bcpt_charge_limit_disable() == 1
                guard restored else {
                    lastError = "先恢复系统原有充电设置失败；未切换到自定义模式"
                    return false
                }
                systemOverrideRestore = nil
                systemOverrideTarget = nil
            }
            PowerFlowPolicyStore.chargeControlMode = .custom
            PowerFlowPolicyStore.balancedSailingActive = false
            isActive = true
            update(policy: PowerFlowPolicyStore.current, metrics: metrics, userInitiated: true)
            AppLog.write("charge control mode custom saved-system=\(prior)")
            return true
        }

        let restore = PowerFlowPolicyStore.savedSystemChargeLimit ?? PowerFlowPolicyStore.maximumChargePercent
        let target = min(100, max(80, restore))
        let shouldEnable = PowerFlowPolicyStore.savedSystemChargeLimitEnabled
        let restored = shouldEnable
            ? bcpt_charge_limit_set(Int32(target)) == 1
            : bcpt_charge_limit_disable() == 1
        guard restored else {
            lastError = "恢复 macOS 原有充电上限 \(target)% 失败；仍保留自定义模式"
            return false
        }
        guard await AdapterDischargeController.shared.setCutAndWait(false, reason: "restore-system-mode") else {
            lastError = AdapterDischargeController.shared.lastError ?? "恢复外接电源失败；仍保留自定义模式"
            return false
        }
        PowerFlowPolicyStore.maximumChargePercent = target
        PowerFlowPolicyStore.savedSystemChargeLimit = nil
        PowerFlowPolicyStore.savedSystemChargeLimitEnabled = false
        PowerFlowPolicyStore.chargeControlMode = .followSystem
        isActive = false
        lastAppliedLimit = target
        lastError = nil
        refreshSnapshot()
        AppLog.write("charge control mode system restored=\(target)")
        return true
    }

    /// Safety hand-off before sleep/quit: restore the exact macOS setting that
    /// existed before custom mode. The app re-applies its custom band after wake.
    func restoreSystemSettingSynchronously(reason: String) {
        if let override = systemOverrideRestore {
            let restored = override.enabled
                ? bcpt_charge_limit_set(Int32(override.limit)) == 1
                : bcpt_charge_limit_disable() == 1
            if restored {
                systemOverrideRestore = nil
                systemOverrideTarget = nil
            }
            AppLog.write("charging-limit priority handoff reason=\(reason) target=\(override.limit) enabled=\(override.enabled) success=\(restored)")
        }
        guard PowerFlowPolicyStore.chargeControlMode == .custom,
              let prior = PowerFlowPolicyStore.savedSystemChargeLimit else { return }
        let enabled = PowerFlowPolicyStore.savedSystemChargeLimitEnabled
        let restored = enabled
            ? bcpt_charge_limit_set(Int32(prior)) == 1
            : bcpt_charge_limit_disable() == 1
        AppLog.write("charging-limit custom handoff reason=\(reason) target=\(prior) enabled=\(enabled) success=\(restored)")
    }

    @discardableResult
    private func apply(_ decision: ChargingLimitDecision, reason: String, batteryPercent: Int?,
                       forceWallPowerCut: Bool = false) -> Bool {
        guard snapshot.isSupported else {
            lastError = "本机不支持系统充电控制"
            return false
        }
        let isCustom = PowerFlowPolicyStore.chargeControlMode == .custom
        let target = ChargingLimitConstants.effectiveLimit(
            policyLimit: decision.limitPercent,
            maximum: isCustom ? PowerFlowPolicyStore.balancedUpperPercent : PowerFlowPolicyStore.maximumChargePercent,
            minimum: isCustom ? PowerFlowPolicyStore.balancedPercentRange.lowerBound : 80
        )
        if isCustom {
            let adapter = AdapterDischargeController.shared
            adapter.refresh()
            let shouldCut = target < 80 && (forceWallPowerCut || (batteryPercent.map { $0 > target } ?? false))
            if target == lastAppliedLimit, adapter.isCut == shouldCut { return true }
            pendingCustomTarget = (target, batteryPercent, reason, forceWallPowerCut)
            guard customApplyTask == nil else { return true }
            customApplyTask = Task { [weak self] in
                guard let self else { return }
                while let request = self.pendingCustomTarget {
                    self.pendingCustomTarget = nil
                    await self.applyCustomTarget(request.target, batteryPercent: request.battery, reason: request.reason,
                                                 forceWallPowerCut: request.forceCut)
                }
                self.customApplyTask = nil
            }
            return true
        }
        guard target != lastAppliedLimit else { return true }
        let success = bcpt_charge_limit_set(Int32(target)) == 1
        if success {
            lastAppliedLimit = target
            lastError = nil
            refreshSnapshot()
        } else {
            lastError = "设置充电上限 \(target)% 失败"
        }
        AppLog.write(
            "charging-limit apply target=\(target) reason=\(reason) success=\(success)"
        )
        return success
    }

    private func applyCustomTarget(_ target: Int, batteryPercent: Int?, reason: String, forceWallPowerCut: Bool) async {
        let adapter = AdapterDischargeController.shared
        let success: Bool
        if target < 80 {
            guard let batteryPercent else {
                lastError = "读不到本机电量，未执行 80% 以下的自定义区间"
                return
            }
            guard await adapter.installedHelperSupportsCustomChargeLimit() else {
                lastError = "80% 以下需要更新电源辅助组件；请在自定义区间设置中安装"
                AppLog.write("charging-limit custom target=\(target) skipped: privileged helper unavailable")
                return
            }
            let result = await adapter.setCustomChargeLimit(target)
            guard result.ok else {
                lastError = AdapterDischargeController.humanReadableFailure(result.message)
                AppLog.write("charging-limit custom target=\(target) helper failed \(result.message ?? "nil")")
                return
            }
            let mustCutWallPower = forceWallPowerCut || batteryPercent > target
            guard await adapter.setCutAndWait(mustCutWallPower, reason: "custom-limit-\(target)") else {
                lastError = adapter.lastError ?? "无法安全切换外接电源"
                return
            }
            success = true
        } else {
            success = bcpt_charge_limit_set(Int32(target)) == 1
            guard success else {
                lastError = "设置系统充电上限 \(target)% 失败"
                return
            }
            // A native MCL target can handle the range again; make sure wall
            // power is restored after writing the accepted native value.
            guard await adapter.setCutAndWait(false, reason: "custom-native-limit-\(target)") else {
                lastError = adapter.lastError ?? "未能恢复外接电源"
                return
            }
        }
        guard success else { return }
        lastAppliedLimit = target
        isActive = true
        lastError = nil
        refreshSnapshot()
        AppLog.write("charging-limit custom apply target=\(target) battery=\(batteryPercent.map(String.init) ?? "unknown") reason=\(reason)")
    }

    /// Short suffix for the "Mac 供电" label.
    var summaryText: String {
        guard snapshot.isSupported else { return "不支持控制" }
        if isActive, let applied = lastAppliedLimit {
            return "上限\(applied)%"
        }
        if let limit = snapshot.limitPercent {
            return "系统上限\(limit)%"
        }
        return "点选接入"
    }

    /// One-line detail for the accessibility value.
    var accessibilityText: String {
        guard snapshot.isSupported else {
            return "本机系统不支持充电上限控制"
        }
        if isActive, let applied = lastAppliedLimit {
            return "已接入系统充电上限 \(applied)%"
        }
        if let limit = snapshot.limitPercent {
            return "系统已有充电上限 \(limit)%，选择策略后由本应用接管"
        }
        return "点选策略即可接入系统充电上限控制"
    }
}
