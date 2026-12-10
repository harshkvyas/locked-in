import Foundation
import Combine
import FamilyControls
import ManagedSettings
import DeviceActivity

@MainActor final class ScreenTimeController: ObservableObject {
    @Published private(set) var authorization = AuthorizationCenter.shared.authorizationStatus
    @Published private(set) var selection = FamilyActivitySelection()
    @Published private(set) var session: ProtectionSession?
    @Published private(set) var requesting = false
    @Published private(set) var storageReady = false
    @Published private(set) var recoveryStatus: String?
    @Published var message: String?
    private var observation: AnyCancellable?
    private var cleanupNeeded = false
    private let center = DeviceActivityCenter()
    private let selectionURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("LockedInProtection", isDirectory: true).appendingPathComponent("selection.json")

    var authorized: Bool { authorization == .approved }
    var hasSelection: Bool { !selection.applicationTokens.isEmpty || !selection.categoryTokens.isEmpty || !selection.webDomainTokens.isEmpty }
    var selectionSummary: String {
        let apps = selection.applicationTokens.count
        let sites = selection.webDomainTokens.count
        let categories = selection.categoryTokens.count
        return "\(apps) \(apps == 1 ? "app" : "apps"), \(sites) \(sites == 1 ? "website" : "websites"), \(categories) \(categories == 1 ? "category" : "categories")"
    }

