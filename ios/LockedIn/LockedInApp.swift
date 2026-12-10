import SwiftUI

@main struct LockedInApp: App {
    @UIApplicationDelegateAdaptor(NotificationDelegate.self) private var notificationDelegate
    @StateObject private var store = AppStore()
    @StateObject private var protection = ScreenTimeController()
    @StateObject private var family = FamilyPreferences.shared
    var body: some Scene { WindowGroup { RootView().environmentObject(store).environmentObject(protection).environmentObject(family).tint(Theme.green) } }
}
enum Theme {
    static let green = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.72, green: 0.85, blue: 0.46, alpha: 1)
            : UIColor(red: 0.27, green: 0.40, blue: 0.09, alpha: 1)
    })
    static let muted = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.74, green: 0.76, blue: 0.78, alpha: 1)
            : UIColor(red: 0.33, green: 0.35, blue: 0.36, alpha: 1)
    })
    static let lime = Color(red: 0.72, green: 0.95, blue: 0.42)
    static let ink = Color(red: 0.12, green: 0.15, blue: 0.13)
}
struct RootView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject private var protection: ScreenTimeController
    @EnvironmentObject private var family: FamilyPreferences
    @Environment(\.scenePhase) private var phase
    @State private var tab = 1
    @State private var setup = false
    @State private var readyForQuickAccess = false
    @ObservedObject private var quickAccess = QuickAccess.shared
    @State private var quickSheet: QuickAction?
    var body: some View {
        TabView(selection: $tab) {
            NavigationStack { PlanView { tab = 0 } }.tabItem { Label("Today", systemImage: "checklist") }.tag(1)
            NavigationStack { FocusView() }.tabItem { Label("Focus", systemImage: "scope") }.tag(0)
            NavigationStack { ProtectView() }.tabItem { Label("Protect", systemImage: "shield.lefthalf.filled") }.tag(4)
            NavigationStack { JournalView() }.tabItem { Label("Journal", systemImage: "book.closed") }.tag(2)
            NavigationStack { SettingsView() }.tabItem { Label("Settings", systemImage: "slider.horizontal.3") }.tag(3)
        }
        .font(.system(.body, design: store.state.wellbeing.readingStyle == .serif ? .serif : .default))
        .fullScreenCover(isPresented: $setup) { ProfileView().defersQuickAccess() }
        .sheet(item: $quickSheet) { action in
            if action == .capture { TaskEditor(task: nil).defersQuickAccess() }
            else { FeelingCheckInView().defersQuickAccess() }
        }
        .onAppear { family.refresh(); setup = !family.isTeen && !store.loadBlocked && store.state.profile == nil && !store.state.setupDismissed; readyForQuickAccess = true; consumeQuickAction() }
        .onOpenURL { url in if let action = QuickAction(url: url) { quickAccess.pending = action; consumeQuickAction() } }
        .onChange(of: quickAccess.pending) { _, _ in consumeQuickAction() }
        .onChange(of: quickAccess.openModals) { _, _ in consumeQuickAction() }
        .onChange(of: setup) { _, open in if !open { consumeQuickAction() } }
        .onChange(of: quickSheet) { _, sheet in if sheet == nil { consumeQuickAction() } }
        .onReceive(store.$state) { state in protection.reconcileTaskGoal(tasks: state.tasks) }
        .onChange(of: store.dataGeneration) { _, _ in if protection.session?.taskID != nil { _ = protection.stop() } }
        .onChange(of: phase) { _, value in if value == .active { family.refresh(); store.reconcileFocusExpiry(); store.refreshFocusNotification(); store.refreshReminders(); protection.refresh() } }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in protection.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in store.reconcileFocusExpiry(); store.refreshFocusNotification(); protection.refresh() }
        .task(id: store.state.active.map { "\($0.id):\($0.deadline?.timeIntervalSince1970 ?? 0)" }) {
            guard let run = store.state.active, let deadline = run.deadline else { return }
            do { try await Task.sleep(for: .seconds(store.focusRemaining)); store.reconcileFocusExpiry(expectedID: run.id, at: max(deadline, Date())) }
            catch { /* Pause, stop, or replacement invalidates this wakeup. */ }
        }
        .task(id: protection.session?.id) {
            guard let window = protection.session else { return }
            let seconds = max(0, window.endsAt.timeIntervalSinceNow)
            do { try await Task.sleep(for: .seconds(seconds)); protection.refresh() }
            catch { /* Cancellation means the user stopped or replaced the window. */ }
        }
        .alert("Could not save or open data", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) { Button("OK") { store.error = nil } } message: { Text(store.error ?? "") }
    }
    private func consumeQuickAction() {
        guard readyForQuickAccess, !setup, quickSheet == nil, quickAccess.openModals.isEmpty, let action = quickAccess.pending else { return }
        quickAccess.pending = nil
        guard !store.loadBlocked else { tab = 3; return }
        switch action {
        case .focus: tab = 0
        case .plan: tab = 1
        case .capture: tab = 1; quickSheet = .capture
        case .feeling: tab = 2; quickSheet = .feeling
        }
    }
}
struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { VStack(alignment: .leading, spacing: 16) { content }.frame(maxWidth: .infinity, alignment: .leading).padding(20).background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 24)) }
}
struct Page<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { ScrollView { VStack(alignment: .leading, spacing: 20) { content }.frame(maxWidth: 680).padding(20).frame(maxWidth: .infinity) }.background(QuietColorField()) }
}
struct PrimaryButton: View {
    var title: String; var action: () -> Void
    var body: some View { Button(action: action) { Text(title).font(.headline).foregroundStyle(Color(.systemBackground)).frame(maxWidth: .infinity).padding(.vertical, 12) }.buttonStyle(.borderedProminent).controlSize(.large) }
}
struct VoiceInputButton: View {
    let field: String
    let focus: () -> Void
    @State private var help = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button(action: focus) { Label("Voice input · \(field)", systemImage: "mic") }
                    .buttonStyle(.bordered).controlSize(.large)
                    .accessibilityHint("Opens the keyboard. Tap its microphone to dictate.")
                Spacer(minLength: 8)
                Button { help = true } label: { Image(systemName: "questionmark.circle").frame(minWidth: 44, minHeight: 44) }
                    .buttonStyle(.plain).accessibilityLabel("Voice input help")
            }
            Text("Opens the keyboard. Tap its microphone to dictate.").font(.caption).foregroundStyle(.secondary)
        }
        .alert("Use Apple Dictation", isPresented: $help) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("Tap Voice input, then the microphone on your iPhone keyboard. If it is missing, go to Settings → General → Keyboard → Enable Dictation. Say ‘new line’ for another step. Edit the text before saving. Availability and audio processing depend on Apple's language, device, and Dictation settings. LOCKED IN does not record audio.")
        }
    }
}
