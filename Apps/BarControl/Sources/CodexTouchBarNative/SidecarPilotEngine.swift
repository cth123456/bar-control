import AppKit
import Darwin
import Foundation

/// Bar Control 内置的随航连接引擎。以前这些动作由可选的「随航管家.app」执行，
/// 现在连接、断开、设备发现、状态与诊断都收敛到主 App。
@MainActor
enum SidecarPilotEngine {
    struct Result {
        let success: Bool
        let message: String
        let detail: String
    }

    enum Method: String, CaseIterable {
        case direct
        case reconnect
        case systemUI

        var label: String {
            switch self {
            case .direct: return "直连"
            case .reconnect: return "重连"
            case .systemUI: return "系统连接"
            }
        }

        var timeout: TimeInterval {
            switch self {
            case .direct: return 8
            case .reconnect: return 8
            case .systemUI: return 20
            }
        }
    }

    private struct CommandResult {
        let status: Int32
        let output: String
    }

    private struct MethodStat: Codable {
        var attempts = 0
        var successes = 0
        var totalSeconds = 0.0
        var recent: [Bool] = []

        var successRate: Double {
            attempts == 0 ? 0 : Double(successes) / Double(attempts)
        }

        var averageSeconds: Double {
            attempts == 0 ? 99 : totalSeconds / Double(attempts)
        }
    }

    private struct Statistics: Codable {
        var version = 1
        var methods: [String: MethodStat] = [:]
    }

    private struct LastActionRecord: Codable {
        let timestamp: Date
        let source: String
        let success: Bool
        let message: String
        let detail: String
    }

    private enum Bridge {
        private static let frameworkPath = "/System/Library/PrivateFrameworks/SidecarCore.framework/SidecarCore"
        private static let loaded = dlopen(frameworkPath, RTLD_NOW) != nil
        private static let lock = NSLock()
        nonisolated(unsafe) private static var cachedManager: NSObject?
        nonisolated(unsafe) private static var lookupFailed = false

        final class CallbackBox {
            private let lock = NSLock()
            private var stored = ""
            var message: String {
                get { lock.lock(); defer { lock.unlock() }; return stored }
                set { lock.lock(); stored = newValue; lock.unlock() }
            }
        }

        static var manager: NSObject? {
            lock.lock()
            defer { lock.unlock() }
            if let cachedManager { return cachedManager }
            if lookupFailed { return nil }
            guard loaded,
                  let type = NSClassFromString("SidecarDisplayManager") as? NSObject.Type,
                  let shared = type.perform(NSSelectorFromString("sharedManager"))?.takeUnretainedValue() as? NSObject else {
                lookupFailed = true
                return nil
            }
            cachedManager = shared
            return shared
        }

        static var isAvailable: Bool { manager != nil }

        private static func object(_ target: NSObject, _ name: String) -> AnyObject? {
            let selector = NSSelectorFromString(name)
            guard target.responds(to: selector), let value = target.perform(selector) else { return nil }
            return value.takeUnretainedValue()
        }

        private static func devices(_ target: NSObject, _ name: String) -> [NSObject] {
            (object(target, name) as? [NSObject]) ?? []
        }

