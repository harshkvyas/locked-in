import SwiftUI
import FamilyControls
import DeviceActivity

struct ProtectView: View {
    private enum Mode: String, CaseIterable { case taskFirst = "Task first", timed = "Timed" }
    private struct CompletionTarget: Identifiable { let id: UUID; let markDone: Bool }
    @EnvironmentObject private var protection: ScreenTimeController
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var family: FamilyPreferences
    @Environment(\.openURL) private var openURL
    @State private var picker = false
    @State private var draft = FamilyActivitySelection()
    @State private var minutes = 30
    @State private var deleting = false
    @State private var mode = Mode.taskFirst
    @State private var goalTaskID: UUID?
    @State private var completion: CompletionTarget?
    private var taskChoices: [PlanTask] { store.state.tasks.filter { !$0.done || $0.id == protection.session?.taskID } }
    private var selectedGoal: PlanTask? { store.state.tasks.first { $0.id == goalTaskID && !$0.done } }

    var body: some View {
        Page {
            if let window = protection.session {
                activeProtection(window)
            }
            if let status = protection.recoveryStatus {
                Card { Label(status, systemImage: "info.circle").font(.subheadline) }
            }
            Card {
                Text("Make room for your next step.").font(.title2.bold())
                Text("Choose what to pause. Check today's usage when you want to. Both are free.")
                if !protection.authorized {
                    PrimaryButton(title: protection.requesting ? "Waiting for permission…" : "Enable Screen Time access") {
                        Task { await protection.requestAccess() }
                    }.disabled(protection.requesting)
                    Text(protection.authorization == .denied ? "Access is off. You can try again or change it in iOS Settings." : "Apple asks for your permission. You can revoke it in iOS Settings anytime.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Label("Screen Time access enabled", systemImage: "checkmark.circle").foregroundStyle(Theme.green)
                }
                Text("We do not save or upload a usage history. Apple maintains Screen Time; the usage check stays inside Apple's private report view.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if protection.authorized {
                Card {
                    Text("Your choices").font(.headline)
                    Text(protection.hasSelection ? protection.selectionSummary : "Choose apps or websites to check and temporarily block.")
                    Button(protection.hasSelection ? "Change chosen apps" : "Choose apps") {
                        draft = protection.selection; picker = true
                    }.buttonStyle(.bordered).disabled(protection.session != nil)
                    Text("Choosing a whole category includes its apps and websites. Stop protection before changing choices. Leave anything you need available.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if protection.hasSelection {
                        NavigationLink { TodayUsageView(selection: protection.selection) } label: {
                            Label("Check today", systemImage: "chart.bar.xaxis")
                        }.buttonStyle(.borderedProminent)
                    }
                }
                if protection.session == nil {
                    startProtection
                }
            }
            if let task = store.selectedTask {
                Card {
                    Text("Your next step is waiting").font(.headline)
                    Text(task.title)
                    Button("Return to Focus") { QuickAccess.shared.pending = .focus }.buttonStyle(.bordered)
                }
            }
            Card {
                Text("Controls & limits").font(.headline)
                Text("This blocks whole apps or websites. It cannot hide only Reels inside the Instagram app.")
                Text("iOS may deliver the background end callback late. Opening LOCKED IN checks the saved end time and clears an expired or unverifiable block. Stop protection remains available at any time.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Open iOS Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
                // Keep an escape visible even if the saved window is unreadable or expired.
                Button("Clear this app's blocks") { protection.stop() }
                Button("Delete saved app choices", role: .destructive) { deleting = true }
            }
        }
        .navigationTitle("Protect").navigationBarTitleDisplayMode(.inline)
        .task {
            protection.refresh(); protection.reconcileTaskGoal(tasks: store.state.tasks); chooseGoalIfNeeded()
            minutes = min(minutes, family.protectionCap); if !family.allowsTaskFirst { mode = .timed }
        }
        .onChange(of: family.protectionCap) { _, cap in minutes = min(minutes, cap) }
        .onChange(of: store.state.tasks.filter { !$0.done }.map(\.id)) { _, _ in chooseGoalIfNeeded() }
        .sheet(isPresented: $picker) {
            ParentEditGate(scope: .appSelection, title: "Change blocked apps") { authorization in
                NavigationStack {
                    FamilyActivityPicker(selection: $draft)
                        .navigationTitle("Choose apps")
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { picker = false } }
                            ToolbarItem(placement: .confirmationAction) { Button("Save choices") { protection.saveSelection(draft, parentAuthorization: authorization); picker = false } }
                        }
                }
            }.defersQuickAccess()
        }
        .sheet(item: $completion, onDismiss: { protection.reconcileTaskGoal(tasks: store.state.tasks) }) { target in
            CompletionEditor(taskID: target.id,
                existing: target.markDone ? nil : store.state.tasks.first(where: { $0.id == target.id })?.receipts.last(where: { $0.reopenedAt == nil }),
                markDone: target.markDone).defersQuickAccess()
        }
        .confirmationDialog("Stop protection and delete saved app choices?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Stop & delete choices", role: .destructive) { protection.deleteChoices() }
        }
        .alert("Screen Time", isPresented: Binding(get: { protection.message != nil }, set: { if !$0 { protection.message = nil } })) {
            Button("OK") { protection.message = nil }
        } message: { Text(protection.message ?? "") }
    }

