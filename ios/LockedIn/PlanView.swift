import SwiftUI

private enum PlanScope: String, CaseIterable { case today = "Today", all = "All", completed = "Done" }
struct PlanView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject private var family: FamilyPreferences
    var showFocus: () -> Void
    @State private var adding = false
    @State private var capturing = false
    @State private var capturedFocus = false
    @State private var editing: PlanTask?
    @State private var deleteTask: PlanTask?
    @State private var completing: PlanTask?
    @State private var completionHistory: PlanTask?
    @State private var scope: PlanScope = .today
    @State private var courseFilter = ""
    @State private var now = Date()
    @Environment(\.scenePhase) private var phase
    private var courses: [String] { Array(Set(store.state.tasks.compactMap(\.course))).sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
    private var visible: [PlanTask] {
        store.state.tasks.filter { task in
            let inScope = switch scope {
            case .today: task.belongsInToday(at: now)
            case .all: !task.done
            case .completed: task.done
            }
            return inScope && (courseFilter.isEmpty || task.course == courseFilter)
        }.sorted {
            let first = $0.due ?? .distantFuture, second = $1.due ?? .distantFuture
            return first == second ? $0.created < $1.created : first < second
        }
    }
    var body: some View {
        Page {
            Text(family.isTeen ? "School. Life.\nOne next step." : "College. Life.\nOne next step.").font(.system(.largeTitle, design: .rounded, weight: .bold))
            Text(now.formatted(date: .complete, time: .omitted)).foregroundStyle(Theme.muted)
            if let run = store.state.active {
                Card {
                    Label(run.hasEnded(at: now) ? "Session ended · ready for check-in" : "Your session is here", systemImage: "scope").font(.headline)
                    Text(run.title).font(.title3.bold())
                    Text(run.nextAction)
                    PrimaryButton(title: "Return to focus") { showFocus() }
                }
            }
            PrimaryButton(title: "Add one task") { adding = true }.disabled(store.loadBlocked)
            if family.isTeen {
                DisclosureGroup("Optional capture tools") {
                    Button("Say what you need") { capturing = true }.buttonStyle(.bordered).disabled(store.loadBlocked)
                    Text("Manual task entry works without Apple Intelligence or Dictation. Review any suggested details before saving.").font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                Button { capturing = true } label: { Label("Say what you need", systemImage: "waveform") }.buttonStyle(.bordered).controlSize(.large).disabled(store.loadBlocked)
            }
            Picker("Tasks to show", selection: $scope) { ForEach(PlanScope.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
            if !courses.isEmpty {
                Picker("Course", selection: $courseFilter) {
                    Text("All courses & life").tag("")
                    ForEach(courses, id: \.self) { Text($0).tag($0) }
                }.pickerStyle(.menu)
            }
            Text("\(visible.count) \(scope == .completed ? "completed" : "open") tasks in this view").font(.subheadline).foregroundStyle(Theme.muted)
            if scope == .today {
                Text("Work you chose for today and deadlines through today. You can move unfinished plans.").font(.subheadline).foregroundStyle(Theme.muted)
            }
            if visible.isEmpty {
                Card {
                    Label(scope == .completed ? "Nothing completed in this view" : "Room to choose one thing", systemImage: "checklist").font(.headline)
                    Text(scope == .completed ? "Finished tasks will appear here." : "Choose a task from All, or add one and pick a day to begin. Check your course site for new deadlines.").foregroundStyle(Theme.muted)
                    if scope == .today { Button("See all tasks") { scope = .all; courseFilter = "" }.buttonStyle(.bordered).controlSize(.large) }
                }
            }
            ForEach(visible) { task in
                Card {
                    HStack(alignment: .top) {
                        Button { toggleDone(task) } label: { Image(systemName: task.done ? "checkmark.circle.fill" : "circle").font(.title2).frame(minWidth: 44, minHeight: 44) }.accessibilityLabel(task.done ? "Reopen \(task.title)" : "Complete \(task.title)")
                        VStack(alignment: .leading, spacing: 8) {
                            Text(task.title).font(.title3.bold())
                            if let course = task.course { Label(course, systemImage: "graduationcap").font(.subheadline) }
                            if let category = task.category { Text(category.label).font(.subheadline).foregroundStyle(Theme.muted) }
                            Text("\(task.minutes) min starting session").font(.subheadline).foregroundStyle(Theme.muted)
                            if let due = task.due { Label("\(due < now && !task.done ? "Deadline passed" : "Due") · \(due.formatted(date: .abbreviated, time: .shortened))", systemImage: "calendar.badge.clock").font(.subheadline) }
                            if let planned = task.plannedFor?.date { Label("Plan for \(planned.formatted(date: .abbreviated, time: .omitted))", systemImage: "calendar").font(.subheadline).foregroundStyle(Theme.muted) }
                            if let reminder = task.reminder { Label(reminder.formatted(date: .abbreviated, time: .shortened), systemImage: "bell").font(.subheadline).foregroundStyle(Theme.muted) }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Menu {
                            Button("Edit") { editing = task }
                            if !task.done {
                                Button("Plan for today") { setStudyDay(task, today: true) }
                                if task.plannedFor != nil { Button("Remove study day") { setStudyDay(task, today: false) } }
                            }
                            Button("Delete", role: .destructive) { deleteTask = task }
                        } label: { Image(systemName: "ellipsis").frame(minWidth: 44, minHeight: 44) }.accessibilityLabel("Options for \(task.title)")
                    }
                    ForEach(task.steps) { step in
                        Button {
                            store.update { state in
                                guard let t = state.tasks.firstIndex(where: { $0.id == task.id }), let s = state.tasks[t].steps.firstIndex(where: { $0.id == step.id }) else { return }
                                state.tasks[t].steps[s].done.toggle()
                            }
                        } label: { Label(step.text, systemImage: step.done ? "checkmark.square.fill" : "square").foregroundStyle(step.done ? Theme.muted : Color.primary).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading) }.buttonStyle(.plain).accessibilityAddTraits(step.done ? .isSelected : [])
                    }
                    if !task.done {
                        Button(store.state.active == nil ? "Focus on this" : "Return to active session") {
                            if store.state.active != nil { showFocus() }
                            else if store.update({ $0.selectedTask = task.id }) { showFocus() }
                        }.buttonStyle(.bordered).controlSize(.large)
                    }
                    if task.done || !task.receipts.isEmpty {
                        Button { completionHistory = task } label: { Label("Finished work & evidence", systemImage: "doc.text.image") }.buttonStyle(.bordered)
                        if let receipt = task.receipts.last { Text("\(task.done ? "Marked done" : "Previous completion") · \(receipt.completedAt.formatted(date: .abbreviated, time: .shortened)) · added by you").font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
        }.navigationTitle("Today & your plan").navigationBarTitleDisplayMode(.inline)
            .onAppear { now = Date() }
            .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { now = $0 }
            .onChange(of: phase) { _, value in if value == .active { now = Date() } }
            .onChange(of: courses) { _, values in if !values.contains(courseFilter) { courseFilter = "" } }
            .sheet(isPresented: $adding) { TaskEditor(task: nil).defersQuickAccess() }
            .sheet(isPresented: $capturing, onDismiss: { if capturedFocus { capturedFocus = false; showFocus() } }) {
                ActionCaptureView { capturedFocus = true }.defersQuickAccess()
            }
            .sheet(item: $editing) { TaskEditor(task: $0).defersQuickAccess() }
            .sheet(item: $completing) { CompletionEditor(taskID: $0.id, existing: nil, markDone: true).defersQuickAccess() }
            .sheet(item: $completionHistory) { CompletionHistoryView(taskID: $0.id).defersQuickAccess() }
            .confirmationDialog("Delete this task?", isPresented: Binding(get: { deleteTask != nil }, set: { if !$0 { deleteTask = nil } }), titleVisibility: .visible) {
                Button("Delete task", role: .destructive) { if let task = deleteTask, store.update({ $0.tasks.removeAll { $0.id == task.id }; if $0.selectedTask == task.id { $0.selectedTask = nil } }) { store.refreshReminders() }; deleteTask = nil }
            }
    }
    private func toggleDone(_ task: PlanTask) {
        if task.done { _ = store.reopenTask(task.id) } else { completing = task }
    }
    private func setStudyDay(_ task: PlanTask, today: Bool) {
        store.update { state in
            if let index = state.tasks.firstIndex(where: { $0.id == task.id }) {
                state.tasks[index].plannedFor = today ? StudyDay(Date()) : nil
            }
        }
    }
}
struct TaskEditor: View {
    @EnvironmentObject private var family: FamilyPreferences
    private enum Input: Hashable { case title, steps }
    @FocusState private var input: Input?
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    let task: PlanTask?
    var draft: PlanTask? = nil
    var onSaved: (() -> Void)? = nil
    @State private var initialized = false
    @State private var title = ""
    @State private var steps = ""
    @State private var minutes = 10
    @State private var remind = false
    @State private var date = Date().addingTimeInterval(3600)
    @State private var notice: String?
    @State private var course = ""
    @State private var category: TaskCategory?
    @State private var hasDeadline = false
    @State private var deadline = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
    @State private var hasStudyDay = false
    @State private var studyDay = Date()
    var body: some View {
        NavigationStack { Form {
            Section("The thing I want to do") {
                TextField("Task title", text: $title, axis: .vertical).lineLimit(1...4).focused($input, equals: .title).accessibilityIdentifier("taskTitle")
                if !family.isTeen { VoiceInputButton(field: "task title") { input = .title } }
            }
            Section(family.isTeen ? "School & life" : "College & life") {
                TextField(family.isTeen ? "Class (optional)" : "Course (optional), e.g. ECON 251", text: $course).textInputAutocapitalization(.words)
                Picker("Kind", selection: $category) {
                    Text("General task").tag(Optional<TaskCategory>.none)
                    ForEach(TaskCategory.allCases, id: \.self) { Text($0.label).tag(Optional($0)) }
                }
            }
            Section {
                Toggle("Has a deadline", isOn: $hasDeadline)
                if hasDeadline { DatePicker("Due", selection: $deadline, displayedComponents: [.date, .hourAndMinute]) }
                Toggle("Choose a day to start", isOn: $hasStudyDay)
                if hasStudyDay { DatePicker("Plan for", selection: $studyDay, displayedComponents: [.date]) }
            } header: { Text("Due date ≠ study day") } footer: { Text("Copy the exact deadline from your course site. Plan a day to begin before it. These fields do not schedule notifications or sync with a calendar.") }
            Section {
                TextEditor(text: $steps).frame(minHeight: 110).focused($input, equals: .steps).accessibilityLabel("Small steps, one per line").accessibilityIdentifier("taskSteps")
                if !family.isTeen { VoiceInputButton(field: "steps") { input = .steps } }
            } header: { Text("Small steps, one per line") } footer: { Text("Write only the next few actions. You can add more later.") }
            Section { Stepper("\(minutes) minutes", value: $minutes, in: 1...120) } header: { Text("A starting session") } footer: { Text("This is time to begin, not your estimate for finishing the whole assignment.") }
            Section {
                Toggle("Save a reminder", isOn: $remind)
                if remind { DatePicker("Remind me", selection: $date, in: Date()..., displayedComponents: [.date, .hourAndMinute]) }
            } footer: { Text("Notifications must be enabled in Settings. Lock-screen reminders do not include task details. iOS may silence or delay delivery.") }
            if let notice { Section { Text(notice).foregroundStyle(.red) } }
        }.navigationTitle(task == nil ? "Add a task" : "Edit task").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityIdentifier("saveTask") }
            }
        }.onAppear {
            guard !initialized else { return }; initialized = true
            if let seed = task ?? draft { title = seed.title; steps = seed.steps.map(\.text).joined(separator: "\n"); minutes = seed.minutes; remind = seed.reminder != nil; date = seed.reminder ?? date; course = seed.course ?? ""; category = seed.category; hasDeadline = seed.due != nil; deadline = seed.due ?? deadline; hasStudyDay = seed.plannedFor != nil; studyDay = seed.plannedFor?.date ?? studyDay }
        }
    }
    private func save() {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCourse = course.trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = steps.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard cleanTitle.count <= 200, lines.count <= 50, lines.allSatisfy({ $0.count <= 500 }) else { notice = "Use a shorter title (200 characters) and up to 50 steps (500 characters each)."; return }
        guard cleanCourse.count <= 80 else { notice = "Use a course label of 80 characters or fewer."; return }
        guard !remind || date > Date() else { notice = "Choose a future reminder time or turn the reminder off."; return }
        var updated = task ?? PlanTask(title: cleanTitle)
        updated.title = cleanTitle; updated.minutes = minutes; updated.reminder = remind ? date : nil
        updated.course = cleanCourse.isEmpty ? nil : cleanCourse; updated.category = category
        updated.due = hasDeadline ? deadline : nil
        updated.plannedFor = hasStudyDay ? StudyDay(studyDay) : nil
        var old = task?.steps ?? []
        updated.steps = lines.map { line in if let index = old.firstIndex(where: { $0.text == line }) { return old.remove(at: index) }; return Step(text: line) }
        if store.update({ state in if let index = state.tasks.firstIndex(where: { $0.id == updated.id }) { state.tasks[index] = updated } else { state.tasks.append(updated) } }) { store.refreshReminders(); onSaved?(); dismiss() }
    }
}
struct PatternsView: View {
    @EnvironmentObject var store: AppStore
    var body: some View {
        Page {
            Text("Notice. Adjust.\nTry again.").font(.system(.largeTitle, design: .rounded, weight: .bold))
            Text("No streaks to lose. No score for being productive.").foregroundStyle(.secondary)
            Card {
                Text("\(store.state.sessions.count)").font(.largeTitle.bold())
                Text("Sessions you checked in on").font(.headline)
                Text("A session records its planned duration, your outcome, and your returns after distraction. It does not measure attention or diagnose anything.").font(.footnote).foregroundStyle(.secondary)
            }
            Card {
                Label("How the learner works", systemImage: "slider.horizontal.3").font(.headline)
                Text("After each session, your time rating shifts the next suggestion for the same task size and energy level. Recent ratings matter more. Suggestions stay between 5 and 60 minutes; you can choose 1–120 minutes yourself.")
                Text("This is a simple local preference model. It cannot learn your diagnosis, medication response, or what caused your energy to change.").font(.footnote).foregroundStyle(.secondary)
            }
            if store.state.sessions.isEmpty { ContentUnavailableView("Your experience starts here", systemImage: "leaf", description: Text("Finish a focus session and save a check-in to see it here.")) }
            else {
                Text("Recent check-ins").font(.title2.bold())
                ForEach(Array(store.state.sessions.suffix(30).reversed())) { session in
                    Card { Text(session.task).font(.headline); HStack { Text(session.outcome); Spacer(); Text("\(session.minutes) min planned") }.font(.subheadline); Text(session.ended.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary); if session.restarts > 0 { Text("Came back \(session.restarts) time\(session.restarts == 1 ? "" : "s")").font(.footnote) } }
                }
            }
        }.navigationTitle("Your patterns").navigationBarTitleDisplayMode(.inline)
    }
}
