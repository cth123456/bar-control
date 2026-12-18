import AppKit
import CoreGraphics
import Darwin

/// 只读取系统当前连接，不启动随航管家，也不执行连接、断开或通用控制修复。
@MainActor
enum SidecarConnectionMonitor {
    static private(set) var connectedDevices: [String]?
    private static var refreshing = false
    private static var lastRefresh = Date.distantPast

    static func refreshIfNeeded(maxAge: TimeInterval = 5,
                                onUpdate: @escaping @MainActor () -> Void) {
        guard !refreshing, Date().timeIntervalSince(lastRefresh) >= maxAge else { return }
        refreshing = true
        Task {
            let names = await Task.detached(priority: .utility) { SidecarConnectionReader.read() }.value
            connectedDevices = names
            lastRefresh = Date()
            refreshing = false
            onUpdate()
        }
    }

    static func refreshNow() async -> [String]? {
        let names = await Task.detached(priority: .utility) {
            SidecarConnectionReader.read()
        }.value
        connectedDevices = names
        lastRefresh = Date()
        return names
    }

    static func apply(_ devices: [String]?) {
        connectedDevices = devices
    }
}

enum SidecarConnectionReader {
    private static let frameworkLoaded = dlopen(
        "/System/Library/PrivateFrameworks/SidecarCore.framework/SidecarCore", RTLD_NOW
    ) != nil

    static func read() -> [String]? {
        // 与随航管家使用相同的只读 connectedDevices 接口，可识别外部快捷指令的连接。
        let shared = NSSelectorFromString("sharedManager")
        let connected = NSSelectorFromString("connectedDevices")
        guard frameworkLoaded,
              let type = NSClassFromString("SidecarDisplayManager") as? NSObject.Type,
              type.responds(to: shared),
              let manager = type.perform(shared)?.takeUnretainedValue() as? NSObject,
              manager.responds(to: connected),
              let devices = manager.perform(connected)?.takeUnretainedValue() as? [NSObject] else {
            return nil
        }
        let names = devices.map { device in
            let name = NSSelectorFromString("name")
            guard device.responds(to: name),
                  let value = device.perform(name)?.takeUnretainedValue() as? String,
                  !value.isEmpty else { return "iPad" }
            return value
        }
        // SidecarCore 的 connectedDevices 只代表设备登记，显示器可能并没有真正建立。
        // 旧随航管家用 system_profiler 的 Sidecar Display 做二次确认，这里保持一致。
        guard !names.isEmpty, displayIsConnected else { return [] }
        return names
    }

    static var displayIsConnected: Bool {
        SidecarDisplayProbe.isConnected()
    }
}

enum SidecarDisplayProbe {
    static func matches(vendor: UInt32, model: UInt32) -> Bool {
        vendor == 0x6161_706C && model == 0x6950_6164 // "aapl" / "iPad"
    }

    static func isConnected() -> Bool {
        var storage = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        let result = CGGetOnlineDisplayList(32, &storage, &count)
        if result == .success {
            let online = storage.prefix(Int(min(count, 32)))
            if online.contains(where: { id in
                CGDisplayIsBuiltin(id) == 0
                    && matches(
                        vendor: CGDisplayVendorNumber(id),
                        model: CGDisplayModelNumber(id)
                    )
            }) {
                return true
            }
            if !online.isEmpty {
                return false
            }
        }
        return legacySystemProfilerIsConnected()
    }

    private static func legacySystemProfilerIsConnected() -> Bool {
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
}
