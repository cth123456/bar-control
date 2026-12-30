import Foundation
import PowerTelemetrySupport

/// MobileDevice sessions are serialized and sampled at most once per 30 seconds.
/// Connection/session calls can block well beyond their run-loop timeout; they
/// run off the metrics path and return only a same-device cached percentage.
/// A disconnected/replaced iPad immediately invalidates the cached percentage.
final class ExternalBatterySampler: @unchecked Sendable {
    static let shared = ExternalBatterySampler()
    private let cache = BackgroundSampleCache<String, Int?>(
        minimumInterval: 30, label: "local.codex.BarControl.external-battery"
    )

    func read(devices: [USBDeviceDescriptor]) -> Int? {
        let candidates = devices.filter { $0.name.lowercased().contains("ipad") }
        // Multiple iPads have no single safe battery target for the automatic rule.
        let target = candidates.count == 1 ? candidates.first?.serial : nil
        return cache.read(key: target.flatMap { $0.isEmpty ? nil : $0 }) { serial in
            let raw = serial.withCString { bcpt_read_external_battery($0) }
            return (0...100).contains(raw) ? Int(raw) : nil
        } ?? nil
    }
}