    init() {
        do {
            if FileManager.default.fileExists(atPath: selectionURL.path) {
                let data = try Data(contentsOf: selectionURL)
                guard data.count <= 1_000_000 else { throw ProtectionState.Failure.unreadable }
                selection = try JSONDecoder().decode(FamilyActivitySelection.self, from: data)
            }
        } catch { message = "Your saved app choices could not be opened. Choose them again before starting protection." }
        observation = AuthorizationCenter.shared.$authorizationStatus
            .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refresh() }
        refresh()
    }

    func requestAccess() async {
        guard !requesting else { return }
        requesting = true
        defer { requesting = false }
        do { try await AuthorizationCenter.shared.requestAuthorization(for: .individual); refresh() }
        catch { refresh(); message = "Screen Time access was not enabled. Planning, focus, and journaling still work. You can try again or review access in iOS Settings." }
    }

    func saveSelection(_ value: FamilyActivitySelection, parentAuthorization: FamilyEditAuthorization? = nil) {
        guard authorized, session == nil else { message = "Stop protection before changing the apps it blocks."; return }
        guard value.webDomainTokens.count <= 50 else { message = "Choose no more than 50 websites for one protection window."; return }
        guard FamilyPreferences.shared.authorizeSelectionEdit(parentAuthorization) else { message = FamilyPreferences.shared.notice ?? "Enter the local parent PIN before changing blocked apps."; return }
        do {
            let directory = selectionURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
            var url = directory; var excluded = URLResourceValues(); excluded.isExcludedFromBackup = true; try url.setResourceValues(excluded)
            let data = try JSONEncoder().encode(value)
            guard data.count <= 1_000_000 else { throw CocoaError(.fileWriteOutOfSpace) }
            try data.write(to: selectionURL, options: [.atomic, .completeFileProtection])
            selection = value
        } catch { message = "App choices could not be saved. Your previous choices are unchanged." }
    }

    func start(minutes: Int, taskID: UUID? = nil) {
        refresh()
        guard FamilyPreferences.shared.allowsProtection(minutes: minutes, taskFirst: taskID != nil) else { message = FamilyPreferences.shared.restrictionMessage; return }
        guard authorized, storageReady, hasSelection, session == nil,
            let window = ProtectionLifecycle.makeSession(minutes: minutes, taskID: taskID) else { return }
        let components = ProtectionLifecycle.scheduleComponents(window)
        let schedule = DeviceActivitySchedule(intervalStart: components.start, intervalEnd: components.end, repeats: false)
        do {
            // Registering an ongoing interval can immediately invoke the extension.
            // Persist its generation first, but do not claim that shields are active.
            try ProtectionState.withSession { record in
                guard record == nil else { throw ProtectionState.Failure.changedWindow }
                record = window
            }
            try center.startMonitoring(window.activity, during: schedule)
            session = try ProtectionState.withSession { record in
                guard center.activities.contains(window.activity),
                    ProtectionLifecycle.canActivate(window, record: record, now: Date(), interval: center.schedule(for: window.activity)?.nextInterval)
                    else { throw ProtectionState.Failure.changedWindow }
                // Applying before the active commit makes an interrupted start
                // recover as preparing, so relaunch clears any partial block.
                applyShields()
                var active = window; active.phase = .active; record = active
                return active
            }
            recoveryStatus = nil
        } catch {
            stop()
            message = "Protection could not start. This app's blocks were cleared. Check Screen Time access and try again. \(error.localizedDescription)"
        }
    }

    func reconcileTaskGoal(tasks: [PlanTask]) {
        guard let current = session, let taskID = current.taskID else { return }
        let task = tasks.first { $0.id == taskID }
        let receipt = task?.receipts.last { $0.reopenedAt == nil }
        let result = ProtectionLifecycle.taskGoal(for: current, taskExists: task != nil,
            taskDone: task?.done == true, hasEvidence: receipt?.hasEvidence == true)
        guard result == .completed || result == .missingTask else { return }
        let reason = result == .completed
            ? "Task completed with a self-reported completion receipt. This app's blocks have been cleared."
            : "The protected task is no longer available. This app's blocks have been cleared."
        var cleared = false
        do {
            try ProtectionState.withSession { record in
                // A completion event for an older task/session must not release a
                // newer block. The extension shares only the ID, never the proof.
                guard record?.id == current.id, record?.taskID == taskID else { return }
                ProtectionState.clearShields(); record = nil; cleared = true
            }
            if cleared {
                center.stopMonitoring([current.activity])
                if session?.id == current.id { session = nil }
                recoveryStatus = reason
                if result == .missingTask { message = reason }
            } else { refresh() }
        } catch {
            if cleared {
                // Generation was verified before clearing, but persisting the
                // removal failed. Never restore this completed window in memory.
                center.stopMonitoring([current.activity]); session = nil
                cleanupNeeded = true; storageReady = false
                recoveryStatus = reason + " Saved-window cleanup still needs attention."
            } else {
                message = "The protected task changed, but its saved protection window could not be verified. Tap Stop protection to clear this app's blocks."
            }
        }
    }

    func refresh() {
        authorization = AuthorizationCenter.shared.authorizationStatus
        if cleanupNeeded {
            // A failed Stop must not be reinterpreted as permission to restore its
            // old window. Retry cleanup before considering another Start.
            ProtectionState.clearShields(); ProtectionState.stopMonitoring(); session = nil
            do { try ProtectionState.discardRecord(); cleanupNeeded = false; storageReady = true }
            catch { storageReady = false }
            return
        }
        var shouldStopMonitoring = false
        var recovery: ProtectionLifecycle.Recovery = .idle
        do {
            session = try ProtectionState.withSession { record in
                let interval = record.flatMap { current in
                    center.activities.contains(current.activity) ? center.schedule(for: current.activity)?.nextInterval : nil
                }
                recovery = ProtectionLifecycle.recovery(for: record, authorized: authorized, now: Date(), interval: interval)
                if recovery == .active && !hasSelection { recovery = .invalidWindow }
                if recovery == .active {
                    // Restore only an already committed, authorized window whose
                    // original absolute deadline and registration still match.
                    applyShields()
                    return record
                }
                ProtectionState.clearShields(); shouldStopMonitoring = true; record = nil; return nil
            }
            // Stop outside the file lock: monitor callbacks may also need that lock.
            if shouldStopMonitoring { ProtectionState.stopMonitoring() }
            storageReady = true
            switch recovery {
            case .active: recoveryStatus = nil
            case .idle: break
            case .expired: recoveryStatus = "Protection ended. This app's blocks have been cleared."
            case .interruptedStart: recoveryStatus = "A previous start did not finish. Its blocks were cleared; you can start a new window."
            case .unauthorized: recoveryStatus = "Screen Time access is off. This app's blocks have been cleared."
            case .invalidWindow, .missingSchedule, .changedSchedule:
                recoveryStatus = "Protection could not be verified after an interruption. Its blocks were cleared. Choose a new window to start again."
            }
        } catch {
            ProtectionState.clearShields(); ProtectionState.stopMonitoring()
            session = nil; storageReady = false
            recoveryStatus = "Protection could not be verified. This app's blocks were cleared. Use Clear this app's blocks to retry recovery."
        }
    }

    @discardableResult func stop() -> Bool {
        cleanupNeeded = true; session = nil
        do {
            try ProtectionLifecycle.stopSafely(clear: ProtectionState.clearShields,
                discard: ProtectionState.discardRecord, stopMonitoring: ProtectionState.stopMonitoring)
            cleanupNeeded = false; storageReady = true
            recoveryStatus = "This app's blocks have been cleared. Other Screen Time restrictions may still apply."
            return true
        } catch {
            storageReady = false
            recoveryStatus = "This app's blocks were cleared, but recovery still needs attention. Clear this app's blocks to retry."
            message = "The block was cleared, but its saved window could not be removed. \(error.localizedDescription)"
            return false
        }
    }

    private func applyShields() {
        let shields = ManagedSettingsStore(named: ProtectionState.storeName)
        shields.shield.applications = selection.applicationTokens.isEmpty ? nil : selection.applicationTokens
        shields.shield.webDomains = selection.webDomainTokens.isEmpty ? nil : selection.webDomainTokens
        shields.shield.applicationCategories = selection.categoryTokens.isEmpty ? nil : .specific(selection.categoryTokens)
        shields.shield.webDomainCategories = selection.categoryTokens.isEmpty ? nil : .specific(selection.categoryTokens)
    }

    @discardableResult func deleteChoices() -> Bool {
        let stopped = stop()
        do {
            if FileManager.default.fileExists(atPath: selectionURL.path) { try FileManager.default.removeItem(at: selectionURL) }
            selection = FamilyActivitySelection()
            // Lack of a configured group cannot leave a record in this app's container.
            return stopped || FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: ProtectionState.groupID) == nil
        } catch { message = "Saved app choices could not be deleted. Please try again."; return false }
    }
}
