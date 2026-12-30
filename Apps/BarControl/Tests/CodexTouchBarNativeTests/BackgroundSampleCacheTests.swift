import XCTest
@testable import CodexTouchBarNative

final class BackgroundSampleCacheTests: XCTestCase {
    func testBlockedOptionalReaderDoesNotBlockOrAccumulateWork() {
        let cache = BackgroundSampleCache<String, Int>(minimumInterval: 30, label: "test.power.blocked")
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        XCTAssertNil(cache.read(key: "ipad") { _ in
            started.signal()
            _ = release.wait(timeout: .now() + 3)
            return 8
        })
        XCTAssertEqual(started.wait(timeout: .now() + 1), .success)
        let began = Date()
        for _ in 0..<100 {
            XCTAssertNil(cache.read(key: "ipad") { _ in
                XCTFail("must not start another reader while the first is blocked")
                return 99
            })
        }
        XCTAssertLessThan(Date().timeIntervalSince(began), 0.5)
    }

    func testCompletedSampleIsCachedAndRateLimited() {
        let cache = BackgroundSampleCache<String, Int>(minimumInterval: 30, label: "test.power.cache")
        XCTAssertNil(cache.read(key: "ipad") { _ in 8 })
        let deadline = Date().addingTimeInterval(1)
        var result: Int?
        repeat {
            result = cache.read(key: "ipad") { _ in 8 }
            if result == nil { Thread.sleep(forTimeInterval: 0.001) }
        } while result == nil && Date() < deadline
        XCTAssertEqual(result, 8)
        XCTAssertEqual(cache.read(key: "ipad") { _ in
            XCTFail("fresh cached data should not start a second read")
            return 99
        }, 8)
    }

    func testOldDeviceResultCannotLeakIntoReplacementDevice() {
        let cache = BackgroundSampleCache<String, Int>(minimumInterval: 30, label: "test.power.identity")
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        XCTAssertNil(cache.read(key: "old") { _ in
            started.signal()
            _ = release.wait(timeout: .now() + 3)
            return 8
        })
        XCTAssertEqual(started.wait(timeout: .now() + 1), .success)
        XCTAssertNil(cache.read(key: nil) { _ in 0 })
        XCTAssertNil(cache.read(key: "new") { _ in 56 })
        release.signal()
        let deadline = Date().addingTimeInterval(1)
        var result: Int?
        repeat {
            result = cache.read(key: "new") { _ in 56 }
            XCTAssertNotEqual(result, 8)
            if result == nil { Thread.sleep(forTimeInterval: 0.001) }
        } while result == nil && Date() < deadline
        XCTAssertEqual(result, 56)
    }

    func testUnplugAndReplugSameIdentityRejectsOldInFlightSample() {
        let cache = BackgroundSampleCache<String, Int>(minimumInterval: 30, label: "test.power.replug")
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        _ = cache.read(key: "ipad") { _ in
            started.signal()
            _ = release.wait(timeout: .now() + 3)
            return 8
        }
        XCTAssertEqual(started.wait(timeout: .now() + 1), .success)
        XCTAssertNil(cache.read(key: nil) { _ in 0 })
        XCTAssertNil(cache.read(key: "ipad") { _ in 56 })
        release.signal()
        let deadline = Date().addingTimeInterval(1)
        var result: Int?
        repeat {
            result = cache.read(key: "ipad") { _ in 56 }
            XCTAssertNotEqual(result, 8)
            if result == nil { Thread.sleep(forTimeInterval: 0.001) }
        } while result == nil && Date() < deadline
        XCTAssertEqual(result, 56)
    }
}
