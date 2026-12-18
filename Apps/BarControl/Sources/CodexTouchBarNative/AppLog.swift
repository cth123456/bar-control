import Foundation

enum AppLog {
    private static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/CodexTouchBarNative.log")
    private static let writer = Writer()

    private final class Writer: @unchecked Sendable {
        private let lock = NSRecursiveLock()
        private let formatter = ISO8601DateFormatter()
        private var fileHandle: FileHandle?

        func reset() {
            lock.lock()
            defer { lock.unlock() }
            try? fileHandle?.close()
            fileHandle = nil
            try? FileManager.default.createDirectory(
                at: AppLog.url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try? Data().write(to: AppLog.url, options: .atomic)
            writeUnlocked("log reset")
        }

        func write(_ message: String) {
            lock.lock()
            defer { lock.unlock() }
            writeUnlocked(message)
        }

        private func writeUnlocked(_ message: String) {
            let line = "\(formatter.string(from: Date())) \(message)\n"
            guard let data = line.data(using: .utf8) else { return }
            if fileHandle == nil {
                if !FileManager.default.fileExists(atPath: AppLog.url.path) {
                    FileManager.default.createFile(atPath: AppLog.url.path, contents: nil)
                }
                fileHandle = try? FileHandle(forWritingTo: AppLog.url)
            }
            guard let handle = fileHandle else { return }
            do {
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            } catch {
                try? handle.close()
                fileHandle = nil
            }
        }
    }

    static func reset() {
        writer.reset()
    }

    static func write(_ message: String) {
        writer.write(message)
    }
}
