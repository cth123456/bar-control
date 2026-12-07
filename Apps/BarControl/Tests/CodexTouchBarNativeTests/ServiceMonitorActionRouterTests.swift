import AppKit
import XCTest
@testable import CodexTouchBarNative

@MainActor
final class ServiceMonitorActionRouterTests: XCTestCase {
    func testDirectoryClassificationUsesFilesystemInsteadOfTrailingSlash() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("barcontrol-service-router-\(UUID().uuidString)", isDirectory: true)
        let folder = root.appendingPathComponent("logs", isDirectory: true)
        let file = folder.appendingPathComponent("service.log")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("log".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: root) }

        let ordinaryFolderURL = URL(fileURLWithPath: folder.path, isDirectory: false)
        XCTAssertFalse(ordinaryFolderURL.hasDirectoryPath)
        XCTAssertTrue(ServiceMonitorActionRouter.isDirectoryURL(ordinaryFolderURL))
        XCTAssertFalse(ServiceMonitorActionRouter.isDirectoryURL(file))
    }
}