    private func activeProtection(_ window: ProtectionSession) -> some View {
        Card {
            Label(window.taskID == nil ? "Timed protection is on" : "Task-first protection is on", systemImage: "shield.fill").font(.title2.bold())
            if let taskID = window.taskID {
                if let task = store.state.tasks.first(where: { $0.id == taskID }) {
                    Text(task.title).font(.headline)
                    let hasProof = task.receipts.last(where: { $0.reopenedAt == nil })?.hasEvidence == true
                    if !task.done || !hasProof {
                        Text(task.done ? "The task is marked done. Add completion proof to unlock." : "Finish this task and save a completion note, link, or screenshot to unlock.")
                        Button(task.done ? "Add completion proof" : "Complete task & add proof") {
                            completion = CompletionTarget(id: task.id, markDone: !task.done)
                        }.buttonStyle(.borderedProminent)
                    } else { Text("A completion receipt is saved. Checking this protection window…") }
                } else { Text("The protected task is no longer available. Use Stop protection if its blocks remain.") }
                Text("Your proof is self-reported. The app does not independently verify that the work is finished.")
                    .font(.footnote).foregroundStyle(.secondary)
                Text("Safety release: \(window.endsAt.formatted(date: .abbreviated, time: .shortened)). This 24-hour limit releases the block even if the task is unfinished.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("Blocking your choices. Scheduled to end at \(window.endsAt.formatted(date: .omitted, time: .shortened)).")
            }
            Text(protection.selectionSummary).font(.footnote).foregroundStyle(.secondary)
            Button("Stop protection", role: .destructive) { protection.stop() }
                .buttonStyle(.bordered).controlSize(.large)
            Text("Stop is always free and does not mark the task complete. Other blockers or Apple's restrictions may still apply.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var startProtection: some View {
        Card {
            Text("Block chosen apps").font(.headline)
            Picker("Protection mode", selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            if mode == .taskFirst {
                if taskChoices.isEmpty {
                    Text("Add an open task to use task-first protection.")
                    Button("Add a task") { QuickAccess.shared.pending = .capture }.buttonStyle(.bordered)
                } else {
                    Picker("Task to finish", selection: $goalTaskID) {
                        Text("Choose a task").tag(UUID?.none)
                        ForEach(taskChoices) { task in Text(task.title).tag(Optional(task.id)) }
                    }
                    PrimaryButton(title: "Block until task + proof") {
                        guard let task = selectedGoal, !store.loadBlocked else { return }
                        protection.start(minutes: ProtectionLifecycle.taskSafetyMinutes, taskID: task.id)
                    }.disabled(selectedGoal == nil || !protection.hasSelection || !protection.storageReady || store.loadBlocked || !family.allowsTaskFirst)
                }
                Text("Unlock by marking this task done and saving a completion note, link, or screenshot. Timer completion alone does not unlock it. Proof is your own report, not an independent verification.")
                    .font(.footnote).foregroundStyle(.secondary)
                Text("A 24-hour safety end releases the block even without completion. You can always use the free Stop protection button sooner.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Picker("Protection duration", selection: $minutes) {
                    ForEach([15, 30, 60].filter { $0 <= family.protectionCap }, id: \.self) { Text("\($0) min").tag($0) }
                }.pickerStyle(.segmented)
                PrimaryButton(title: "Block for \(minutes) minutes") { protection.start(minutes: minutes) }
                    .disabled(!protection.hasSelection || !protection.storageReady || !family.allowsProtection(minutes: minutes, taskFirst: false))
                Text("Timed protection ends after 15, 30, or 60 minutes. Shorter focus timers do not start a shorter app block.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if !protection.storageReady {
                Text("Protection is unavailable right now. Tap Clear this app's blocks, then try again. If it stays unavailable, contact support.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if family.controlsEnabled {
                Text(family.ready ? "Local parent limits apply to new windows. Task first may be disabled. Review rules together in Settings." : family.restrictionMessage)
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Text("Starting, pausing, or finishing a focus timer does not change protection. Task-first mode also requires your task completion and proof.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func chooseGoalIfNeeded() {
        guard selectedGoal == nil else { return }
        goalTaskID = store.selectedTask.flatMap { $0.done ? nil : $0.id } ?? store.state.tasks.first(where: { !$0.done })?.id
    }
}

struct TodayUsageView: View {
    var selection: FamilyActivitySelection
    @EnvironmentObject private var protection: ScreenTimeController
    @Environment(\.scenePhase) private var phase
    @State private var checkedAt = Date()
    @State private var requestID = UUID()
    private var filter: DeviceActivityFilter {
        DeviceActivityFilter(segment: .daily(during: DateInterval(start: Calendar.current.startOfDay(for: checkedAt), end: checkedAt)),
            devices: DeviceActivityFilter.Devices([.iPhone, .iPad]),
            applications: selection.applicationTokens, categories: selection.categoryTokens, webDomains: selection.webDomainTokens)
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Today's chosen apps").font(.title2.bold())
                Text("Requested for \(checkedAt.formatted(date: .abbreviated, time: .omitted))").font(.footnote).foregroundStyle(.secondary)
                Text("An on-demand view from Apple. We don't save this report, build a usage log, or use it for AI or personalization.")
                    .font(.subheadline).foregroundStyle(.secondary)
                if protection.authorized {
                    DeviceActivityReport(.lockedInToday, filter: filter)
                        .id(requestID).frame(height: 660)
                    Text("Apple may delay or return no data. A blank report is not proof of zero usage. If it stays blank, check Screen Time in iOS Settings or try again later.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Request an updated check") { checkedAt = Date(); requestID = UUID() }.buttonStyle(.bordered)
                } else {
                    ContentUnavailableView("Screen Time access is off", systemImage: "lock", description: Text("Enable access in Protect to check usage. The rest of the app still works."))
                }
                Text("The report can include iPhone and iPad activity Apple makes available. It is not a live counter and may differ from device-wide totals.")
                    .font(.footnote).foregroundStyle(.secondary)
            }.padding(20).frame(maxWidth: 680).frame(maxWidth: .infinity)
        }.background(Color(.systemGroupedBackground))
            .navigationTitle("Check today").navigationBarTitleDisplayMode(.inline)
            .onChange(of: phase) { _, value in if value == .active { checkedAt = Date(); requestID = UUID() } }
    }
}
