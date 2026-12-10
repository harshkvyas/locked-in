import Foundation

// Run with: swiftc ios/LockedIn/Models.swift ios/Checks/FocusCompletionChecks.swift -o /tmp/locked-in-focus-completion-checks && /tmp/locked-in-focus-completion-checks
// These checks use the real portable model. They do not decode images or exercise PhotosPicker/UI.
@main struct FocusCompletionChecks {
    static func main() throws {
        var count = 0
        func check(_ condition: @autoclosure () -> Bool, _ name: String) {
            precondition(condition(), name); count += 1
        }
        func rejects(_ state: AppState) -> Bool {
            do { try state.validate(); return false } catch { return true }
        }
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        encoder.outputFormatting = [.sortedKeys]
        let now = Date(timeIntervalSince1970: 1_000)
        let end = now.addingTimeInterval(600)
        let task = PlanTask(title: "Submit a fictional assignment", steps: [Step(text: "Check the final page")])
        var run = FocusRun(taskID: task.id, title: task.title, nextAction: task.nextAction, minutes: 10, context: "medium:steady", deadline: end, pausedSeconds: 600)

        check(run.remaining(at: now.addingTimeInterval(-3_600)) == 600, "clock rollback cannot exceed planned duration")
        check(run.remaining(at: end.addingTimeInterval(1)) == 0, "late observation stays at zero")
        check(!run.expire(at: end.addingTimeInterval(-1)), "a running session cannot expire early")
        check(run.deadline == end && run.endedAt == nil, "early expiry attempt leaves run intact")
        run.pause(at: now.addingTimeInterval(60))
        check(run.isPaused && run.remaining(at: end.addingTimeInterval(10_000)) == 540, "paused time does not decay")
        check(!run.expire(at: end.addingTimeInterval(10_000)) && run.endedAt == nil, "paused sessions never auto-expire")
        run.resume(at: now.addingTimeInterval(120))
        let resumedEnd = now.addingTimeInterval(660)
        check(!run.isPaused && run.deadline == resumedEnd, "resume schedules only remaining time")
        check(run.expire(at: resumedEnd.addingTimeInterval(300)), "late observation latches expiry")
        check(run.endedAt == resumedEnd && run.deadline == nil && run.pausedSeconds == 0, "expiry records original deadline and clears remaining time")
        check(!run.isPaused && run.hasEnded(at: now.addingTimeInterval(-100)), "latched expiry survives later clock rollback")
        check(!run.expire(at: resumedEnd.addingTimeInterval(1_000)), "expiry is idempotent")
        check(run.endedAt == resumedEnd, "repeat expiry preserves the original end")
        run.resume(at: resumedEnd.addingTimeInterval(2_000))
        run.pause(at: now)
        check(run.deadline == nil && run.endedAt == resumedEnd && run.remaining(at: now) == 0, "pause or late resume cannot revive an ended session")

        var maximum = FocusRun(title: "Maximum session", nextAction: "Begin", minutes: 120, context: "medium:steady", deadline: now.addingTimeInterval(7_200), pausedSeconds: 7_200)
        maximum.pause(at: now.addingTimeInterval(-7_200))
        var maximumState = AppState(); maximumState.active = maximum
        check(maximum.pausedSeconds == 7_200 && !rejects(maximumState), "clock rollback still permits saving a maximum-length pause")
        var pauseAtDeadline = FocusRun(title: "Deadline boundary", nextAction: "Begin", minutes: 10, context: "medium:steady", deadline: end, pausedSeconds: 600)
        pauseAtDeadline.pause(at: end)
        check(pauseAtDeadline.endedAt == end && !pauseAtDeadline.isPaused, "pausing at the deadline ends rather than freezes a zero timer")

        var oldRunJSON = try JSONSerialization.jsonObject(with: encoder.encode(maximum)) as! [String: Any]
        oldRunJSON.removeValue(forKey: "id"); oldRunJSON.removeValue(forKey: "endedAt"); oldRunJSON.removeValue(forKey: "isQuickStart")
        let oldRun = try decoder.decode(FocusRun.self, from: JSONSerialization.data(withJSONObject: oldRunJSON))
        check(oldRun.title == maximum.title && oldRun.pausedSeconds == maximum.pausedSeconds && oldRun.endedAt == nil, "legacy focus run without new keys preserves its work and time")
        check(!oldRun.isQuickStart, "legacy sessions remain standard focus sessions")
        let persistedOldRun = try decoder.decode(FocusRun.self, from: encoder.encode(oldRun))
        check(persistedOldRun.id == oldRun.id, "generated legacy run identity survives the next persistence")
        let persistedEndedRun = try decoder.decode(FocusRun.self, from: encoder.encode(run))
        check(persistedEndedRun.id == run.id && persistedEndedRun.endedAt == resumedEnd && persistedEndedRun.remaining(at: now) == 0, "ended session and identity survive persistence")

        let quickStart = FocusRun(taskID: task.id, title: task.title, nextAction: task.nextAction,
                                  minutes: FocusRun.quickStartMinutes, context: "medium:steady",
                                  deadline: now.addingTimeInterval(60), pausedSeconds: 60, isQuickStart: true)
        let restoredQuickStart = try decoder.decode(FocusRun.self, from: encoder.encode(quickStart))
        check(restoredQuickStart.isQuickStart && restoredQuickStart.taskID == task.id && restoredQuickStart.nextAction == task.nextAction,
              "quick start restores its identity, task, and first step")
        check(restoredQuickStart.remaining(at: now) == 60 && restoredQuickStart.hasEnded(at: now.addingTimeInterval(60)),
              "quick start gives one minute and expires on time")
        var quickStartState = AppState(); quickStartState.active = restoredQuickStart
        check(!rejects(quickStartState), "one-minute quick starts validate")
        quickStartState.active?.minutes = 5
        check(rejects(quickStartState), "invalid quick-start duration is rejected")

        let liveRun = FocusRun(title: "Continuous countdown", nextAction: "Begin", minutes: 10, context: "medium:steady", deadline: end, pausedSeconds: 600)
        let continuousStart = ContinuousClock.Instant.now
        let deadlineClock = FocusDeadlineClock(run: liveRun, wallNow: now, continuousNow: continuousStart)!
        check(deadlineClock.remaining(for: liveRun, wallNow: now.addingTimeInterval(-3_600), continuousNow: continuousStart.advanced(by: .seconds(300))) == 300, "wall clock rollback cannot extend a live continuous countdown")
        check(deadlineClock.remaining(for: liveRun, wallNow: now.addingTimeInterval(-3_600), continuousNow: continuousStart.advanced(by: .seconds(601))) == 0, "continuous time beyond the deadline reaches zero after suspension")
        var replacementRun = liveRun; replacementRun.id = UUID()
        check(!deadlineClock.matches(replacementRun) && deadlineClock.remaining(for: replacementRun, wallNow: now, continuousNow: continuousStart.advanced(by: .seconds(900))) == 600, "an old continuous clock cannot expire a different run generation")
        var rescheduledRun = liveRun; rescheduledRun.deadline = end.addingTimeInterval(60)
        check(!deadlineClock.matches(rescheduledRun), "rescheduling invalidates the old continuous reference")
        check(FocusDeadlineClock(run: maximum, wallNow: now, continuousNow: continuousStart) == nil && FocusDeadlineClock(run: run, wallNow: now, continuousNow: continuousStart) == nil, "paused and ended runs do not create continuous deadlines")

        var state = AppState(); state.tasks = [task]; state.selectedTask = task.id; state.active = run
        state.sessions.append(Session(task: task.title, minutes: 10, outcome: "Finished", ended: resumedEnd, restarts: 0))
        check(!state.tasks[0].done && state.tasks[0].receipts.isEmpty, "timer expiry and a Finished session record do not complete a task or manufacture evidence")
        var receipt = CompletionReceipt(completedAt: resumedEnd, note: "Submitted the final draft.", evidenceURL: "https://example.com/submission/123")
        check(receipt.verification == .selfReported && receipt.hasEvidence, "completion evidence remains explicitly self-reported")
        check(state.completeTask(task.id, receipt: receipt), "explicit task completion succeeds")
        check(state.tasks[0].done && state.selectedTask == nil && state.tasks[0].receipts.count == 1, "explicit completion marks done, clears selection, and stores one receipt")
        check(state.tasks[0].receipts[0].id == receipt.id && state.tasks[0].receipts[0].completedAt == resumedEnd, "receipt identity and stated completion date are retained")
        check(!state.completeTask(task.id, receipt: CompletionReceipt()) && state.tasks[0].receipts.count == 1, "duplicate completion does not append evidence")
        check(!state.completeTask(UUID(), receipt: CompletionReceipt()) && state.tasks.count == 1, "missing task completion cannot create a task")
        try state.validate()

        let reopenedAt = resumedEnd.addingTimeInterval(60)
        check(state.reopenTask(task.id, at: reopenedAt), "completed task can be reopened")
        check(!state.tasks[0].done && state.tasks[0].receipts[0].reopenedAt == reopenedAt, "reopening records the event without erasing history")
        check(state.tasks[0].receipts[0].note == receipt.note && state.tasks[0].receipts[0].evidenceURL == receipt.evidenceURL, "reopening preserves user-supplied evidence")
        check(!state.reopenTask(task.id, at: reopenedAt.addingTimeInterval(60)) && state.tasks[0].receipts[0].reopenedAt == reopenedAt, "repeated reopen leaves the original reopen date intact")
        let secondReceipt = CompletionReceipt(completedAt: reopenedAt.addingTimeInterval(120), note: "Submitted a revised draft.")
        check(state.completeTask(task.id, receipt: secondReceipt) && state.tasks[0].receipts.count == 2, "recompletion appends a separate receipt")
        check(state.tasks[0].receipts[0].reopenedAt == reopenedAt && state.tasks[0].receipts[1].reopenedAt == nil, "old completion stays reopened while the new completion is current")
        try state.validate()

        var noEvidence = AppState(); noEvidence.tasks = [task]
        check(noEvidence.completeTask(task.id, receipt: CompletionReceipt(completedAt: resumedEnd)), "task may be marked done without requiring evidence")
        check(!noEvidence.tasks[0].receipts[0].hasEvidence && noEvidence.tasks[0].receipts[0].verification == .selfReported, "an empty receipt does not claim attached evidence")

        var valid = AppState(); valid.tasks = [task]; valid.tasks[0].completionReceipts = [receipt]
        try valid.validate()
        var invalid = valid
        invalid.tasks[0].completionReceipts![0].completedAt = Date(timeIntervalSince1970: .infinity)
        check(rejects(invalid), "nonfinite completion date rejected")
        invalid = valid; invalid.tasks[0].completionReceipts![0].reopenedAt = Date(timeIntervalSince1970: -.infinity)
        check(rejects(invalid), "nonfinite reopen date rejected")
        invalid = valid; invalid.tasks[0].completionReceipts![0].note = String(repeating: "x", count: 1_001)
        check(rejects(invalid), "overlong completion note rejected")
        for link in ["javascript:alert(1)", "http://example.com/done", "file:///private/note", "https://user:secret@example.com/done", "https:///", "https://example.com/\nsecret", "https://example.com/" + String(repeating: "x", count: 2_049)] {
            invalid = valid; invalid.tasks[0].completionReceipts![0].evidenceURL = link
            check(rejects(invalid), "unsafe or oversized evidence URL rejected: \(link.prefix(40))")
        }
        invalid = valid; invalid.tasks[0].completionReceipts!.append(receipt)
        check(rejects(invalid), "duplicate receipt identities rejected")
        invalid = valid; var anotherTask = PlanTask(title: "Another task"); anotherTask.completionReceipts = [receipt]; invalid.tasks.append(anotherTask)
        check(rejects(invalid), "duplicate receipt identity across tasks rejected")
        var badReceiptJSON = try JSONSerialization.jsonObject(with: encoder.encode(receipt)) as! [String: Any]
        badReceiptJSON["verification"] = "independently_verified"
        var rejectedVerification = false
        do { _ = try decoder.decode(CompletionReceipt.self, from: JSONSerialization.data(withJSONObject: badReceiptJSON)) } catch { rejectedVerification = true }
        check(rejectedVerification, "import cannot claim an unsupported verification status")

        // An envelope-only byte fixture tests resource/redaction handling, not JPEG validity.
        receipt.screenshotJPEG = Data([0xff, 0xd8, 0xff, 0x00, 0xff, 0xd9])
        var privateState = AppState(); privateState.tasks = [task]
        privateState.tasks[0].done = true; privateState.tasks[0].completionReceipts = [receipt]
        privateState.profile = Profile(answers: ["diagnosis": ["undiagnosed"]])
        privateState.journal = [JournalEntry(text: "Private fictional reflection.", feeling: 3)]
        privateState.active = run
        try privateState.validate()
        let originalBytes = try encoder.encode(privateState)
        let redacted = privateState.exportable(includeProfile: false, includeJournal: false)
        check(redacted.tasks[0].done && redacted.tasks[0].receipts.isEmpty, "default export keeps completion state while excluding all receipt content")
        check(redacted.profile == nil && redacted.journal.isEmpty && redacted.active == nil, "default export also strips setup, journal, and active timer")
        let setupAndJournal = privateState.exportable(includeProfile: true, includeJournal: true)
        check(setupAndJournal.profile != nil && setupAndJournal.journal.count == 1 && setupAndJournal.tasks[0].receipts.isEmpty, "other private export switches do not opt into receipts")
        let receiptsOnly = privateState.exportable(includeProfile: false, includeJournal: false, includeReceipts: true)
        check(receiptsOnly.tasks[0].receipts[0].note == receipt.note && receiptsOnly.tasks[0].receipts[0].evidenceURL == receipt.evidenceURL && receiptsOnly.tasks[0].receipts[0].screenshotJPEG == receipt.screenshotJPEG, "receipt opt-in preserves note, link, and image bytes together")
        check(receiptsOnly.profile == nil && receiptsOnly.journal.isEmpty && receiptsOnly.active == nil, "receipt inclusion does not include other private data or timer")
        let full = privateState.exportable(includeProfile: true, includeJournal: true, includeReceipts: true)
        check(full.profile != nil && full.journal.count == 1 && full.tasks[0].receipts.count == 1 && full.active == nil, "full export retains explicitly selected data but never an active timer")
        let bytesAfterExports = try encoder.encode(privateState)
        check(bytesAfterExports == originalBytes, "exports do not mutate the original state")
        let receiptRoundTrip = try decoder.decode(AppState.self, from: encoder.encode(full))
        check(receiptRoundTrip.tasks[0].receipts[0].id == receipt.id && receiptRoundTrip.tasks[0].receipts[0].verification == .selfReported, "full backup preserves receipt identity and self-reported status")

        var legacy = try JSONSerialization.jsonObject(with: encoder.encode(privateState)) as! [String: Any]
        legacy["version"] = 5
        var oldTasks = legacy["tasks"] as! [[String: Any]]
        oldTasks[0].removeValue(forKey: "completionReceipts"); legacy["tasks"] = oldTasks
        let migrated = try decoder.decode(AppState.self, from: JSONSerialization.data(withJSONObject: legacy))
        try migrated.validate()
        check(migrated.version == 6 && migrated.tasks[0].id == task.id && migrated.tasks[0].done, "version 5 backup migrates to 6 without losing completed tasks")
        check(migrated.tasks[0].completionReceipts == nil && migrated.tasks[0].receipts.isEmpty, "legacy completed tasks do not acquire invented evidence")
        check(migrated.profile?.answers["diagnosis"] == ["undiagnosed"] && migrated.journal[0].text == privateState.journal[0].text, "version 5 migration preserves unrelated private data")
        print("Passed \(count) native focus/completion checks.")
    }
}
