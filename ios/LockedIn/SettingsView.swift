import SwiftUI
import UniformTypeIdentifiers

struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data = Data()
    init(data: Data = Data()) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
struct SettingsView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject private var protection: ScreenTimeController
    @Environment(\.openURL) var openURL
    @State private var setup = false
    @State private var reset = false
    @State private var clearProfile = false
    @State private var clearJournal = false
    @State private var enablingEncouragement = false
    @State private var notificationStatus = "Checking…"
    @State private var message: String?
    var body: some View {
        Form {
            if store.loadBlocked { Section("Saved data needs attention") { Text("Your original saved file has been preserved. It cannot be redacted while unreadable. You can password-encrypt a recovery copy before moving it."); NavigationLink("Recover saved data") { NativeBackupView() } } }
            FamilySettingsView()
            Section("Your setup") {
                Button(store.state.profile == nil ? "Choose my support" : "Edit my answers") { setup = true }.disabled(store.loadBlocked)
                Text("Self-description, diagnosis status, medication experience, everyday patterns, and goals are optional. They stay on this device.").font(.footnote).foregroundStyle(.secondary)
                if store.state.profile != nil { Button("Delete setup answers", role: .destructive) { clearProfile = true } }
            }
            Section("Screen Time & app blocking") {
                NavigationLink("Check today or protect my time") { ProtectView() }
                Text("Optional Screen Time access. Free blocking and private usage checks; no usage history is saved by us.").font(.footnote).foregroundStyle(.secondary)
            }
            Section("Focus preferences") {
                Picker("Starting duration", selection: Binding(get: { store.state.defaultMinutes }, set: { value in store.update { $0.defaultMinutes = value } })) { ForEach(DurationLearner.choices, id: \.self) { Text("\($0) minutes").tag($0) } }
                Text("The local learner uses this until you rate a session in the same context.").font(.footnote).foregroundStyle(.secondary)
            }
            Section("Optional reminders") {
                LabeledContent("Notifications", value: notificationStatus)
                Button("Enable notifications") {
                    Task { do {
                        let allowed = try await Notifications.enable()
                        if allowed { store.refreshReminders(); store.refreshFocusNotification() }
                        else { message = "Notifications are off. You can change this in iOS Settings. The app still works without them." }
                        await refreshStatus()
                    } catch { message = error.localizedDescription } }
                }
                Button("Open iOS notification settings") { if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) } }
                Toggle("Focus-finish reminders", isOn: Binding(get: { store.state.wellbeing.focusNotifications }, set: { enabled in
                    if store.update({ $0.wellbeing.focusNotifications = enabled }) { store.refreshFocusNotification() }
                })).disabled(store.loadBlocked)
                Toggle("Saved task reminders", isOn: Binding(get: { store.state.wellbeing.taskNotifications }, set: { enabled in
                    if store.update({ $0.wellbeing.taskNotifications = enabled }) { store.refreshReminders() }
                })).disabled(store.loadBlocked)
                Toggle("Sound for focus & task reminders", isOn: Binding(get: { store.state.wellbeing.notificationSounds }, set: { enabled in
                    if store.update({ $0.wellbeing.notificationSounds = enabled }) { store.refreshReminders(); store.refreshFocusNotification() }
                })).disabled(store.loadBlocked)
                Text("These choices do not grant notification permission. Sound is off by default; daily encouragement always stays quiet. Tap a reminder to open its focus, plan, or check-in screen. No banners are shown while this app is open.").font(.footnote).foregroundStyle(.secondary)
                Text("No task titles or health answers appear in notifications. Focus modes and iOS settings can affect delivery. The app does not run continuously in the background.").font(.footnote).foregroundStyle(.secondary)
            }
            Section("Daily encouragement") {
                Toggle("One kind reminder each day", isOn: Binding(get: { store.state.wellbeing.dailyEncouragement }, set: { setEncouragement($0) })).disabled(enablingEncouragement || store.loadBlocked)
                if enablingEncouragement { ProgressView("Checking notification permission…") }
                DatePicker("At my chosen time", selection: Binding(get: {
                    Calendar.current.date(bySettingHour: store.state.wellbeing.reminderHour, minute: store.state.wellbeing.reminderMinute, second: 0, of: Date()) ?? Date()
                }, set: { date in
                    let values = Calendar.current.dateComponents([.hour, .minute], from: date)
                    if store.update({ $0.wellbeing.reminderHour = values.hour ?? 9; $0.wellbeing.reminderMinute = values.minute ?? 0 }) { store.refreshReminders() }
                }), displayedComponents: .hourAndMinute)
                Picker("Tone", selection: Binding(get: { store.state.wellbeing.tone }, set: { value in if store.update({ $0.wellbeing.tone = value }) { store.refreshReminders() } })) {
                    ForEach(EncouragementTone.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Text(store.state.wellbeing.tone.quotes[0]).font(.subheadline)
                Text("Seven original lines rotate across the week. No sound, urgency, personal details, or claim that a quote will change your mood. iOS may delay or silence delivery. You can switch this off anytime.").font(.footnote).foregroundStyle(.secondary)
            }
            Section("A quiet background") {
                Picker("Body text", selection: Binding(get: { store.state.wellbeing.readingStyle }, set: { value in store.update { $0.wellbeing.readingStyle = value } })) {
                    ForEach(ReadingStyle.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Text("Pick what feels readable. Headings and controls keep their system styles. Text size follows iOS settings; neither font is a treatment or guaranteed reading improvement.").font(.footnote).foregroundStyle(.secondary)
                Toggle("Very gentle color movement", isOn: Binding(get: { store.state.wellbeing.gentleMotion }, set: { value in store.update { $0.wellbeing.gentleMotion = value } }))
                Text("Movement is off for new users. A faint color wash reflects your last saved feeling. Colors are a visual preference, not a psychological assessment. Movement stops during focus sessions, when the app is inactive, or when iOS Reduce Motion is on.").font(.footnote).foregroundStyle(.secondary)
            }
            Section("Your data") {
                NavigationLink("Encrypted backups & restore") { NativeBackupView() }
                Text("No planner, setup, journal, proof, or usage data is uploaded to the developer. Backups are password-encrypted by default; private setup, journals, and proof need separate inclusion switches. A readable export is an explicit alternative. There is no account or automatic sync.").font(.footnote).foregroundStyle(.secondary)
                Button("Delete journal & feeling history", role: .destructive) { clearJournal = true }.disabled(store.state.journal.isEmpty)
                Button("Delete planning & journal data", role: .destructive) { reset = true }
            }
            Section("About LOCKED IN") {
                Text("Free core. No subscriptions, ads, or paid feature tiers.")
                Text("Native version 1.0 · Offline planning and local preference learning. Intended US audience: ages 13 and older, including teens. No cloud AI connection.").font(.footnote).foregroundStyle(.secondary)
                NavigationLink("Usage guide & terms") { UsageGuideView() }
                NavigationLink("Privacy policy") { PrivacyView() }
                NavigationLink("Research & limits") { EvidenceView() }
                NavigationLink("Feedback & bug reports") { FeedbackView() }
                if let url = configuredURL("SupportURL") { Link("Contact support", destination: url) }
                if let url = configuredURL("PrivacyPolicyURL") { Link("Privacy policy on the web", destination: url) }
            }
            Section("Widgets & quick access") {
                Text("Home Screen: touch and hold an empty area, choose Edit → Add Widget, then search for LOCKED IN. The small widget opens Focus; the medium widget also opens Add a task and Feeling check-in.")
                Text("Lock Screen: touch and hold it, choose Customize → Lock Screen, then add the One small start widget. It opens Focus. Widgets only show generic shortcuts, never your tasks, journals, feelings, or setup answers.").font(.footnote).foregroundStyle(.secondary)
                Text("These are shortcuts, not a live timer or Screen Time dashboard. Your existing focus session is preserved when you open it.").font(.footnote).foregroundStyle(.secondary)
            }
        }.navigationTitle("Your settings")
            .task { await refreshStatus() }
            .sheet(isPresented: $setup) { ProfileView().defersQuickAccess() }
            .confirmationDialog("Delete tasks, setup, sessions, journals, favorites, planning preferences, and saved app choices? Protection will stop. Separate local parent rules, PIN, and layout remain.", isPresented: $reset, titleVisibility: .visible) { Button("Delete planning & journal data", role: .destructive) {
                if protection.deleteChoices() { store.reset() }
                else { message = protection.message ?? "Protection data could not be removed. Please try again."; protection.message = nil }
            } }
            .confirmationDialog("Delete your setup answers? Tasks and session ratings will stay.", isPresented: $clearProfile, titleVisibility: .visible) { Button("Delete setup answers", role: .destructive) { store.update { $0.profile = nil; $0.setupDismissed = true } } }
            .confirmationDialog("Delete all journal entries and feeling check-ins on this device? Exported copies will stay.", isPresented: $clearJournal, titleVisibility: .visible) { Button("Delete journal & feelings", role: .destructive) { store.update { $0.journal = [] } } }
            .alert("LOCKED IN", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("OK") { message = nil } } message: { Text(message ?? "") }
    }
    private func setEncouragement(_ enabled: Bool) {
        if !enabled { if store.update({ $0.wellbeing.dailyEncouragement = false }) { store.refreshReminders() }; return }
        enablingEncouragement = true
        Task {
            defer { enablingEncouragement = false }
            do {
                guard try await Notifications.enable() else { message = "Notifications are off. You can allow them in iOS Settings; journaling and focus still work without them."; await refreshStatus(); return }
                if store.update({ $0.wellbeing.dailyEncouragement = true }) { store.refreshReminders() }
                await refreshStatus()
            } catch { message = "Encouragement could not be enabled. \(error.localizedDescription)" }
        }
    }
    private func refreshStatus() async {
        let settings = await Notifications.center.notificationSettings()
        switch settings.authorizationStatus { case .authorized, .provisional, .ephemeral: notificationStatus = "Enabled"; case .denied: notificationStatus = "Off in iOS Settings"; default: notificationStatus = "Not enabled" }
    }
    private func configuredURL(_ key: String) -> URL? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: key) as? String, let url = URL(string: raw), url.scheme == "https", url.host != nil else { return nil }; return url
    }
}
struct UsageGuideView: View {
    var body: some View {
        Form {
            Section("One small start") {
                Text("1. Plan: add one task and its first small step. Add a course, deadline, or study day only if it helps.")
                Text("2. Focus: choose a task and a duration you can manage. You can adjust your next session after trying it.")
                Text("3. Check in, if you want: rate the time fit or write a feeling or journal entry. Every check-in is optional.")
            }
            Section("After an interruption") {
                Text("Return to Focus and check your session before continuing. Stop or finish it if needed, then choose one small next step and start again. A timer ending does not prove a task is complete.")
            }
            Section("Optional reminders & protection") {
                Text("Reminders need notification permission. Choose which reminders you want in Settings; iOS can delay or silence them. Keep another record of important deadlines.")
                Text("Protect uses optional Screen Time access to restrict chosen whole apps, categories, or websites. It cannot block only a feature such as Reels. Use Stop protection to remove this app's restrictions, or revoke access in iOS Settings. Check that protection has ended; enforcement and expiry depend on iOS.")
                Text("Task first: choose an open task, then block until you mark it done and save a completion note, HTTPS link, or screenshot/photo. This records your report; it does not independently verify your work or connect to Duolingo. A free Stop control and 24-hour safety end can release the block without completion.")
                Text("Timed protection is a separate 15/30/60-minute window. Pausing or finishing the focus timer does not change protection. When a timer ends, choose whether to record task completion separately.")
                Text("Permissions are optional. Planning, manual capture, and focus remain available without notification or Screen Time access.")
            }
            Section("Teens and parent settings") {
                Text("Intended US audience: ages 13+. Teen layout (13–16) uses simpler steps and skips sensitive setup questions. Under 18, review the guidance and optional permissions with a parent or guardian. Layout and local PIN controls do not verify age or guardian identity.")
                Text("Parent settings can cap session/block durations and protect app-choice changes. They do not share journals, screenshots, or usage with a parent. Stop/Clear remains available; iOS Family Sharing and system Screen Time are separate.")
            }
            Section("Say what you need") {
                Text("Optional natural-language capture uses Apple's on-device model on iOS 26 or later when your hardware, language, region, Apple Intelligence settings, and downloaded model support it.")
                Text("The model can misunderstand your intent or dates. Review and edit the proposed action, dates, and details before confirming. It cannot save or start an action for you. If unavailable, choose an editor and enter the details manually.")
                Text("Keyboard Dictation is a separate Apple feature. Its audio processing depends on your device and settings and is not guaranteed to remain on-device.")
            }
            Section("Keep control of your data") {
                Text("App data stays locally on this device. Export a backup before uninstalling the app or replacing your device; this app's private data is excluded from device and cloud backup.")
                Text("Backups are password-encrypted by default. A readable JSON copy is an explicit alternative. Private setup, journals, feelings, favorites, and completion records/screenshots are excluded by default. Keep your backup password safe; we cannot recover it.")
                Text("Import replaces local planning data after confirmation. Deleting data in the app does not erase files you previously exported or copies held by recipients.")
            }
            Section("Use responsibly") {
                Text("Use LOCKED IN lawfully and follow your school or workplace rules. Enter your own content or content you are authorized to use, and respect other people's privacy and intellectual property. A song link does not give permission to copy lyrics, artwork, or recordings.")
                Text("This is a productivity tool, not medical advice, diagnosis, treatment, or emergency monitoring. Entries are not monitored for distress or emergencies. Do not rely on the app for urgent help, medical decisions, or safety-critical tasks.")
                Text("The app does not guarantee productivity, health outcomes, accurate AI interpretation, or uninterrupted availability. Review suggestions and keep your own judgment.")
            }
            Section("Terms & support") {
                Text("These usage terms cover the native iOS app. They do not limit any consumer rights or remedies that applicable law does not allow you to waive. Features and availability may change; the app does not certify that your use meets a particular legal, school, or workplace requirement.")
                NavigationLink("Feedback & reports") { FeedbackView() }
                Text("For support, describe the issue without sending private setup answers, journal text, or completion evidence. Updated October 20, 2026.").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Usage guide & terms")
        .navigationBarTitleDisplayMode(.inline)
    }
}
enum PrivacyPolicy {
    static let text = """
    Effective date: October 20, 2026

    Developer: Harsh Kapil Vyas
    Support and privacy contact: harshkapilvyas@gmail.com

    Your data is yours.

    Audience and collection boundary
    The intended US release is for ages 13 and older, including teens. Teen layout is a local interface preference for ages 13–16, not verified age. Seventeen-year-olds are still minors. The app does not request a birth date, parent email, identity document, or account. There is no app-owned server, analytics, advertising, tracking, automatic crash uploader, or cloud-AI connection. No planner, health/setup, journal, proof, usage, or parent-control data is automatically sent to the developer. The exception is a feedback or technical-support message you deliberately send; distribution platforms, email providers, and tapped websites have the separate handling explained below.

    The native iOS version of LOCKED IN works without an account. We do not collect, upload, sell, or use your tasks, setup answers, or focus history for advertising. This version has no analytics, advertising, tracking SDKs, cloud AI requests, or server sync. Optional natural-language capture uses Apple’s on-device model on supported devices.

    What stays on your device
    Task titles and steps, optional course labels and task categories, deadlines, chosen study days, reminders, focus sessions, time ratings, optional setup answers, journal text, feeling check-ins, and reminder/display preferences are stored in the app's private Application Support directory. Course labels, deadlines, and study days are included with tasks in normal exports. Setup may include your own descriptions of neurotype, diagnosis status, medication experience, goals, and everyday feelings. Every setup question, journal prompt, and feeling check-in is optional. These answers are not a diagnosis or medical record verified by us. Saved journal entries are not analyzed or scored. Only a request you explicitly submit to Say what you need is processed by the optional on-device model. Feelings do not change timer recommendations. This version does not connect to Gmail, calendars, school portals, or a cross-device sync service.

    Completion records and selected photos
    You can save a task completion record containing this device's date/time, a note of up to 1,000 characters, an optional HTTPS link, and an optional selected screenshot/photo. These are your own reports, not independent verification of completed work. A timer ending does not complete a task or create proof. Reopening a task preserves earlier records as previous completions. The app does not fetch or analyze a linked page, perform OCR, send records to AI, or connect to Duolingo. A link opens its destination only when you tap it, under that site's policies.

    Apple's photo picker supplies the item you select. The app saves a normalized JPEG copy, with source location/camera metadata discarded, at up to 1,600 pixels on its longest side and 750 KB per image; saved image bytes across records are limited to 8 MB. The copy stays in the protected local state file. The app does not modify or delete your original photo. Apple may retrieve a selected item according to your photo/iCloud settings. Completion records, including images, are excluded from normal exports unless you enable their separate inclusion switch.

    Keyboard dictation
    Voice input shortcuts focus a text field so you can use Apple's keyboard Dictation. LOCKED IN does not record or store audio and does not make its own speech service requests. Apple controls Dictation availability and audio processing according to your device, language, and settings; processing is not guaranteed to stay on the device. The resulting text remains editable and follows the same save, export, and deletion controls as typed text. Say what you need can interpret natural speech with Apple’s on-device Foundation Models framework on iOS 26 or later when Apple Intelligence and the model are available. Only your current request, your optional action choice, the current local date/time/time zone, and replies to clarifying questions are supplied to that model when you tap Figure out what I mean or Use my answer. Saved tasks, setup/medication answers, journal history, music favorites, and Screen Time data are not supplied. Requests are not sent to our server, ChatGPT, or another cloud AI service. The model proposes editable task, focus, or journal details and may ask a clarifying question; it cannot save or execute actions. AI can misunderstand dates or intent. Nothing is saved or started until you review and confirm. The original request, clarification conversation, and model session are transient and are not stored as separate app history or used for app model training. A confirmed journal draft retains your original words and any clarification conversation for you to review. When the model is unavailable, manual capture preserves your words without interpreting them; choose an editor and set the details yourself. Saved actions use the normal local storage controls.

    Protection and backups
    The working app uses iOS file protection, not a separate user-password vault. Its private planning and selection directories are excluded from device/cloud backup. It does not use CloudKit or automatic sync. Local-only storage means deleting the app or losing your device can lose planning data unless you export it. Someone with access to the unlocked app can read its contents.

    Backup exports are password-encrypted by default with AES-256-GCM and a fresh random salt/nonce, using PBKDF2-HMAC-SHA256 with 600,000 iterations. Your exact password is used locally, is not saved by the app or sent to the developer, and cannot be recovered by us. Use a strong password and share it separately from the file. These are encrypted backup files; there is no end-to-end encrypted messaging or sync service. Encryption does not hide filenames, file sizes, your storage provider's connection metadata, or a file you explicitly export without encryption. A readable JSON alternative is available only when you turn off backup encryption after its warning.

    Local teen layout and parent settings
    Teen layout simplifies planning/focus text, starts with manual capture, and omits diagnosis/medication/self-identification questions from its optional setup. Changing the layout does not erase existing local records. Local parent settings can limit focus/protection durations, allow or disable task-first protection, and protect changes to app choices/rules with a PIN. The PIN verifier, rules, and retry controls stay in this device's Keychain; a protected local marker helps detect unavailable settings. They are not included in planning backups or sent to a parent or developer.

    Parent controls do not create a remote dashboard, share activity, expose a journal/proof feed, verify guardian identity, or prevent the device owner from using iOS settings/uninstalling. Stop/Clear and data controls remain available. Device-owner authentication can reset a forgotten local PIN; that does not prove the person is a parent. Face ID/passcode handling belongs to iOS, and the app never receives biometric templates. Keychain records may survive reinstall. Apple's Family Sharing and system Screen Time controls are separate.
    Your controls
    Edit or delete setup answers in Settings. Read, edit, or delete journal entries in Journal; delete all journal/feeling history in Settings. Edit or delete completion records from a task's Finished work history; deleting a record leaves the task's completion status unchanged. Deleting a task removes its attached records. Delete planning & journal data removes tasks, completion records/images, sessions, planning preferences, setup, and journals from this app; separate local parent rules, PIN, and layout remain. Export lets you save a password-encrypted file by default, or a deliberately chosen readable JSON copy. Setup, journal/feeling/favorite data, and completion records/images are excluded by default, with separate opt-in switches. Including setup or journals does not include completion records. If you include private data in a readable file, or give someone both an encrypted file and its password, that provider or recipient can read it under their policies. An encrypted file alone protects its contents but not storage metadata. We do not receive it. Previously exported files and original photos are not deleted by an in-app reset. Exports of an unreadable original saved file contain whatever was originally stored; this recovery option is not redacted.

    Import
    Import is an explicit action that replaces local data with a native app backup. The app validates the format, accepts native backup versions 1–6, does not resume imported timers, and disables imported daily encouragement until you enable it yourself. Current exports use version 6; older builds cannot read them. Browser/desktop exports use a different format. The imported file remains wherever you originally saved it. Encrypted imports need the password before format validation and replacement confirmation. A wrong password or invalid file does not replace current planning data. Planning import/reset does not remove separate local parent rules or PINs.

    Notifications
    Notification permission is requested only when you choose Enable notifications or turn on daily encouragement. Local reminders use generic text and never include task titles, setup answers, journal text, or feelings. Optional daily encouragement rotates original lines at your chosen local time and tone, using quiet notifications without sound. Its content is never selected from private journal or feeling data. Turn encouragement off in the app or all notifications off in iOS Settings. No remote push server or push token is used. Separate switches control focus-finish and saved-task reminders. Sounds default off and can be enabled for those reminders; daily encouragement always stays quiet. Tapping a reminder opens the relevant focus, plan, or feeling check-in screen. No banner is shown while this app is open.

    Widgets
    Home Screen and Lock Screen widgets show generic navigation shortcuts only. The widget extension does not read your tasks, journals, feelings, setup answers, or music favorites, and does not make network requests. Opening a shortcut does not save data or start a timer automatically. Add or remove widgets through iOS customization.

    Optional Screen Time checks and blocking
    Screen Time permission is requested only when you tap Enable Screen Time access in Protect. Apple maintains the underlying activity information. Check today displays Apple-provided activity for your chosen apps and websites inside a private Device Activity Report extension. That extension does not share a container with the app, save a report, make network requests, or supply usage to AI or the local learner. Opening a report is an on-demand check; it is not a continuously updated counter. Apple can delay or return no data, and available iPhone/iPad activity can differ from device-wide totals.

    Saved app, category, and website choices are opaque Apple tokens in a separate protected local file, excluded from backup. The current block identifier, start/end time, time zone, lifecycle state, and optional linked task identifier are shared with the Device Activity Monitor extension so it can clear this app's restrictions. This shared file is protected after the device's first unlock and excluded from backup; it contains no task text, completion notes/images/links, usage history, journals, setup answers, or feelings. App choices and protection windows are not included in exports or restored from imports. Import replaces planning data, so a task-first window is reconciled against the resulting tasks rather than restored from the backup.

    Task first mode normally unlocks when its linked task is marked done and has a current, unreopened completion record containing a note, link, or image. This is user-supplied proof, not independently checked work. Timed mode instead uses a separate 15/30/60-minute window. Focus timer expiry alone does not satisfy task-first proof or change a timed window. Task-first protection also has a 24-hour safety end, and free Stop protection/Clear this app's blocks controls remain available without completing the task. Removing a protected task or losing required protection state can also clear this app's restrictions as recovery. Stop does not mark a task complete. Delete saved app choices stops protection and removes choices; Delete all local data also removes them. Revoke Screen Time access in iOS Settings at any time. Callback delivery, enforcement, and expiry depend on iOS; exact cleanup with the app closed is not guaranteed. This is not an unbreakable lock or a Reels-only filter.

    Focus timing
    While the process remains alive, a continuous clock limits the countdown so changing the wall clock backward cannot extend it. After relaunch, the app uses its saved wall-clock deadline, so clock changes can affect restored timing. Expiry makes a session ready for a check-in; it does not verify work or mark a task done. Notifications and Screen Time callbacks are controlled by iOS.

    Visual preferences
    A faint decorative background palette reflects your last saved feeling. It is not a measurement or treatment. Gentle movement can be disabled in Settings and stops during focus sessions, while the app is inactive, or when Reduce Motion is enabled.

    External links and support
    Favorite songs are titles, artists, optional notes, and optional Spotify/Apple Music links entered by you. They stay on this device and are excluded from exports unless you enable the journal/feelings/favorites switch. Edit or delete them in Favorite songs, or delete all local data in Settings. The app does not fetch metadata, artwork, lyrics, audio, or account information. A tapped link opens the named service under its own policies. Links do not include your notes or ratings. Apple Music is a trademark of Apple Inc. Spotify is a trademark of Spotify AB. LOCKED IN is independent and is not sponsored or endorsed by either service.

    Optional music check-ins save only your own before/after ratings and any note you write, using the same local storage, export, and deletion controls as journals. The app does not connect to Spotify accounts, read listening history, record music playback, or analyze songs or infer emotion. Open Spotify is an external link you choose to tap; Spotify handles the resulting visit under its own policies. No feelings, notes, or setup answers are included in that link. A difference between ratings does not establish that music caused a change.

    Research and public privacy links open only when you tap them. Their websites receive connection information according to their own policies. No private notes or ratings are added to those links.

    Optional feedback and technical support
    Feedback & reports is a local composer, not an upload endpoint. Its age-range choice has no default and is not saved or included in the draft. Under-13 users are directed to adult-led support with a generic technical issue; the form does not accept their report. The most restrictive disclosed band stays in session memory, so changing the form answer cannot loosen its restrictions. Users 13–17 can prepare technical bug reports; optional product-idea collection is available only for a self-reported adult. These choices are not age verification, a contract, or verified parental consent.

    The composer previews the fixed support recipient, subject, and text you type. You must review it and choose Open email draft. Nothing is automatically attached: no tasks, journals, screenshots, proof, logs, device identifiers, or age range. Your email app/provider may add your sender name/address and sync a draft before you send it. The developer receives a support message if you send it, including what you write and ordinary email metadata. Email is not end-to-end encrypted by LOCKED IN. Do not send health details, child names, other people's private information, passwords, or backups.

    Support information is used to handle the request, not advertising, user profiling, or training an AI model. Ask for access or deletion through the support address above; in-app deletion cannot remove email already sent. Retention depends on resolving the request, necessary legal/security records, and the email provider's handling of deleted messages/backups. A specific operational retention schedule and incident procedure must be adopted and verified before public launch; these are not automated by the app. Ongoing product research or new data collection would require a separate review and any applicable permission.

    Distribution and platform diagnostics
    Apple distribution is separate from app-owned collection. TestFlight automatically shares crash reports and can provide tester/usage information to the developer. App Store diagnostic/usage sharing follows Apple's settings and practices. The app cannot turn these into its per-message report approval. There is no claim of zero platform diagnostics. A browser-hosted copy also exposes ordinary connection metadata to its host; an offline copy avoids requests to a hosting server. These boundaries must remain visible in the release you use.

    No clinical decisions
    This is a productivity tool, not a medical device or diagnostic service. It does not recommend medication, interpret interactions, or establish why caffeine, meals, or exercise make you feel a certain way. Check with a qualified clinician before making medical decisions. The duration learner uses your explicit time ratings and task context, not health answers.

    Changes
    Any future network, AI, or sync feature will need an updated policy and clear disclosure before your data leaves this device. This policy applies to the native iOS app. The browser/desktop guide separately explains browser storage, hosted connection metadata, and deliberate external links. The current desktop app has no cloud-AI connection.
    """
}
struct PrivacyView: View {
    var body: some View { Page { Text("Your data is yours.").font(.largeTitle.bold()); Text(PrivacyPolicy.text).textSelection(.enabled) }.navigationTitle("Privacy policy").navigationBarTitleDisplayMode(.inline) }
}
struct EvidenceView: View {
    var body: some View { Page {
        Text("Built with care.\nHonest about limits.").font(.largeTitle.bold())
        Card { Text("Planning support, not a diagnosis").font(.headline); Text("ADHD and twice-exceptionality do not describe one universal experience. This app asks how you describe yourself and what support you want. Its questionnaire is not a validated screening instrument.") }
        Card { Text("Medication and daily feelings").font(.headline); Text("People's medication benefits and side effects vary. Caffeine, meals, and movement answers record your observations without proving cause or predicting interactions. Do not use the app to change treatment.") }
        Card { Text("Product choices are hypotheses").font(.headline); Text("Small first actions, adjustable timers, and a gentle return after distraction are design choices. This app has not been clinically evaluated and does not claim to treat ADHD.") }
        Link("NICE: ADHD recommendations", destination: URL(string: "https://www.nice.org.uk/guidance/ng87/chapter/recommendations")!)
        Link("NIMH: ADHD information", destination: URL(string: "https://www.nimh.nih.gov/health/topics/attention-deficit-hyperactivity-disorder-adhd")!)
        Text("The project includes a fuller research review and source notes. Evidence changes; clinical decisions belong with your clinician.").font(.footnote).foregroundStyle(.secondary)
    }.navigationTitle("Research & limits").navigationBarTitleDisplayMode(.inline) }
}
