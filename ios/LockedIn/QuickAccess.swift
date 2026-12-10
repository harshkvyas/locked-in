import SwiftUI
import UserNotifications

@MainActor final class QuickAccess: ObservableObject {
    static let shared = QuickAccess()
    @Published var pending: QuickAction?
    @Published private(set) var openModals: Set<UUID> = []
    func opened(_ id: UUID) { openModals.insert(id) }
    func closed(_ id: UUID) { openModals.remove(id) }
}

private struct DeferQuickAccess: ViewModifier {
    @State private var id = UUID()
    func body(content: Content) -> some View {
        content.onAppear { QuickAccess.shared.opened(id) }
            .onDisappear { QuickAccess.shared.closed(id) }
    }
}
extension View {
    func defersQuickAccess() -> some View { modifier(DeferQuickAccess()) }
}

final class NotificationDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let identifier = response.notification.request.identifier
        let route: QuickAction?
        if identifier == "focus" { route = .focus }
        else if identifier.hasPrefix("task-") { route = .plan }
        else if identifier.hasPrefix("encouragement-") { route = .feeling }
        else { route = nil }
        Task { @MainActor in
            if let route { QuickAccess.shared.pending = route }
            completionHandler()
        }
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        // Focus has its own live timer UI; avoid interrupting an open session.
        completionHandler([])
    }
}