        private static func name(of device: NSObject) -> String {
            ((object(device, "name") as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        private static func matches(_ candidate: String, _ wanted: String) -> Bool {
            candidate.compare(wanted, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }

        static func availableDeviceNames() -> [String] {
            guard let manager else { return [] }
            var pools = [
                devices(manager, "connectedDevices"),
                devices(manager, "recentDevices"),
                devices(manager, "devices"),
            ]
            if let type = NSClassFromString("SidecarDevice") as? NSObject.Type,
               let discovered = type.perform(NSSelectorFromString("allDevices"))?.takeUnretainedValue() as? [NSObject] {
                pools.append(discovered)
            }
            return Array(Set(pools.flatMap { $0.map(name(of:)) }.filter { !$0.isEmpty }))
                .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        }

        static func discoverDeviceNames(waitFor seconds: TimeInterval) -> [String] {
            let deadline = Date().addingTimeInterval(seconds)
            while true {
                let names = availableDeviceNames()
                if !names.isEmpty || Date() >= deadline { return names }
                Thread.sleep(forTimeInterval: 0.5)
            }
        }

        static func isRegistered(_ deviceName: String) -> Bool {
            guard let manager else { return false }
            return devices(manager, "connectedDevices").contains { matches(name(of: $0), deviceName) }
        }

        static func hasSidecarDisplay() -> Bool {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
            task.arguments = ["SPDisplaysDataType", "-json"]
            let pipe = Pipe()
            task.standardOutput = pipe
            do {
                try task.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                task.waitUntilExit()
                guard task.terminationStatus == 0 else { return false }
                return String(data: data, encoding: .utf8)?.contains("Sidecar Display") == true
            } catch {
                return false
            }
        }

        static func isConnected(_ deviceName: String) -> Bool {
            isRegistered(deviceName) && hasSidecarDisplay()
        }

        private static func findDevice(named deviceName: String, pollFor seconds: TimeInterval) -> NSObject? {
            guard let manager else { return nil }
            let deadline = Date().addingTimeInterval(seconds)
            while true {
                var pools = [devices(manager, "connectedDevices"), devices(manager, "devices")]
                if let type = NSClassFromString("SidecarDevice") as? NSObject.Type,
                   let discovered = type.perform(NSSelectorFromString("allDevices"))?.takeUnretainedValue() as? [NSObject] {
                    pools.append(discovered)
                }
                for pool in pools {
                    if let hit = pool.first(where: { matches(name(of: $0), deviceName) }) { return hit }
                }
                if Date() >= deadline { return nil }
                Thread.sleep(forTimeInterval: 0.4)
            }
        }

        static func setConnected(_ connected: Bool, device deviceName: String, timeout: TimeInterval) -> CommandResult {
            guard let manager else { return CommandResult(status: 1, output: "系统随航接口不可用") }
            guard let device = findDevice(named: deviceName, pollFor: connected ? 3 : 0) else {
                return CommandResult(status: 1, output: "未找到随航设备 \(deviceName)")
            }
            let selectorName = connected ? "connectToDevice:completion:" : "disconnectFromDevice:completion:"
            let selector = NSSelectorFromString(selectorName)
            guard manager.responds(to: selector) else {
                return CommandResult(status: 1, output: "系统接口不支持 \(selectorName)")
            }
            let done = DispatchSemaphore(value: 0)
            let box = CallbackBox()
            let completion: @convention(block) (AnyObject?) -> Void = { error in
                box.message = error.map { "\($0)" } ?? ""
                done.signal()
            }
            _ = manager.perform(selector, with: device, with: unsafeBitCast(completion, to: AnyObject.self))
            guard done.wait(timeout: .now() + timeout) == .success else {
                return CommandResult(status: 124, output: "\(connected ? "连接" : "断开")请求超时")
            }
            return box.message.isEmpty
                ? CommandResult(status: 0, output: connected ? "on" : "off")
                : CommandResult(status: 1, output: box.message)
        }
    }

    static var supportDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/SidecarPilot", isDirectory: true)
    }

    static var configurationURL: URL { supportDirectory.appendingPathComponent("configuration.json") }
    static var touchBarStateURL: URL { supportDirectory.appendingPathComponent("touchbar-state.tsv") }
    static var lastConnectionURL: URL { supportDirectory.appendingPathComponent("last-connection.json") }
    static var lastActionURL: URL { supportDirectory.appendingPathComponent("last-action.json") }
    static var statisticsURL: URL { supportDirectory.appendingPathComponent("statistics.json") }
    static var logURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/SidecarPilot.log")
    }

    static var systemScriptURL: URL? {
        Bundle.main.url(forResource: "connect-sidecar", withExtension: "applescript")
    }

    static func loadTargetDevice() -> String {
        if let data = try? Data(contentsOf: configurationURL),
           let text = String(data: data, encoding: .utf8),
           let match = text.range(of: "\"targetDevice\"\\s*:\\s*\"([^\"]+)\"", options: .regularExpression) {
            let value = String(text[match])
            let parts = value.split(separator: "\"")
            if let device = parts.last, !device.isEmpty { return String(device) }
        }
        return UserDefaults.standard.string(forKey: "TargetDevice")?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    static func saveTargetDevice(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        UserDefaults.standard.set(trimmed, forKey: "TargetDevice")
        do {
            try FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
            let json = try JSONSerialization.data(
                withJSONObject: ["targetDevice": trimmed],
                options: [.prettyPrinted, .sortedKeys]
            )
            try json.write(to: configurationURL, options: .atomic)
        } catch {
            log("save configuration failed=\(error.localizedDescription)")
        }
    }

    static func availableDeviceNames() -> [String] { Bridge.availableDeviceNames() }

    static func discoverDeviceNames(waitFor seconds: TimeInterval) -> [String] {
        Bridge.discoverDeviceNames(waitFor: seconds)
    }

    nonisolated(unsafe) private static var cancelled = false
    nonisolated(unsafe) private static var pipelineRunning = false

    static func cancel() {
        cancelled = true
        log("cancelled by user")
    }

    static var isPipelineRunning: Bool { pipelineRunning }

    static func connect(repair: Bool = false, onStage: @escaping @MainActor (String, String) -> Void) async -> Result {
        guard !pipelineRunning else { return Result(success: false, message: "随航操作正在进行", detail: "请稍候") }
        pipelineRunning = true
        cancelled = false
        defer { pipelineRunning = false }
        let device = loadTargetDevice()
        guard !device.isEmpty else {
            let result = Result(success: false, message: "尚未配置 iPad", detail: "请先设置设备名称")
            finish(result, source: "Bar Control")
            return result
        }
        // 旧随航管家的语义：设备登记 + Sidecar Display 实际存在才算连接成功。
        // 设备已登记但显示器没建立时必须继续重建，不能报“未重复连接”。
        let registeredBefore = Bridge.isRegistered(device)
        let displayBefore = Bridge.hasSidecarDisplay()
        if registeredBefore && displayBefore {
            if repair {
                onStage("正在重建随航连接…", "断开现有会话")
                let cut = Bridge.setConnected(false, device: device, timeout: 8)
                guard cut.status == 0, await waitForDisconnection(timeout: 12) else {
                    let result = Result(success: false, message: "随航断开失败", detail: "未执行重连")
                    finish(result, source: "Bar Control")
                    return result
                }
                await sleepCheckingCancel(1.5)
            } else {
                let result = Result(success: true, message: "随航已连接", detail: "当前会话，未重复连接")
                finish(result, source: "Bar Control")
                return result
            }
        } else if registeredBefore {
                // 设备登记了但显示器没建立：走一次断开重连，而不是谎报已连接。
                onStage("正在重建随航连接…", "设备已登记但显示器未建立")
                let cut = Bridge.setConnected(false, device: device, timeout: 8)
                if cut.status == 0 {
                    _ = await waitForDisconnection(timeout: 12)
                    await sleepCheckingCancel(1.5)
                } else {
                    log("stale registration rebuild disconnect failed=\(cut.output)")
                }
        }

        let methods = orderedMethods()
        for index in methods.indices {
            let method = methods[index]
            if cancelled {
                let result = Result(success: false, message: "已取消连接", detail: "取消")
                finish(result, source: "Bar Control")
                return result
            }
            onStage("\(method.label)中…", "\(index + 1)/3")
            let started = Date()
            let command = await perform(method, device: device)
            let success = await waitForConnection(timeout: method.timeout)
            record(method: method, success: success, duration: Date().timeIntervalSince(started))
            if success {
                saveLastConnectionMethod(method.label, device: device)
                let result = Result(success: true, message: "随航连接成功", detail: elapsedText(started))
                finish(result, source: "Bar Control")
                return result
            }
            if command.status != 0 { log("\(method.rawValue) failed=\(command.output)") }
        }
        let result = Result(
            success: false,
            message: Bridge.isAvailable ? "三种方式均未连上 iPad" : "系统随航接口不可用",
            detail: "请检查设备名称、账户与显示器设置"
        )
        saveLastConnectionMethod("失败（直连、重连、系统设置）", device: device)
        finish(result, source: "Bar Control")
        return result
    }

    static func disconnect(onStage: @escaping @MainActor (String, String) -> Void) async -> Result {
        guard !pipelineRunning else { return Result(success: false, message: "随航操作正在进行", detail: "请稍候") }
        pipelineRunning = true
        cancelled = false
        defer { pipelineRunning = false }
        let device = loadTargetDevice()
        guard !device.isEmpty else {
            let result = Result(success: false, message: "尚未配置 iPad", detail: "请先设置设备名称")
            finish(result, source: "Bar Control")
            return result
        }
        onStage("断开随航中…", "SidecarCore")
        let command = Bridge.setConnected(false, device: device, timeout: 8)
        guard command.status == 0 else {
            let result = Result(success: false, message: "随航断开失败", detail: command.output)
            finish(result, source: "Bar Control")
            return result
        }
        let result = if await waitForDisconnection(timeout: 12) {
            Result(success: true, message: "随航已断开", detail: "通用控制由 macOS 自动恢复")
        } else {
            Result(success: false, message: "随航断开超时", detail: "请重试")
        }
        finish(result, source: "Bar Control")
        return result
    }

    private static func orderedMethods() -> [Method] {
        guard let data = try? Data(contentsOf: statisticsURL),
              let stats = try? JSONDecoder().decode(Statistics.self, from: data),
              Method.allCases.allSatisfy({ (stats.methods[$0.rawValue]?.attempts ?? 0) >= 5 }) else {
            return Method.allCases
        }
        return Method.allCases.sorted { lhs, rhs in
            score(stats.methods[lhs.rawValue]) > score(stats.methods[rhs.rawValue])
        }
    }

    private static func score(_ stat: MethodStat?) -> Double {
        guard let stat else { return -1000 }
        return stat.successRate * 100 - min(stat.averageSeconds, 30)
    }

    private static func record(method: Method, success: Bool, duration: TimeInterval) {
        var stats = (try? Data(contentsOf: statisticsURL))
            .flatMap { try? JSONDecoder().decode(Statistics.self, from: $0) } ?? Statistics()
        var item = stats.methods[method.rawValue] ?? MethodStat()
        item.attempts += 1
        if success { item.successes += 1 }
        item.totalSeconds += duration
        item.recent.append(success)
        if item.recent.count > 10 { item.recent.removeFirst(item.recent.count - 10) }
        stats.methods[method.rawValue] = item
        guard let data = try? JSONEncoder().encode(stats) else { return }
        try? FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        try? data.write(to: statisticsURL, options: .atomic)
    }

    private static func perform(_ method: Method, device: String) async -> CommandResult {
        switch method {
        case .direct:
            return Bridge.setConnected(true, device: device, timeout: method.timeout)
        case .reconnect:
            if Bridge.isRegistered(device) {
                _ = Bridge.setConnected(false, device: device, timeout: 8)
            }
            await sleepCheckingCancel(2)
            return Bridge.setConnected(true, device: device, timeout: method.timeout)
        case .systemUI:
            guard AXIsProcessTrusted() else { return CommandResult(status: 77, output: "需要辅助功能权限") }
            guard let script = systemScriptURL else { return CommandResult(status: 2, output: "缺少系统连接脚本") }
            return await Task.detached(priority: .userInitiated) {
                let task = Process()
                task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                task.arguments = [script.path, device]
                do {
                    try task.run()
                    task.waitUntilExit()
                    return CommandResult(status: task.terminationStatus, output: "")
                } catch {
                    return CommandResult(status: 127, output: error.localizedDescription)
                }
            }.value
        }
    }

    private static func waitForConnection(timeout: TimeInterval) async -> Bool {
        let device = loadTargetDevice()
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if Bridge.isConnected(device) { return true }
            // system_profiler 是子进程，0.75s 间隔与旧版一致，避免高频扫描。
            try? await Task.sleep(for: .milliseconds(750))
        }
        return false
    }

    private static func waitForDisconnection(timeout: TimeInterval) async -> Bool {
        let device = loadTargetDevice()
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !Bridge.isRegistered(device) {
                // 设备登记已消失，但仍需等 Sidecar Display 真正移除。
                if !Bridge.hasSidecarDisplay() { return true }
            }
            try? await Task.sleep(for: .milliseconds(400))
        }
        return !Bridge.isRegistered(device) && !Bridge.hasSidecarDisplay()
    }

