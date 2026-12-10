import SwiftUI

struct FocusView: View {
    private enum Input: Hashable { case title, action }
    @FocusState private var input: Input?
    @EnvironmentObject var store: AppStore
    @EnvironmentObject private var family: FamilyPreferences
    @State private var title = ""
    @State private var action = ""
    @State private var size: WorkSize = .medium
    @State private var energy: Energy = .steady
    @State private var minutes = 10
    @State private var custom = false
    @State private var checkIn = false
    @State private var recovery = false
    @State private var cancel = false
    @State private var feelingCheckIn = false
    @State private var initializedDuration = false
    private var context: String { "\(size.rawValue):\(energy.rawValue)" }
    private var recommendation: Int { min(family.focusCap, DurationLearner.suggestion(context: context, ratings: store.state.ratings, fallback: store.state.defaultMinutes)) }
    private var startingMinutes: Int { min(family.focusCap, store.state.ratings.contains(where: { $0.context == context }) ? recommendation : store.selectedTask?.minutes ?? recommendation) }
    private var focusTitle: String { (store.selectedTask?.title ?? title).trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canStart: Bool { !focusTitle.isEmpty && !store.loadBlocked }
    var body: some View {
        Page {
            if let run = store.state.active {
                Text(run.hasEnded(at: Date()) ? "Your session has ended." : run.isPaused ? "A pause is allowed." : "Just this one thing.").font(.largeTitle.bold())
                Card {
                    Text(run.title).font(.title2.bold())
                    Label(run.nextAction, systemImage: "arrow.turn.down.right")
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        let seconds = Int(ceil(store.focusRemaining))
                        Text(String(format: "%02d:%02d", seconds / 60, seconds % 60)).font(.system(size: 64, weight: .medium, design: .rounded)).monospacedDigit().minimumScaleFactor(0.5).frame(maxWidth: .infinity).padding(.vertical, 12).accessibilityLabel("\(seconds / 60) minutes and \(seconds % 60) seconds remaining")
                        ProgressView(value: 1 - store.focusRemaining / Double(run.minutes * 60)).accessibilityLabel("Session progress")
                        if seconds == 0 {
                            Text(run.isQuickStart ? "You started. Keep going if it helps, or check in." : "Time for a check-in. You can keep working if you want.")
                                .foregroundStyle(.secondary)
                        }
                        if seconds > 0 { PrimaryButton(title: run.isPaused ? "Resume" : "Pause") { store.pauseOrResume() } }
                    }
                    if !run.hasEnded(at: Date()) { Button("I got distracted") { recovery = true }.buttonStyle(.bordered).controlSize(.large).frame(maxWidth: .infinity) }
                    PrimaryButton(title: "Check in & finish session") { checkIn = true }
                    Button("End without recording") { cancel = true }.font(.footnote).frame(maxWidth: .infinity)
                }
                Text("Your timer keeps its end time when the app is closed. Notifications are optional and never show task or setup details.").font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("Pick one thing.").font(.system(.largeTitle, design: .rounded, weight: .bold))
                Card {
                    if let task = store.selectedTask {
                        Label("FROM YOUR PLAN", systemImage: "checklist").font(.caption.weight(.semibold)).foregroundStyle(Theme.green)
                        Text(task.title).font(.title2.bold())
                        Text(task.nextAction)
                        Button("Use a different task") { store.update { $0.selectedTask = nil } }
                    } else {
                        TextField("The one thing I want to work on", text: $title, axis: .vertical).font(.title3.weight(.semibold)).lineLimit(1...3).focused($input, equals: .title).accessibilityIdentifier("focusTitle")
                        if !family.isTeen { VoiceInputButton(field: "focus task") { input = .title } }
                        Divider()
                        TextField("First small step (optional)", text: $action, axis: .vertical).lineLimit(1...4).focused($input, equals: .action)
                        if !family.isTeen { VoiceInputButton(field: "next action") { input = .action } }
                    }
                    PrimaryButton(title: "Start for 1 minute") {
                        startFocus(minutes: FocusRun.quickStartMinutes, quickStart: true)
                    }
                    .disabled(!canStart || !family.allowsFocus(minutes: FocusRun.quickStartMinutes))
                    .accessibilityHint("Try the first step. You can keep working when the timer ends.")
                    Button {
                        startFocus(minutes: minutes)
                    } label: {
                        Text("Start focus · \(minutes) min").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).controlSize(.large)
                    .disabled(!canStart || !family.allowsFocus(minutes: minutes))
                    timerOptions
                    if family.controlsEnabled {
                        Text(family.ready ? "Local parent focus cap: \(family.focusCap) minutes for new sessions." : family.restrictionMessage)
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if !family.isTeen {
                    Card {
                        DisclosureGroup("Help picking a first step") {
                            ForEach(Strategy.options(profile: store.state.profile)) { option in
                                Button { action = option.step; store.update { $0.selectedTask = nil } } label: {
                                    VStack(alignment: .leading, spacing: 6) { Text(option.title).font(.headline); Text(option.reason).font(.footnote).foregroundStyle(.secondary); Text(option.step).font(.subheadline) }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
                                }.buttonStyle(.plain)
                                if option.id != "support" { Divider() }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Focus").navigationBarTitleDisplayMode(.inline)
        .toolbar { if !family.isTeen { ToolbarItem(placement: .topBarTrailing) { Button { feelingCheckIn = true } label: { Label("How are you feeling?", systemImage: "heart") } } } }
        .sheet(isPresented: $feelingCheckIn) { FeelingCheckInView().defersQuickAccess() }
        .onAppear { if !initializedDuration { minutes = startingMinutes; custom = !DurationLearner.choices.contains(minutes); initializedDuration = true } }
        .onChange(of: store.state.selectedTask) { _, _ in minutes = startingMinutes; custom = !DurationLearner.choices.contains(minutes) }
        .onChange(of: store.state.ratings.count) { _, _ in if store.state.active == nil { minutes = recommendation; custom = false } }
        .onChange(of: size) { _, _ in minutes = recommendation; custom = false }
        .onChange(of: energy) { _, _ in minutes = recommendation; custom = false }
        .onChange(of: family.focusCap) { _, cap in if store.state.active == nil { minutes = min(minutes, cap) } }
        .sheet(isPresented: $checkIn) { CheckInView().defersQuickAccess() }
        .sheet(isPresented: $recovery) { RecoveryView().defersQuickAccess() }
        .confirmationDialog("End this session without saving an outcome?", isPresented: $cancel, titleVisibility: .visible) { Button("End session", role: .destructive) { store.abandon() } }
    }

    private var timerOptions: some View {
        DisclosureGroup("Timer options") {
            VStack(alignment: .leading, spacing: 16) {
                if !family.isTeen {
                    Picker("Task size", selection: $size) {
                        ForEach(WorkSize.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }.pickerStyle(.segmented)
                    Text("My energy right now").font(.subheadline.weight(.medium))
                    Picker("Energy", selection: $energy) {
                        ForEach(Energy.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }.pickerStyle(.segmented)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(DurationLearner.choices.filter { $0 <= family.focusCap }, id: \.self) { duration in
                            Button("\(duration)m") { minutes = duration; custom = false }
                                .buttonStyle(.bordered)
                                .tint(minutes == duration ? Theme.green : .secondary)
                                .accessibilityLabel("\(duration) minutes")
                                .accessibilityAddTraits(minutes == duration ? .isSelected : [])
                        }
                    }
                }
                Toggle("Custom duration", isOn: $custom)
                if custom { Stepper("\(minutes) minutes", value: $minutes, in: 1...family.focusCap) }
                if !family.isTeen {
                    Text(store.state.ratings.contains { $0.context == context } ? "Suggested \(recommendation) min from your recent time ratings." : "Starting suggestion: \(startingMinutes) min.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }.padding(.top, 12)
        }
    }

    private func startFocus(minutes: Int, quickStart: Bool = false) {
        let task = store.selectedTask
        let next = (task?.nextAction ?? action).trimmingCharacters(in: .whitespacesAndNewlines)
        store.start(title: String(focusTitle.prefix(200)), action: next.isEmpty ? "Open what I need and take one small step." : String(next.prefix(500)), minutes: minutes, context: context, taskID: task?.id, quickStart: quickStart)
        if store.state.active != nil { input = nil }
    }
}
struct CheckInView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject private var protection: ScreenTimeController
    @Environment(\.dismiss) var dismiss
    @State private var outcome = "Made progress"
    @State private var feedback: Feedback = .good
    @State private var expectedID: UUID?
    @State private var markTaskDone = false
    @State private var note = ""
    @State private var link = ""
    @State private var screenshot: Data?
    @State private var loading = false
    @State private var notice: String?
    private var requestsTimeRating: Bool { store.state.active?.isQuickStart == false }
    private var linkedTask: PlanTask? { store.state.tasks.first { $0.id == store.state.active?.taskID } }
    private var requiresEvidence: Bool { if let id = linkedTask?.id { return protection.session?.taskID == id }; return false }
    private var hasEvidence: Bool { !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || screenshot != nil }
    var body: some View {
        NavigationStack { Form {
            Section("How did it go?") { Picker("Outcome", selection: $outcome) { ForEach(["Made progress", "Finished", "Got stuck"], id: \.self) { Text($0) } }.pickerStyle(.inline) }
            if requestsTimeRating {
                Section("How did the time feel?") { Picker("Time", selection: $feedback) { ForEach(Feedback.allCases, id: \.self) { Text($0.label).tag($0) } }.pickerStyle(.inline) }
            }
            Section("Task completion is separate") {
                if linkedTask?.done == true { Text("This task is already marked done. Its evidence is available in your plan.") }
                else { Toggle(linkedTask == nil ? "Also save this work as a completed task" : "Also mark the linked task done", isOn: $markTaskDone) }
                Text("Finishing a focus session alone does not complete a task or unlock task-first protection.").font(.footnote).foregroundStyle(.secondary)
            }
            if markTaskDone { CompletionEvidenceFields(note: $note, link: $link, screenshot: $screenshot, loading: $loading, required: requiresEvidence) }
            if let notice { Text(notice).foregroundStyle(.red) }
            if requestsTimeRating {
                Section { Text("Only the time rating adjusts future duration suggestions. Your setup and medication answers are not used to infer what caused an outcome.").font(.footnote).foregroundStyle(.secondary) }
            }
            Button("Save check-in", action: save).disabled(loading || expectedID == nil || expectedID != store.state.active?.id || (markTaskDone && requiresEvidence && !hasEvidence)).accessibilityIdentifier("saveCheckIn")
        }.navigationTitle("No judgment. Just a check-in.").navigationBarTitleDisplayMode(.inline).toolbar { Button("Back to focus") { dismiss() } }
            .onAppear { expectedID = store.state.active?.id }
        }
    }
    private func save() {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !markTaskDone || text.isEmpty || CompletionReceipt.safeURL(text) != nil else { notice = "Use a complete HTTPS link without credentials."; return }
        var receipt = CompletionReceipt(); receipt.note = note.trimmingCharacters(in: .whitespacesAndNewlines); receipt.evidenceURL = text.isEmpty ? nil : text; receipt.screenshotJPEG = screenshot
        if store.finish(outcome: outcome, feedback: feedback, expectedID: expectedID, markTaskDone: markTaskDone, receipt: markTaskDone ? receipt : nil) {
            protection.reconcileTaskGoal(tasks: store.state.tasks); dismiss()
        } else { notice = store.error ?? "This session changed. Open its current check-in again." }
    }
}
struct RecoveryView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationStack { Page {
            Text("You can come back.").font(.largeTitle.bold())
            Text("Getting distracted does not erase the work you did.").foregroundStyle(.secondary)
            Card { Text("YOUR NEXT SMALL ACTION").font(.caption.weight(.semibold)); Text(store.state.active?.nextAction ?? "Choose one small action.").font(.title2.weight(.medium)) }
            PrimaryButton(title: "Back to this one thing") {
                if store.update({ $0.active?.restarts += 1 }) { dismiss() }
            }
            Button("Take a pause") { if store.state.active?.isPaused == false { store.pauseOrResume() }; dismiss() }.frame(maxWidth: .infinity)
        }.toolbar { Button("Close") { dismiss() } } }
    }
}
