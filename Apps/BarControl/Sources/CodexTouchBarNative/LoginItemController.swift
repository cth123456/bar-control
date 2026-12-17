import Foundation
import ServiceManagement

/// User-controlled native macOS login item. The first installed app launch
/// preserves the historic default (enabled); thereafter the stored preference
/// is authoritative and is reconciled against SMAppService.
enum LoginItemController {
    static let enabledKey = "launchAtLogin.enabled.v1"

    static var status: SMAppService.Status { SMAppService.mainApp.status }
    static var isEnabled: Bool { status == .enabled }
    static var requiresApproval: Bool { status == .requiresApproval }
    static var isRequested: Bool {
        requestedPreference(saved: UserDefaults.standard.object(forKey: enabledKey) as? Bool)
    }
    /// A pending registration is still an on request, with approval explained
    /// in the subtitle. Clicking it must allow cancellation before approval.
    static var switchIsOn: Bool { isEnabled || (requiresApproval && isRequested) }

    static func requestedPreference(saved: Bool?) -> Bool { saved ?? true }

    static var statusName: String {
        switch status {
        case .notRegistered: "notRegistered"
        case .enabled: "enabled"
        case .requiresApproval: "requiresApproval"
        case .notFound: "notFound"
        @unknown default: "unknown"
        }
    }

    static func setEnabled(_ enabled: Bool) throws {
        let service = SMAppService.mainApp
        if enabled {
            if service.status != .enabled && service.status != .requiresApproval {
                try service.register()
            }
        } else {
            if service.status != .notRegistered && service.status != .notFound {
                try service.unregister()
            }
        }
        UserDefaults.standard.set(enabled, forKey: enabledKey)
    }

    static func applySavedPreferenceOnLaunch() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let defaults = UserDefaults.standard
        if defaults.object(forKey: enabledKey) == nil {
            defaults.set(true, forKey: enabledKey)
        }
        let requested = defaults.bool(forKey: enabledKey)
        if requested && requiresApproval {
            AppLog.write("login item launch reconcile requires user approval")
            return
        }
        do {
            try setEnabled(requested)
            AppLog.write("login item launch reconcile requested=\(requested) status=\(statusName)")
        } catch {
            AppLog.write("login item launch reconcile failed requested=\(requested) error=\(error.localizedDescription)")
        }
    }

}