    private static func sleepCheckingCancel(_ seconds: TimeInterval) async {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if cancelled { return }
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    private static func elapsedText(_ started: Date) -> String {
        String(format: "%.1f 秒", Date().timeIntervalSince(started))
    }

    static func writeTouchBarState(_ status: SidecarStatus) {
        let clean = { (text: String) in text.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ") }
        let content = "\(status.state)\t\(clean(status.message))\t\(clean(status.detail))\n"
        do {
            try FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
            try content.write(to: touchBarStateURL, atomically: true, encoding: .utf8)
        } catch { log("state write failed=\(error)") }
    }

    static func lastConnectionMethod() -> String {
        guard let data = try? Data(contentsOf: lastConnectionURL),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let method = json["method"] as? String else { return "" }
        return method
    }

    private static func saveLastConnectionMethod(_ method: String, device: String) {
        let value: [String: Any] = ["method": method, "device": device]
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]) else { return }
        try? FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        try? data.write(to: lastConnectionURL, options: .atomic)
    }

    static func lastAction() -> (source: String, success: Bool, message: String, detail: String, timestamp: Date)? {
        guard let data = try? Data(contentsOf: lastActionURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let record = try? decoder.decode(LastActionRecord.self, from: data) else { return nil }
        return (record.source, record.success, record.message, record.detail, record.timestamp)
    }

    private static func finish(_ result: Result, source: String) {
        let status = SidecarStatus(
            state: result.success ? "success" : "failure",
            message: result.message,
            detail: result.detail
        )
        writeTouchBarState(status)
        let record = LastActionRecord(
            timestamp: Date(), source: source, success: result.success,
            message: result.message, detail: result.detail
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try? FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        if let data = try? encoder.encode(record) {
            try? data.write(to: lastActionURL, options: .atomic)
        }
        log("\(source) \(result.success ? "success" : "failure") \(result.message) / \(result.detail)")
    }

    static func log(_ line: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let text = "\(formatter.string(from: Date())) \(line)\n"
        guard let data = text.data(using: .utf8) else { return }
        let path = logURL.path
        if FileManager.default.fileExists(atPath: path), let handle = FileHandle(forWritingAtPath: path) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: logURL, options: .atomic)
        }
    }

