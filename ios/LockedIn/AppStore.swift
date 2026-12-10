import Foundation
import Combine
import UserNotifications
import ImageIO

@MainActor final class AppStore: ObservableObject {
    static let maxBackupBytes = 50_000_000
    @Published private(set) var state = AppState()
    @Published var error: String?
    @Published private(set) var loadBlocked = false
    @Published private(set) var dataGeneration = UUID()
    private let directory: URL
    private var focusClock: FocusDeadlineClock?
    private var file: URL { directory.appendingPathComponent("state.json") }
    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("LockedIn", isDirectory: true)
        do {
            try prepareDirectory()
            if FileManager.default.fileExists(atPath: file.path) {
                let loaded = try JSONDecoder().decode(AppState.self, from: Data(contentsOf: file))
                try Self.validate(loaded); state = loaded
            }
        } catch { loadBlocked = true; self.error = "Your saved data could not be opened. It has not been replaced. Try reopening the app, or export the saved file in Settings before resetting." }
        reconcileFocusExpiry()
    }
    private func prepareDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        var url = directory; var values = URLResourceValues(); values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }
    @discardableResult func update(_ change: (inout AppState) -> Void) -> Bool {
        guard !loadBlocked else { error = "Saved data is unavailable. Use Settings to recover or reset it."; return false }
        var next = state; change(&next)
        do {
            try Self.validate(next); try save(next); state = next; return true
        } catch { self.error = "This change could not be saved. Your previous data is still available. \(error.localizedDescription)"; return false }
    }
    private func save(_ value: AppState) throws {
        try prepareDirectory()
        let data = try JSONEncoder().encode(value)
        guard data.count <= Self.maxBackupBytes else { throw CocoaError(.fileWriteOutOfSpace) }
        try data.write(to: file, options: [.atomic, .completeFileProtection])
        var url = file; var values = URLResourceValues(); values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }
    static func validate(_ value: AppState) throws {
        try value.validate()
        for image in value.tasks.flatMap(\.receipts).compactMap(\.screenshotJPEG) {
            guard let source = CGImageSourceCreateWithData(image as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                  CGImageSourceGetCount(source) == 1,
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
                  width > 0, height > 0, width <= 1600, height <= 1600 else { throw CocoaError(.coderInvalidValue) }
        }
    }
    var selectedTask: PlanTask? { state.tasks.first { $0.id == state.selectedTask && !$0.done } }
    var focusRemaining: Double {
        guard let run = state.active else { return 0 }
        if run.deadline == nil { return run.remaining }
        if focusClock?.matches(run) != true { focusClock = FocusDeadlineClock(run: run) }
        return focusClock?.remaining(for: run) ?? run.remaining
    }
    func start(title: String, action: String, minutes: Int, context: String, taskID: UUID? = nil, quickStart: Bool = false) {
        guard state.active == nil else { return }
        guard FamilyPreferences.shared.allowsFocus(minutes: minutes) else { error = FamilyPreferences.shared.restrictionMessage; return }
        let run = FocusRun(taskID: taskID, title: title, nextAction: action, minutes: minutes, context: context, deadline: Date().addingTimeInterval(Double(minutes * 60)), pausedSeconds: Double(minutes * 60), isQuickStart: quickStart)
        if update({ $0.active = run }) { Notifications.scheduleFocus(run, preferences: state.wellbeing, remaining: focusRemaining) }
    }
    func pauseOrResume() {
        guard var run = state.active else { return }
        if run.hasEnded(at: Date()) || focusRemaining <= 0 { reconcileFocusExpiry(); return }
        if run.isPaused { run.resume(at: Date()) }
        else { run.pausedSeconds = focusRemaining; run.deadline = nil }
        if update({ $0.active = run }) { focusClock = nil; Notifications.cancelFocus(); if !run.isPaused { Notifications.scheduleFocus(run, preferences: state.wellbeing, remaining: focusRemaining) } }
    }
    func reconcileFocusExpiry(expectedID: UUID? = nil, at now: Date = Date()) {
        guard !loadBlocked, var run = state.active, expectedID == nil || expectedID == run.id else { return }
        let end = focusRemaining <= 0 ? max(now, run.deadline ?? now) : now
        guard run.expire(at: end) else { return }
        if update({ $0.active = run }) { Notifications.cancelFocus() }
    }
    @discardableResult func finish(outcome: String, feedback: Feedback, expectedID: UUID? = nil, markTaskDone: Bool = false, receipt: CompletionReceipt? = nil) -> Bool {
        guard let run = state.active, expectedID == nil || expectedID == run.id else { return false }
        if markTaskDone, let id = run.taskID, state.tasks.first(where: { $0.id == id })?.done != false {
            error = "This task changed. Save the session check-in without marking the task complete, then review it in your plan."; return false
        }
        if update({ state in
            state.sessions.append(Session(task: run.title, minutes: run.minutes, outcome: outcome, restarts: run.restarts))
            state.sessions = Array(state.sessions.suffix(5000))
            if !run.isQuickStart {
                state.ratings.append(Rating(context: run.context, minutes: run.minutes, feedback: feedback))
                state.ratings = Array(state.ratings.suffix(300))
            }
            if markTaskDone {
                let id: UUID
                if let linked = run.taskID { id = linked }
                else { let task = PlanTask(title: run.title); state.tasks.append(task); id = task.id }
                state.completeTask(id, receipt: receipt ?? CompletionReceipt())
            }
            state.active = nil
        }) { focusClock = nil; Notifications.cancelFocus(); refreshReminders(); return true }
        return false
    }
    @discardableResult func completeTask(_ id: UUID, receipt: CompletionReceipt, expectedGeneration: UUID) -> Bool {
        guard expectedGeneration == dataGeneration, state.tasks.first(where: { $0.id == id })?.done == false else { error = "This task changed. Reopen its completion form from your plan."; return false }
        let saved = update { $0.completeTask(id, receipt: receipt) }
        if saved { refreshReminders() }; return saved
    }
    @discardableResult func reopenTask(_ id: UUID) -> Bool {
        guard state.tasks.first(where: { $0.id == id })?.done == true else { return false }
        let saved = update { $0.reopenTask(id) }
        if saved { refreshReminders() }; return saved
    }
    @discardableResult func saveReceipt(_ receipt: CompletionReceipt, taskID: UUID, expectedGeneration: UUID) -> Bool {
        guard expectedGeneration == dataGeneration, let task = state.tasks.first(where: { $0.id == taskID }), task.done,
              receipt.reopenedAt == nil else { error = "This task changed. Open its current completion record again."; return false }
        if let previous = task.receipts.first(where: { $0.id == receipt.id }),
           previous.reopenedAt != nil || previous.completedAt != receipt.completedAt {
            error = "This completion record changed. Open the current record again."; return false
        }
        return update { state in
            guard let index = state.tasks.firstIndex(where: { $0.id == taskID }) else { return }
            var receipts = state.tasks[index].receipts
            if let existing = receipts.firstIndex(where: { $0.id == receipt.id }) { receipts[existing] = receipt }
            else { receipts.append(receipt) }
            state.tasks[index].completionReceipts = receipts
        }
    }
    func abandon() { if update({ $0.active = nil }) { focusClock = nil; Notifications.cancelFocus() } }
    func refreshReminders() { Notifications.syncTasks(state.tasks, preferences: state.wellbeing); Notifications.syncEncouragement(state.wellbeing) }
    func refreshFocusNotification() {
        Notifications.cancelFocus()
        if let run = state.active, !run.isPaused { Notifications.scheduleFocus(run, preferences: state.wellbeing, remaining: focusRemaining) }
    }
    @discardableResult func saveJournal(_ entry: JournalEntry) -> Bool {
        update { state in
            if let index = state.journal.firstIndex(where: { $0.id == entry.id }) { state.journal[index] = entry }
            else { state.journal.append(entry) }
        }
    }
    func reset() {
        do { try save(AppState()); state = AppState(); dataGeneration = UUID(); loadBlocked = false; error = nil; Notifications.clear() }
        catch { self.error = "Data could not be reset. \(error.localizedDescription)" }
    }
    func export(includeProfile: Bool, includeJournal: Bool = false, includeReceipts: Bool = false) throws -> Data {
        if loadBlocked { return try Data(contentsOf: file) }
        let copy = state.exportable(includeProfile: includeProfile, includeJournal: includeJournal, includeReceipts: includeReceipts)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(copy)
        guard data.count <= Self.maxBackupBytes else { throw CocoaError(.fileWriteOutOfSpace) }
        return data
    }
    func importData(_ data: Data) throws {
        guard data.count <= Self.maxBackupBytes else { throw CocoaError(.fileReadTooLarge) }
        var imported = try JSONDecoder().decode(AppState.self, from: data)
        try Self.validate(imported); imported.active = nil
        imported.wellbeing.dailyEncouragement = false
        try save(imported); state = imported; dataGeneration = UUID(); loadBlocked = false; Notifications.clear(); refreshReminders()
    }
}

