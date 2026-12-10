import Foundation

@main struct ProtectionLifecycleChecks {
    enum TestFailure: Error { case cannotDiscard }
    static func main() throws {
        var passed = 0
        func check(_ label: String, _ condition: @autoclosure () -> Bool) {
            precondition(condition(), "FAIL: \(label)"); passed += 1
        }
        let now = ISO8601DateFormatter().date(from: "2026-11-01T05:59:59Z")!.addingTimeInterval(0.875)
        check("unsupported short focus lengths cannot become protection windows", [0, 5, 10, 14, 90].allSatisfy { ProtectionLifecycle.makeSession(minutes: $0, now: now) == nil })
        for minutes in ProtectionLifecycle.allowedMinutes {
            let window = ProtectionLifecycle.makeSession(minutes: minutes, now: now)!
            let bounds = ProtectionLifecycle.scheduleBounds(window)
            let components = ProtectionLifecycle.scheduleComponents(window)
            check("\(minutes)-minute windows begin preparing", window.phase == .preparing)
            check("\(minutes)-minute schedule exceeds platform minimum after fractional rounding", bounds.duration >= ProtectionLifecycle.minimumInterval)
            check("\(minutes)-minute absolute deadline is unchanged", window.endsAt == now.addingTimeInterval(Double(minutes * 60)))
            check("\(minutes)-minute components reconstruct absolute bounds", components.start.date == bounds.start && components.end.date == bounds.end)
            check("\(minutes)-minute components pin Gregorian UTC", components.start.calendar?.identifier == .gregorian && components.start.timeZone?.secondsFromGMT() == 0 && components.end.timeZone?.secondsFromGMT() == 0)
        }
        var window = ProtectionLifecycle.makeSession(minutes: 15, now: now)!
        let bounds = ProtectionLifecycle.scheduleBounds(window)
        check("an interrupted start is not recovered as active", ProtectionLifecycle.recovery(for: window, authorized: true, now: now, interval: bounds) == .interruptedStart)
        check("the matching pending record can commit after registration", ProtectionLifecycle.canActivate(window, record: window, now: now, interval: bounds))
        var other = window; other.id = UUID()
        check("another generation cannot commit the pending start", !ProtectionLifecycle.canActivate(window, record: other, now: now, interval: bounds))
        check("a cleared pending record cannot be resurrected", !ProtectionLifecycle.canActivate(window, record: nil, now: now, interval: bounds))
        window.phase = .active
        check("a matching committed window recovers", ProtectionLifecycle.recovery(for: window, authorized: true, now: now.addingTimeInterval(60), interval: bounds) == .active)
        check("the exact stored deadline expires without extending", ProtectionLifecycle.recovery(for: window, authorized: true, now: window.endsAt, interval: bounds) == .expired)
        check("revocation fails open", ProtectionLifecycle.recovery(for: window, authorized: false, now: now, interval: bounds) == .unauthorized)
        check("a lost schedule fails open", ProtectionLifecycle.recovery(for: window, authorized: true, now: now, interval: nil) == .missingSchedule)
        let movedEnd = DateInterval(start: bounds.start, end: bounds.end.addingTimeInterval(3600))
        check("a shifted schedule end cannot extend protection", ProtectionLifecycle.recovery(for: window, authorized: true, now: now, interval: movedEnd) == .changedSchedule)
        let futureStart = DateInterval(start: now.addingTimeInterval(1), end: bounds.end)
        check("an interval that has not begun is not reported as active", ProtectionLifecycle.recovery(for: window, authorized: true, now: now, interval: futureStart) == .changedSchedule)
        check("clock rollback before the start fails open", ProtectionLifecycle.recovery(for: window, authorized: true, now: now.addingTimeInterval(-1), interval: bounds) == .invalidWindow)
        var short = window; short.endsAt = short.startedAt.addingTimeInterval(300)
        check("a malformed short persisted window fails open", ProtectionLifecycle.recovery(for: short, authorized: true, now: now, interval: bounds) == .invalidWindow)

        let previousZone = NSTimeZone.default
        NSTimeZone.default = TimeZone(identifier: "Pacific/Auckland")!
        let afterTravel = ProtectionLifecycle.scheduleComponents(window)
        NSTimeZone.default = previousZone
        check("travel and DST do not move the absolute UTC end", afterTravel.end.date == bounds.end)
        for event in [ProtectionLifecycle.Callback.began, .ended] {
            check("a stale \(event) callback cannot clear a new window", !ProtectionLifecycle.shouldClearCallback(id: other.id, event: event, record: window, now: now))
            check("a callback after Stop cannot restore or clear another window", !ProtectionLifecycle.shouldClearCallback(id: window.id, event: event, record: nil, now: now))
        }
        check("a valid start callback does not change shields", !ProtectionLifecycle.shouldClearCallback(id: window.id, event: .began, record: window, now: now))
        check("a matching end callback clears its window even after early schedule stop", ProtectionLifecycle.shouldClearCallback(id: window.id, event: .ended, record: window, now: now))
        check("a delayed start callback clears its expired generation", ProtectionLifecycle.shouldClearCallback(id: window.id, event: .began, record: window, now: window.endsAt))

        var calls: [String] = []
        try ProtectionLifecycle.stopSafely(clear: { calls.append("clear") }, discard: { calls.append("discard") }, stopMonitoring: { calls.append("stop") })
        check("Stop clears immediately and invalidates before generating callbacks", calls == ["clear", "discard", "stop", "clear"])
        calls = []
        do {
            try ProtectionLifecycle.stopSafely(clear: { calls.append("clear") }, discard: { calls.append("discard"); throw TestFailure.cannotDiscard }, stopMonitoring: { calls.append("stop") })
            preconditionFailure("Stop must report a failed record cleanup")
        } catch TestFailure.cannotDiscard { }
        check("a damaged record cannot prevent Stop from clearing and stopping monitoring", calls == ["clear", "discard", "stop", "clear"])

        let encoded = try JSONEncoder().encode(window)
        var legacy = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        legacy.removeValue(forKey: "phase")
        let decoded = try JSONDecoder().decode(ProtectionSession.self, from: JSONSerialization.data(withJSONObject: legacy))
        check("legacy records remain decodable with schedule validation", decoded == window)
        check("legacy timed records have no goal task", decoded.taskID == nil)

        let taskID = UUID()
        var goal = ProtectionLifecycle.makeSession(minutes: ProtectionLifecycle.taskSafetyMinutes, now: now, taskID: taskID)!
        let goalBounds = ProtectionLifecycle.scheduleBounds(goal)
        check("task-first windows retain the chosen task ID", goal.taskID == taskID)
        check("task-first starts remain preparing until committed", goal.phase == .preparing)
        check("task-first safety end is exactly 24 hours after Start", goal.endsAt.timeIntervalSince(goal.startedAt) == 86400)
        check("a proper task-first window is valid", ProtectionLifecycle.validWindow(goal))
        check("task-first schedule meets Apple's minimum", goalBounds.duration >= ProtectionLifecycle.minimumInterval)
        check("task-first schedule stays below Apple's one-week maximum", goalBounds.duration < 7 * 86400)
        check("24-hour goal components preserve the absolute next-day deadline", ProtectionLifecycle.scheduleComponents(goal).end.date == goalBounds.end)
        check("a task-first pending record can commit against its schedule", ProtectionLifecycle.canActivate(goal, record: goal, now: now, interval: goalBounds))
        check("pending goals cannot release protection through task reconciliation", ProtectionLifecycle.taskGoal(for: goal, taskExists: true, taskDone: true, hasEvidence: true) == .notTaskMode)
        for minutes in [0, 5, 15, 30, 60, 1439, 1441, 10080] {
            check("task mode rejects an unsupported \(minutes)-minute safety cap", ProtectionLifecycle.makeSession(minutes: minutes, now: now, taskID: taskID) == nil)
        }
        check("timed mode cannot accidentally create a 24-hour lock", ProtectionLifecycle.makeSession(minutes: 1440, now: now) == nil)
        var mislabeled = goal; mislabeled.taskID = nil
        check("a 24-hour record without a task is invalid", !ProtectionLifecycle.validWindow(mislabeled))
        mislabeled = window; mislabeled.taskID = taskID
        check("a short timed record cannot masquerade as task-first", !ProtectionLifecycle.validWindow(mislabeled))
        goal.phase = .active
        check("committed task-first sessions recover before the safety end", ProtectionLifecycle.recovery(for: goal, authorized: true, now: now.addingTimeInterval(7200), interval: goalBounds) == .active)
        check("unfinished task-first protection expires at the exact safety cap", ProtectionLifecycle.recovery(for: goal, authorized: true, now: goal.endsAt, interval: goalBounds) == .expired)
        check("lost task-first schedules still fail open", ProtectionLifecycle.recovery(for: goal, authorized: true, now: now, interval: nil) == .missingSchedule)
        for done in [false, true] {
            for proof in [false, true] {
                let expected: ProtectionLifecycle.TaskGoal = done && proof ? .completed : .waiting
                check("task done=\(done), proof=\(proof) unlocks only when both hold", ProtectionLifecycle.taskGoal(for: goal, taskExists: true, taskDone: done, hasEvidence: proof) == expected)
            }
        }
        check("a missing task releases an impossible task goal", ProtectionLifecycle.taskGoal(for: goal, taskExists: false, taskDone: false, hasEvidence: false) == .missingTask)
        check("a stale receipt cannot unlock a task that is currently open", ProtectionLifecycle.taskGoal(for: goal, taskExists: true, taskDone: false, hasEvidence: true) == .waiting)
        check("a legacy done task without proof stays blocked", ProtectionLifecycle.taskGoal(for: goal, taskExists: true, taskDone: true, hasEvidence: false) == .waiting)
        check("completion evidence never releases timed mode", ProtectionLifecycle.taskGoal(for: window, taskExists: true, taskDone: true, hasEvidence: true) == .notTaskMode)
        check("no protection session means no completion-driven release", ProtectionLifecycle.taskGoal(for: nil, taskExists: true, taskDone: true, hasEvidence: true) == .notTaskMode)
        check("the goal activity callback clears at its safety end", ProtectionLifecycle.shouldClearCallback(id: goal.id, event: .ended, record: goal, now: goal.endsAt))
        check("a delayed timed callback cannot clear a new task-first generation", !ProtectionLifecycle.shouldClearCallback(id: window.id, event: .ended, record: goal, now: now))
        let goalRoundTrip = try JSONDecoder().decode(ProtectionSession.self, from: JSONEncoder().encode(goal))
        check("task-first records preserve goal identity through local persistence", goalRoundTrip == goal)
        let sameDeadlineOtherTask = ProtectionSession(id: goal.id, startedAt: goal.startedAt, endsAt: goal.endsAt, timeZoneID: goal.timeZoneID, phase: goal.phase, taskID: UUID())
        check("goal identity is part of session equality", sameDeadlineOtherTask != goal)
        let stopped = ProtectionLifecycle.taskGoal(for: goal, taskExists: true, taskDone: false, hasEvidence: false)
        check("focus-timer time alone cannot satisfy task completion", stopped == .waiting)
        var shortened = goal; shortened.endsAt = now.addingTimeInterval(86399)
        check("a shortened persisted task safety cap is rejected", !ProtectionLifecycle.validWindow(shortened))
        print("Protection lifecycle: \(passed) checks passed.")
    }
}