    /// 与随航管家一致的红action诊断包，主目录路径会被替换成 ~。
    static func createDiagnosticArchive() throws -> URL {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("SidecarPilot-Diagnostic-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let report = [
            "随航诊断报告（由 Bar Control 生成）",
            "生成时间：\(ISO8601DateFormatter().string(from: Date()))",
            "目标设备：\(loadTargetDevice().isEmpty ? "未配置" : loadTargetDevice())",
            "SidecarCore：\(Bridge.isAvailable ? "可用" : "不可用")",
            "已发现设备：\(availableDeviceNames().joined(separator: ", "))",
            "最近连接方式：\(lastConnectionMethod().isEmpty ? "无记录" : lastConnectionMethod())",
            "辅助功能授权：\(AXIsProcessTrusted() ? "已授权" : "未授权")",
        ].joined(separator: "\n") + "\n"
        try report.write(to: temp.appendingPathComponent("诊断摘要.txt"), atomically: true, encoding: .utf8)
        let sources: [URL] = [logURL, lastConnectionURL, lastActionURL]
        for source in sources where FileManager.default.fileExists(atPath: source.path) {
            let data = try Data(contentsOf: source)
            let text: String? = String(data: data, encoding: .utf8)
            let redacted = text?.replacingOccurrences(
                of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~"
            )
            try (redacted?.data(using: .utf8) ?? data).write(
                to: temp.appendingPathComponent(source.lastPathComponent), options: .atomic
            )
        }
        let archive = FileManager.default.temporaryDirectory
            .appendingPathComponent("SidecarPilot-Diagnostic-\(UUID().uuidString).zip")
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        task.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", temp.path, archive.path]
        try task.run()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
        return archive
    }
}
