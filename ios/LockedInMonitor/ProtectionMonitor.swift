import DeviceActivity
import Foundation

final class ProtectionMonitor: DeviceActivityMonitor {
    override func intervalDidEnd(for activity: DeviceActivityName) {
        super.intervalDidEnd(for: activity)
        reconcile(activity, event: .ended)
    }

    override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
        reconcile(activity, event: .began)
    }

    private func reconcile(_ activity: DeviceActivityName, event: ProtectionLifecycle.Callback) {
        guard activity.rawValue.hasPrefix(ProtectionState.activityPrefix),
            let id = UUID(uuidString: String(activity.rawValue.dropFirst(ProtectionState.activityPrefix.count))) else { return }
        // Callbacks only remove a matching generation; they never apply shields.
        do {
            try ProtectionState.withSession { record in
                guard ProtectionLifecycle.shouldClearCallback(id: id, event: event, record: record, now: Date()) else { return }
                ProtectionState.clearShields(); record = nil
            }
        } catch {
            // A stale callback with an unreadable or busy record cannot prove it
            // owns the current shields. App foreground recovery/Stop clears them.
        }
    }
}
