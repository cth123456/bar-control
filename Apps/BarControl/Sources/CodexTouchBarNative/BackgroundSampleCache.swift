import Foundation

/// A slow optional sampler must never hold up the live power diagram. Only
/// one worker is admitted, even if a framework call fails to return. Identity
/// changes discard cached data and in-flight results from the old device.
final class BackgroundSampleCache<Key: Equatable & Sendable, Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private let queue: DispatchQueue
    private let minimumInterval: TimeInterval
    private var key: Key?
    private var value: Value?
    private var completedAt = Date.distantPast
    private var generation: UInt64 = 0
    private var running = false

    init(minimumInterval: TimeInterval, label: String) {
        self.minimumInterval = minimumInterval
        queue = DispatchQueue(label: label, qos: .utility)
    }

    func read(key requestedKey: Key?, load: @escaping @Sendable (Key) -> Value) -> Value? {
        lock.lock()
        if key != requestedKey {
            key = requestedKey
            value = nil
            completedAt = .distantPast
            generation &+= 1
        }
        let cached = value
        guard let requestedKey, !running,
              Date().timeIntervalSince(completedAt) >= minimumInterval else {
            lock.unlock()
            return cached
        }
        running = true
        let expectedGeneration = generation
        lock.unlock()

        queue.async { [self] in
            let next = load(requestedKey)
            lock.lock()
            if generation == expectedGeneration {
                value = next
                completedAt = Date()
            }
            running = false
            lock.unlock()
        }
        return cached
    }
}
