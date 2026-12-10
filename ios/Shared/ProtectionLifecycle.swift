import Foundation

// No Screen Time framework dependency: the app, extension, and command-line checks
// use the same deadline, recovery, and callback decisions.
struct ProtectionSession: Codable, Equatable {
    enum Phase: String, Codable { case preparing, active }
    var id: UUID
    var startedAt: Date
    var endsAt: Date
    var timeZoneID: String
    var phase: Phase
    var taskID: UUID?

    init(id: UUID, startedAt: Date, endsAt: Date, timeZoneID: String, phase: Phase = .active, taskID: UUID? = nil) {
        self.id = id; self.startedAt = startedAt; self.endsAt = endsAt; self.timeZoneID = timeZoneID; self.phase = phase; self.taskID = taskID
    }
    private enum CodingKeys: String, CodingKey { case id, startedAt, endsAt, timeZoneID, phase, taskID }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        startedAt = try values.decode(Date.self, forKey: .startedAt)
        endsAt = try values.decode(Date.self, forKey: .endsAt)
        timeZoneID = try values.decode(String.self, forKey: .timeZoneID)
        // Earlier builds saved only fully intended windows, without a phase field.
        phase = try values.decodeIfPresent(Phase.self, forKey: .phase) ?? .active
        taskID = try values.decodeIfPresent(UUID.self, forKey: .taskID)
    }
}

enum ProtectionLifecycle {
    static let allowedMinutes = [15, 30, 60]
    static let minimumInterval: TimeInterval = 15 * 60
    static let taskSafetyMinutes = 24 * 60
    static let scheduleTolerance: TimeInterval = 1.1
    enum Recovery: Equatable { case idle, active, interruptedStart, expired, unauthorized, invalidWindow, missingSchedule, changedSchedule }
    enum Callback { case began, ended }
    enum TaskGoal: Equatable { case notTaskMode, waiting, completed, missingTask }

    static func makeSession(minutes: Int, now: Date = Date(), taskID: UUID? = nil) -> ProtectionSession? {
        guard (taskID == nil ? allowedMinutes.contains(minutes) : minutes == taskSafetyMinutes),
            now.timeIntervalSinceReferenceDate.isFinite else { return nil }
        return ProtectionSession(id: UUID(), startedAt: now, endsAt: now.addingTimeInterval(Double(minutes * 60)),
            timeZoneID: "GMT", phase: .preparing, taskID: taskID)
    }
    static func validWindow(_ window: ProtectionSession) -> Bool {
        guard window.startedAt.timeIntervalSinceReferenceDate.isFinite, window.endsAt.timeIntervalSinceReferenceDate.isFinite else { return false }
        let duration = window.endsAt.timeIntervalSince(window.startedAt)
        let choices = window.taskID == nil ? allowedMinutes : [taskSafetyMinutes]
        return choices.contains { abs(duration - Double($0 * 60)) < 0.01 }
    }
    static func scheduleBounds(_ window: ProtectionSession) -> DateInterval {
        // Round outward, never below Apple's fifteen-minute minimum. The stored
        // absolute deadline remains the source of truth for foreground expiry.
        DateInterval(start: Date(timeIntervalSinceReferenceDate: floor(window.startedAt.timeIntervalSinceReferenceDate) - 5),
            end: Date(timeIntervalSinceReferenceDate: ceil(window.endsAt.timeIntervalSinceReferenceDate)))
    }
    static func scheduleComponents(_ window: ProtectionSession) -> (start: DateComponents, end: DateComponents) {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let bounds = scheduleBounds(window)
        func components(_ date: Date) -> DateComponents {
            var value = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
            value.calendar = calendar; value.timeZone = calendar.timeZone
            return value
        }
        return (components(bounds.start), components(bounds.end))
    }
    static func recovery(for window: ProtectionSession?, authorized: Bool, now: Date, interval: DateInterval?) -> Recovery {
        guard let window else { return .idle }
        guard validWindow(window), now.timeIntervalSinceReferenceDate.isFinite, now >= window.startedAt else { return .invalidWindow }
        guard now < window.endsAt else { return .expired }
        guard authorized else { return .unauthorized }
        guard window.phase == .active else { return .interruptedStart }
        guard let interval else { return .missingSchedule }
        let expected = scheduleBounds(window)
        guard interval.duration >= minimumInterval, interval.start <= now, interval.end > now,
            abs(interval.start.timeIntervalSince(expected.start)) <= scheduleTolerance,
            abs(interval.end.timeIntervalSince(expected.end)) <= scheduleTolerance else { return .changedSchedule }
        return .active
    }
    static func canActivate(_ proposed: ProtectionSession, record: ProtectionSession?, now: Date, interval: DateInterval?) -> Bool {
        guard record == proposed, proposed.phase == .preparing else { return false }
        var active = proposed; active.phase = .active
        return recovery(for: active, authorized: true, now: now, interval: interval) == .active
    }
    static func shouldClearCallback(id: UUID, event: Callback, record: ProtectionSession?, now: Date) -> Bool {
        guard let record, record.id == id else { return false }
        // Stop-monitoring can deliver End before the requested deadline. If it
        // belongs to this exact window, its expiry schedule is no longer reliable.
        if case .ended = event { return true }
        return !validWindow(record) || now < record.startedAt || now >= record.endsAt
    }
    static func taskGoal(for window: ProtectionSession?, taskExists: Bool, taskDone: Bool, hasEvidence: Bool) -> TaskGoal {
        guard let window, window.phase == .active, window.taskID != nil else { return .notTaskMode }
        guard taskExists else { return .missingTask }
        return taskDone && hasEvidence ? .completed : .waiting
    }
    static func stopSafely(clear: () -> Void, discard: () throws -> Void, stopMonitoring: () -> Void) throws {
        clear() // The escape must work even if the file or its lock is damaged.
        defer { stopMonitoring(); clear() }
        try discard() // Invalidate before Stop generates an End callback.
    }
}