@MainActor enum Notifications {
    static let center = UNUserNotificationCenter.current()
    private static var taskRevision = 0
    static func enable() async throws -> Bool { try await center.requestAuthorization(options: [.alert, .sound]) }
    static func cancelFocus() { center.removePendingNotificationRequests(withIdentifiers: ["focus"]); center.removeDeliveredNotifications(withIdentifiers: ["focus"]) }
    static func clear() { taskRevision += 1; center.removeAllPendingNotificationRequests(); center.removeAllDeliveredNotifications() }
    static func syncEncouragement(_ preferences: WellbeingPreferences) {
        let identifiers = (1...7).map { "encouragement-\($0)" }
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        guard preferences.dailyEncouragement else { center.removeDeliveredNotifications(withIdentifiers: identifiers); return }
        for weekday in 1...7 {
            let content = UNMutableNotificationContent()
            content.title = "A little encouragement"
            content.body = preferences.tone.quotes[weekday - 1]
            content.interruptionLevel = .passive
            var date = DateComponents(); date.weekday = weekday; date.hour = preferences.reminderHour; date.minute = preferences.reminderMinute
            center.add(UNNotificationRequest(identifier: identifiers[weekday - 1], content: content, trigger: UNCalendarNotificationTrigger(dateMatching: date, repeats: true)))
        }
    }
    static func scheduleFocus(_ run: FocusRun, preferences: WellbeingPreferences, remaining: TimeInterval? = nil) {
        guard preferences.focusNotifications else { return }
        guard let deadline = run.deadline else { return }
        let seconds = remaining ?? deadline.timeIntervalSinceNow
        guard seconds > 1 else { return }
        let content = UNMutableNotificationContent(); content.title = "A moment to check in"; content.body = "Your focus session is ready for a check-in. You can keep going."
        if preferences.notificationSounds { content.sound = .default }
        center.add(UNNotificationRequest(identifier: "focus", content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)))
    }
    static func syncTasks(_ tasks: [PlanTask], preferences: WellbeingPreferences) {
        taskRevision += 1
        let revision = taskRevision
        Task { @MainActor in
            let requests = await center.pendingNotificationRequests()
            guard revision == taskRevision else { return }
            center.removePendingNotificationRequests(withIdentifiers: requests.filter { $0.identifier.hasPrefix("task-") }.map(\.identifier))
            guard preferences.taskNotifications else {
                let delivered = await center.deliveredNotifications()
                guard revision == taskRevision else { return }
                center.removeDeliveredNotifications(withIdentifiers: delivered.filter { $0.request.identifier.hasPrefix("task-") }.map { $0.request.identifier })
                return
            }
            for task in tasks.filter({ !$0.done && ($0.reminder ?? .distantPast) > Date() }).sorted(by: { $0.reminder! < $1.reminder! }).prefix(55) {
                let content = UNMutableNotificationContent(); content.title = "A gentle reminder"; content.body = "You saved a reminder in LOCKED IN. Open your plan when you are ready."
                if preferences.notificationSounds { content.sound = .default }
                center.add(UNNotificationRequest(identifier: "task-\(task.id)", content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, task.reminder!.timeIntervalSinceNow), repeats: false)), withCompletionHandler: nil)
            }
        }
    }
}