struct ActionCaptureView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    var onStartedFocus: () -> Void
    @State private var text = ""
    @State private var chosen: CaptureAction?
    @State private var manual = false
    @State private var availability = CaptureAvailability(available: false, message: "Checking natural understanding…")
    @State private var proposal: CaptureDraft?
    @State private var reviewing: CaptureDraft?
    @State private var completed = false
    @State private var discard = false
    @State private var question: String?
    @State private var answer = ""
    @State private var clarifications: [CaptureClarification] = []
    @State private var isPreparing = false
    @State private var failure: String?
    @State private var request: Task<Void, Never>?
    @State private var requestID = UUID()
    @FocusState private var textFocused: Bool
    @FocusState private var answerFocused: Bool
    private var manualCapture: Bool { manual || !availability.available }
    private var validInput: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.count <= 2000 }
    var body: some View {
        NavigationStack { Page {
            Text("Tell me what you need.").font(.largeTitle.bold())
            Text(manualCapture ? "Speak or type, then choose where to put it." : "Talk naturally. I'll work out the action, and ask if something is unclear.").foregroundStyle(.secondary)
            Card {
                Label(availability.available ? "Natural understanding" : "Natural understanding unavailable", systemImage: availability.available ? "sparkles" : "info.circle").font(.headline)
                Text(availability.message).font(.footnote).foregroundStyle(.secondary)
                if !availability.available { Button("Check availability again") { availability = NaturalCapture.availability }.buttonStyle(.bordered) }
            }
            Card {
                TextEditor(text: $text).frame(minHeight: 140).scrollContentBackground(.hidden).focused($textFocused).accessibilityLabel("Your spoken or typed request").accessibilityIdentifier("actionRequest")
                VoiceInputButton(field: "request") { textFocused = true }
                Text("\(text.count) / 2,000 characters").font(.caption).foregroundStyle(text.count > 2000 ? .red : .secondary)
            }
            Card {
                if availability.available { Toggle("Choose an editor myself", isOn: $manual) }
                Picker(manualCapture ? "Save as" : "Action (optional override)", selection: $chosen) {
                    Text(manualCapture ? "Choose an editor" : "Figure it out for me").tag(Optional<CaptureAction>.none)
                    ForEach(CaptureAction.allCases) { Text($0.rawValue).tag(Optional($0)) }
                }.pickerStyle(.menu)
                if isPreparing {
                    ProgressView("Understanding your request…")
                    Button("Cancel understanding") { cancelRequest() }.buttonStyle(.bordered)
                } else if question == nil {
                    PrimaryButton(title: manualCapture ? "Open selected editor" : "Figure out what I mean") { prepare() }
                        .disabled(!validInput || store.loadBlocked || (manualCapture && chosen == nil))
                }
                if let failure { Text(failure).font(.footnote).foregroundStyle(.secondary) }
            }
            if let question {
                Card {
                    Text(question).font(.headline)
                    TextEditor(text: $answer).frame(minHeight: 90).scrollContentBackground(.hidden).focused($answerFocused).accessibilityLabel("Answer to the clarifying question").disabled(isPreparing)
                    VoiceInputButton(field: "answer") { answerFocused = true }
                    Text("\(answer.count) / 500 characters").font(.caption).foregroundStyle(answer.count > 500 ? .red : .secondary)
                    PrimaryButton(title: "Use my answer") { prepare() }.disabled(isPreparing || answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || answer.count > 500 || store.loadBlocked)
                    Text("Nothing has been saved or started.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            if let proposal {
                Card {
                    Label("Ready to review · \(proposal.action.rawValue)", systemImage: "arrow.right.circle").font(.headline)
                    Text(proposal.text)
                    if !proposal.nextAction.isEmpty { Text("Next action: \(proposal.nextAction)") }
                    if let course = proposal.course { Text("Course: \(course)") }
                    if proposal.action == .focus { Text("\(proposal.minutes) minute starting session").foregroundStyle(.secondary) }
                    if let day = proposal.plannedFor { Text("Plan to start: \(day.formatted(date: .abbreviated, time: .omitted))") }
                    if let due = proposal.due { Text("Deadline: \(due.formatted(date: .abbreviated, time: .shortened))") }
                    if let reminder = proposal.reminder { Text("Remind me: \(reminder.formatted(date: .abbreviated, time: .shortened))") }
                    ForEach(proposal.notes, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
                    PrimaryButton(title: "Review \(proposal.action.rawValue.lowercased())") { reviewing = proposal }
                }
            }
            Card {
                Text("Use your own words").font(.headline)
                Text("“I've got that economics essay hanging over me. Can you remind me tomorrow evening?”\n“I'm ready to tackle chemistry. Let's give it twenty minutes.”\n“I want to write down how today went.”")
                Text("You don't need a special phrase. On supported devices, AI proposes a task, a focus session, or a journal entry. It may ask which action or exact time you mean. Review before saving or starting. It cannot send email, edit your calendar, diagnose you, or control other apps.").font(.footnote).foregroundStyle(.secondary)
            }
        }.navigationTitle("Say what you need").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Close") { if text.isEmpty { dismiss() } else { discard = true } } }
        }
        .interactiveDismissDisabled(!text.isEmpty)
        .confirmationDialog("Leave without saving this request?", isPresented: $discard, titleVisibility: .visible) { Button("Discard request", role: .destructive) { dismiss() } }
        .onAppear { availability = NaturalCapture.availability }
        .onChange(of: phase) { _, value in if value == .active { availability = NaturalCapture.availability } }
        .onChange(of: text) { _, _ in resetUnderstanding() }
        .onChange(of: chosen) { _, _ in resetUnderstanding() }
        .onChange(of: manual) { _, _ in resetUnderstanding() }
        .onDisappear { cancelRequest() }
        .sheet(item: $reviewing, onDismiss: { if completed { dismiss() } }) { draft in
            switch draft.action {
            case .task: TaskEditor(task: nil, draft: draft.task, onSaved: { completed = true }).defersQuickAccess()
            case .journal: JournalEditor(entry: nil, initialText: draft.text, onSaved: { completed = true }).defersQuickAccess()
            case .focus: FocusCaptureReview(draft: draft) { completed = true; onStartedFocus() }.defersQuickAccess()
            }
        }
    }
    private func cancelRequest() {
        request?.cancel(); request = nil; requestID = UUID(); isPreparing = false
    }
    private func resetUnderstanding() {
        cancelRequest(); proposal = nil; question = nil; answer = ""; clarifications = []; failure = nil
    }
    private func prepare() {
        guard validInput, !store.loadBlocked, !isPreparing else { return }
        availability = NaturalCapture.availability
        textFocused = false; answerFocused = false; failure = nil; proposal = nil
        if manualCapture {
            guard let chosen else { return }
            proposal = NaturalCapture.manual(text, action: chosen, defaultMinutes: store.state.defaultMinutes)
            // Manual mode opens the existing editor directly and preserves the full request.
            reviewing = proposal
            return
        }
        var conversation = clarifications
        if let question {
            let clean = answer.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, clean.count <= 500 else { return }
            guard conversation.count < 4 else { failure = "Let's use the editor to finish these details. Choose an editor myself above."; return }
            conversation.append(CaptureClarification(question: question, answer: clean))
        }
        let input = text, preferred = chosen, defaultMinutes = store.state.defaultMinutes
        let id = UUID(); requestID = id; isPreparing = true
        request = Task { @MainActor in
            do {
                let result = try await NaturalCapture.understand(input, chosen: preferred, clarifications: conversation, defaultMinutes: defaultMinutes)
                guard !Task.isCancelled, requestID == id else { return }
                clarifications = conversation; answer = ""
                switch result {
                case .draft(let draft): proposal = draft; question = nil
                case .question(let next): question = next
                }
            } catch {
                guard !Task.isCancelled, requestID == id else { return }
                failure = error.localizedDescription
            }
            guard requestID == id else { return }
            isPreparing = false; request = nil
        }
    }
}

private struct FocusCaptureReview: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let draft: CaptureDraft
    var onStarted: () -> Void
    @State private var title = ""
    @State private var nextAction = ""
    @State private var minutes = 10
    @State private var initialized = false
    @State private var energy: Energy = .steady
    @State private var size: WorkSize = .medium
    var body: some View {
        NavigationStack { Form {
            Section("Review your focus task") {
                TextField("Task", text: $title, axis: .vertical).lineLimit(1...4)
                TextField("Next physical action (optional)", text: $nextAction, axis: .vertical).lineLimit(1...4)
            }
            Section("A starting session") {
                Stepper("\(minutes) minutes", value: $minutes, in: 1...120)
                Picker("Task size", selection: $size) { ForEach(WorkSize.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) } }
                Picker("My energy", selection: $energy) { ForEach(Energy.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) } }
            }
            if store.state.active != nil { Section { Text("A session is already active. Return to Focus to finish or end it before starting another.") } }
            if title.count > 200 || nextAction.count > 500 { Section { Text("Use up to 200 characters for the task and 500 for the next action.").foregroundStyle(.red) } }
            Button("Start this focus session") {
                store.start(title: title.trimmingCharacters(in: .whitespacesAndNewlines), action: nextAction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Open what I need and take one small step." : nextAction.trimmingCharacters(in: .whitespacesAndNewlines), minutes: minutes, context: "\(size.rawValue):\(energy.rawValue)")
                if store.state.active != nil { onStarted(); dismiss() }
            }.disabled(store.loadBlocked || store.state.active != nil || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || title.count > 200 || nextAction.count > 500)
        }.navigationTitle("Review focus").navigationBarTitleDisplayMode(.inline).toolbar { Button("Cancel") { dismiss() } }
        }.onAppear { guard !initialized else { return }; initialized = true; title = draft.text; nextAction = draft.nextAction; minutes = draft.minutes }
    }
}
