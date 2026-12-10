import SwiftUI
import Security
import LocalAuthentication
import CommonCrypto

enum FamilyLayout: String, Codable, CaseIterable {
    case teen, standard
    var label: String { self == .teen ? "Teen layout · 13–16" : "Standard" }
}
struct LocalFamilyRules: Codable, Equatable {
    var focusMinutes = 25
    var protectionMinutes = 30
    var taskFirstAllowed = false
    static let unrestricted = LocalFamilyRules(focusMinutes: 120, protectionMinutes: 1440, taskFirstAllowed: true)
    var valid: Bool {
        [5, 10, 15, 25, 45, 60, 120].contains(focusMinutes) && [15, 30, 60, 1440].contains(protectionMinutes)
            && (!taskFirstAllowed || protectionMinutes == 1440)
    }
}
enum FamilyEditScope: Equatable { case rules, pin, appSelection }
struct FamilyEditAuthorization { fileprivate let id: UUID }

private enum FamilyPINStore {
    struct Record: Codable {
        var credentialID = UUID(); var salt: Data; var verifier: Data
        var rules = LocalFamilyRules(); var failedAttempts = 0; var retryAt: Date?
    }
    static var query: [String: Any] { [kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.harshkapilvyas.lockedin.local-family", kSecAttrAccount as String: "local-parent-controls"] }
    static func read() throws -> Record? {
        var request = query; request[kSecReturnData as String] = true; request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data, data.count < 16384 else { throw failure("Local controls could not be opened. Use device-owner recovery in Settings.") }
        let record = try JSONDecoder().decode(Record.self, from: data)
        guard record.salt.count == 16, record.verifier.count == 32, record.rules.valid,
            record.failedAttempts >= 0, record.failedAttempts <= 1_000_000,
            record.retryAt.map({ $0.timeIntervalSince1970.isFinite }) ?? true else { throw failure("Local controls need device-owner recovery.") }
        return record
    }
    static func write(_ record: Record) throws {
        let values: [String: Any] = [kSecValueData as String: try JSONEncoder().encode(record),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            var item = query; values.forEach { item[$0.key] = $0.value }
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw failure("The local PIN could not be saved securely.") }
        } else if status != errSecSuccess { throw failure("Local controls could not be saved. Previous rules remain in place.") }
    }
    static func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw failure("Local controls could not be removed.") }
    }
    static func make(_ pin: String, rules: LocalFamilyRules) throws -> Record {
        guard pin.count == 6, pin.allSatisfy({ $0.isASCII && $0.isNumber }) else { throw failure("Choose a six-digit local PIN.") }
        var salt = Data(count: 16)
        guard salt.withUnsafeMutableBytes({ SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }) == errSecSuccess else { throw failure("A secure PIN could not be prepared.") }
        return Record(salt: salt, verifier: try derive(pin, salt: salt), rules: rules)
    }
    static func derive(_ pin: String, salt: Data) throws -> Data {
        var output = Data(count: 32)
        let status = output.withUnsafeMutableBytes { destination in salt.withUnsafeBytes { source in pin.utf8CString.withUnsafeBufferPointer { password in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password.baseAddress, pin.utf8.count,
                source.bindMemory(to: UInt8.self).baseAddress, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                120_000, destination.bindMemory(to: UInt8.self).baseAddress, 32)
        } } }
        guard status == kCCSuccess else { throw failure("The local PIN could not be checked.") }; return output
    }
    static func equal(_ a: Data, _ b: Data) -> Bool { a.count == b.count && zip(a, b).reduce(UInt8(0), { $0 | ($1.0 ^ $1.1) }) == 0 }
    static func failure(_ text: String) -> NSError { NSError(domain: "LocalFamilyControls", code: 1, userInfo: [NSLocalizedDescriptionKey: text]) }
}

@MainActor final class FamilyPreferences: ObservableObject {
    static let shared = FamilyPreferences()
    @Published private(set) var layout = FamilyLayout.standard
    @Published private(set) var controlsEnabled = false
    @Published private(set) var ready = true
    @Published private(set) var rules = LocalFamilyRules.unrestricted
    @Published private(set) var retryAt: Date?
    @Published var notice: String?
    private struct Preferences: Codable { var layout: FamilyLayout; var controlsConfigured: Bool }
    private struct Ticket { var scope: FamilyEditScope; var credentialID: UUID; var issued: ContinuousClock.Instant }
    private var tickets: [UUID: Ticket] = [:]
    private var configuredMarker = false
    private var preferencesUnreadable = false
    private var knownControls = false
    private var retryDeadline: ContinuousClock.Instant?
    private let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("LockedInFamily", isDirectory: true).appendingPathComponent("preferences.json")
    var isTeen: Bool { layout == .teen }
    var focusCap: Int { controlsEnabled ? rules.focusMinutes : 120 }
    var protectionCap: Int { controlsEnabled ? rules.protectionMinutes : 1440 }
    var allowsTaskFirst: Bool { (!controlsEnabled || ready) && (!controlsEnabled || (rules.taskFirstAllowed && rules.protectionMinutes >= 1440)) }
    var restrictionMessage: String { controlsEnabled && !ready ? "Local parent controls could not be verified. Recover them in Settings before starting a new session. Stop and your private data remain available." : "Local parent controls limit this new session. Review them together in Settings." }
    private init() {
        do {
            if FileManager.default.fileExists(atPath: file.path) {
                let value = try JSONDecoder().decode(Preferences.self, from: Data(contentsOf: file))
                layout = value.layout; configuredMarker = value.controlsConfigured
            }
        } catch { preferencesUnreadable = true; configuredMarker = true; controlsEnabled = true; ready = false; notice = error.localizedDescription; return }
        do { _ = try currentRecord() }
        catch { controlsEnabled = configuredMarker || knownControls; ready = false; notice = error.localizedDescription }
    }
    func refresh() {
        do {
            if FileManager.default.fileExists(atPath: file.path) {
                let value = try JSONDecoder().decode(Preferences.self, from: Data(contentsOf: file))
                layout = value.layout; configuredMarker = value.controlsConfigured; preferencesUnreadable = false
            } else if preferencesUnreadable {
                throw FamilyPINStore.failure("Local control preferences could not be recovered. Use device-owner recovery in Settings.")
            }
            _ = try currentRecord(); notice = nil
        } catch { controlsEnabled = configuredMarker || knownControls || preferencesUnreadable; ready = false; notice = error.localizedDescription }
    }
    private func persistPreferences(configured: Bool) throws {
        let directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        var url = directory; var values = URLResourceValues(); values.isExcludedFromBackup = true; try url.setResourceValues(values)
        try JSONEncoder().encode(Preferences(layout: layout, controlsConfigured: configured)).write(to: file, options: [.atomic, .completeFileProtection])
        configuredMarker = configured
        preferencesUnreadable = false
    }
    private func currentRecord() throws -> FamilyPINStore.Record? {
        do {
            let record = try FamilyPINStore.read()
            if record == nil && (configuredMarker || knownControls) { throw FamilyPINStore.failure("The local PIN is missing. Changes are paused until device-owner recovery.") }
            if record != nil { knownControls = true }
            controlsEnabled = record != nil; rules = record?.rules ?? .unrestricted; retryAt = record?.retryAt; ready = true
            return record
        } catch { controlsEnabled = configuredMarker || knownControls || preferencesUnreadable; ready = false; throw error }
    }
    func setLayout(_ value: FamilyLayout) {
        let previous = layout; layout = value
        do { try persistPreferences(configured: configuredMarker || controlsEnabled) }
        catch { layout = previous; notice = "The layout could not be saved. Try again." }
    }
    func allowsFocus(minutes: Int) -> Bool { (!controlsEnabled || ready) && (1...focusCap).contains(minutes) }
    func allowsProtection(minutes: Int, taskFirst: Bool) -> Bool {
        (!controlsEnabled || ready) && minutes > 0 && minutes <= protectionCap && (!taskFirst || allowsTaskFirst)
    }
    func verify(_ pin: String, scope: FamilyEditScope) throws -> FamilyEditAuthorization {
        guard var record = try currentRecord() else { throw FamilyPINStore.failure("No local parent PIN is configured.") }
        guard (record.retryAt.map { Date() >= $0 } ?? true), (retryDeadline.map { ContinuousClock.now >= $0 } ?? true) else { throw FamilyPINStore.failure("Too many attempts. Wait until \(record.retryAt?.formatted(date: .omitted, time: .standard) ?? "the retry time") and try again.") }
        let verifier = try FamilyPINStore.derive(pin, salt: record.salt)
        guard FamilyPINStore.equal(verifier, record.verifier) else {
            record.failedAttempts = min(1_000_000, record.failedAttempts + 1)
            let delay: Double = record.failedAttempts >= 15 ? 3600 : record.failedAttempts >= 10 ? 900 : record.failedAttempts >= 5 ? 60 : 0
            record.retryAt = delay > 0 ? Date().addingTimeInterval(delay) : nil
            retryDeadline = delay > 0 ? ContinuousClock.now.advanced(by: .seconds(delay)) : nil
            do { try FamilyPINStore.write(record); retryAt = record.retryAt }
            catch { ready = false; throw error }
            throw FamilyPINStore.failure(delay > 0 ? "Incorrect PIN. Attempts are paused until \(record.retryAt!.formatted(date: .omitted, time: .standard))." : "Incorrect PIN. Try again.")
        }
        record.failedAttempts = 0; record.retryAt = nil; try FamilyPINStore.write(record); retryAt = nil; retryDeadline = nil
        let id = UUID(); tickets[id] = Ticket(scope: scope, credentialID: record.credentialID, issued: .now)
        return FamilyEditAuthorization(id: id)
    }
    private func allowed(_ authorization: FamilyEditAuthorization?, scope: FamilyEditScope) throws -> FamilyPINStore.Record? {
        let record = try currentRecord()
        guard let record else { return nil }
        guard let authorization, let ticket = tickets[authorization.id], ticket.scope == scope,
            ticket.credentialID == record.credentialID, ticket.issued.duration(to: .now) < .seconds(300) else {
            throw FamilyPINStore.failure("Parent access expired. Close this edit and enter the PIN again.")
        }
        return record
    }
    func authorizeSelectionEdit(_ authorization: FamilyEditAuthorization?) -> Bool {
        // Optional parent controls cannot disable ordinary app choices on a new
        // installation whose Keychain is unavailable. A known setup never bypasses.
        if !controlsEnabled && !configuredMarker && !knownControls && !preferencesUnreadable { return true }
        do { _ = try allowed(authorization, scope: .appSelection); if let authorization { tickets.removeValue(forKey: authorization.id) }; return true }
        catch { notice = error.localizedDescription; return false }
    }
    func saveRules(_ value: LocalFamilyRules, authorization: FamilyEditAuthorization?) throws {
        guard value.valid else { throw FamilyPINStore.failure("Task-first protection needs the 24-hour safety cap. Choose that cap or turn Task first off.") }
        guard var record = try allowed(authorization, scope: .rules) else { throw FamilyPINStore.failure("Set a parent PIN before saving rules.") }
        record.rules = value; record.credentialID = UUID(); try FamilyPINStore.write(record)
        rules = value; tickets.removeAll(); try persistPreferences(configured: true)
    }
    func setPIN(_ pin: String, authorization: FamilyEditAuthorization? = nil, recovering: Bool = false) async throws {
        let previous: FamilyPINStore.Record?
        if recovering {
            let context = LAContext(); context.localizedCancelTitle = "Cancel"
            guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Recover this device's local parent-control PIN. This does not verify a parent or guardian.") else { throw FamilyPINStore.failure("Device-owner verification did not finish.") }
            previous = try? FamilyPINStore.read()
        } else if controlsEnabled { previous = try allowed(authorization, scope: .pin) }
        else { previous = try currentRecord(); guard previous == nil else { throw FamilyPINStore.failure("Enter the current parent PIN first.") } }
        let record = try FamilyPINStore.make(pin, rules: previous?.rules ?? LocalFamilyRules())
        try FamilyPINStore.write(record); knownControls = true; controlsEnabled = true; ready = true; rules = record.rules; retryAt = nil; retryDeadline = nil; tickets.removeAll()
        try persistPreferences(configured: true)
    }
    func removeControls(authorization: FamilyEditAuthorization?) throws {
        _ = try allowed(authorization, scope: .rules)
        try persistPreferences(configured: false); try FamilyPINStore.remove()
        knownControls = false; controlsEnabled = false; ready = true; rules = .unrestricted; retryAt = nil; retryDeadline = nil; tickets.removeAll()
    }
}

struct ParentEditGate<Content: View>: View {
    @EnvironmentObject private var family: FamilyPreferences
    let scope: FamilyEditScope
    let title: String
    let content: (FamilyEditAuthorization?) -> Content
    @State private var pin = ""
    @State private var authorization: FamilyEditAuthorization?
    @State private var notice: String?
    @Environment(\.dismiss) private var dismiss
    init(scope: FamilyEditScope, title: String, @ViewBuilder content: @escaping (FamilyEditAuthorization?) -> Content) {
        self.scope = scope; self.title = title; self.content = content
    }
    var body: some View {
        Group {
            if !family.controlsEnabled || (family.ready && authorization != nil) { content(authorization) }
            else {
                NavigationStack { Form {
                    Section("Local parent access") {
                        Text("Enter the six-digit PIN for this edit. It does not give access to journals, evidence, or activity history.")
                        SecureField("Local parent PIN", text: $pin).keyboardType(.numberPad).privacySensitive()
                        Button("Continue") {
                            do { authorization = try family.verify(pin, scope: scope); pin = "" }
                            catch { notice = error.localizedDescription; pin = "" }
                        }.disabled(pin.count != 6 || !family.ready)
                        if let notice { Text(notice).foregroundStyle(.red) }
                        if !family.ready { Text("The saved PIN is unavailable. Use Recover local controls in Settings. Stop protection and your private data remain available.") }
                    }
                }.navigationTitle(title).toolbar { Button("Cancel") { dismiss() } } }
            }
        }
        .onChange(of: pin) { _, value in let cleaned = String(value.filter { $0.isASCII && $0.isNumber }.prefix(6)); if value != cleaned { pin = cleaned } }
    }
}

struct FamilySettingsView: View {
    @EnvironmentObject private var family: FamilyPreferences
    private enum Edit: String, Identifiable { case setup, rules, pin, recovery; var id: String { rawValue } }
    @State private var edit: Edit?
    var body: some View {
        Section("Layout & local family controls") {
            Picker("Layout", selection: Binding(get: { family.layout }, set: family.setLayout)) {
                ForEach(FamilyLayout.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Text("Stored only on this device. Teen layout keeps planning simple.").font(.footnote).foregroundStyle(.secondary)
            if family.controlsEnabled {
                Text(family.ready ? "Local parent controls are on." : "Local parent controls need recovery.")
                Button("Edit parent rules") { edit = .rules }
                Button("Change local parent PIN") { edit = .pin }
            } else if family.ready {
                Button("Set up local parent controls") { edit = .setup }
            } else {
                Text("Local parent controls are unavailable. No setup is recorded on this installation; ordinary focus and planning still work.").font(.footnote).foregroundStyle(.secondary)
                Button("Retry secure storage") { family.refresh() }
            }
            Text("Local only. Stop/Clear and your private entries stay available.").font(.footnote).foregroundStyle(.secondary)
            DisclosureGroup("How local controls work") {
                Text("This layout preference does not collect a date of birth, verify age, create an account, or notify a parent. Teen layout starts with manual task entry.").font(.footnote).foregroundStyle(.secondary)
                Text("A parent or guardian can set a local PIN, limits for new focus/protection sessions, and whether Task first is allowed. Changing rules or blocked-app choices needs the PIN for that edit.").font(.footnote).foregroundStyle(.secondary)
                Text("No parent dashboard, journal/evidence access, activity sharing, or remote monitoring is added. Free Stop/Clear, data deletion/export, journals, and proof stay available. Limits apply to new sessions.").font(.footnote).foregroundStyle(.secondary)
                Text("Apple Family Sharing and Screen Time are separate. A device owner can revoke access or uninstall the app. Recovery uses this device's biometrics/passcode, not proof of guardian identity. PIN settings may survive reinstall and remain separate from planning imports/resets.").font(.footnote).foregroundStyle(.secondary)
                if family.controlsEnabled { Button("Recover local controls with this device") { edit = .recovery } }
                if let notice = family.notice { Text(notice).font(.footnote).foregroundStyle(.red) }
            }
        }
        .sheet(item: $edit) { selected in
            switch selected {
            case .setup: FamilyPINEditor(recovering: false, authorization: nil).defersQuickAccess()
            case .recovery: FamilyPINEditor(recovering: true, authorization: nil).defersQuickAccess()
            case .pin: ParentEditGate(scope: .pin, title: "Change local PIN") { FamilyPINEditor(recovering: false, authorization: $0) }.defersQuickAccess()
            case .rules: ParentEditGate(scope: .rules, title: "Parent rules") { FamilyRulesEditor(authorization: $0) }.defersQuickAccess()
            }
        }
    }
}

private struct FamilyPINEditor: View {
    @EnvironmentObject private var family: FamilyPreferences
    @Environment(\.dismiss) private var dismiss
    let recovering: Bool
    let authorization: FamilyEditAuthorization?
    @State private var pin = ""
    @State private var repeated = ""
    @State private var busy = false
    @State private var notice: String?
    var body: some View {
        NavigationStack { Form {
            Section("Choose a six-digit local PIN") {
                SecureField("New PIN", text: $pin).keyboardType(.numberPad).privacySensitive()
                SecureField("Repeat new PIN", text: $repeated).keyboardType(.numberPad).privacySensitive()
                Text("Remember it together. Only a protected verifier is saved on this device. The PIN is not sent anywhere or synced.").font(.footnote).foregroundStyle(.secondary)
            }
            if recovering { Section("Device-owner recovery") { Text("The system will require biometrics or the device passcode. This replaces the local PIN. Readable limits stay in place; otherwise defaults are focus 25 minutes, timed protection 30 minutes, Task first off. This does not verify guardian identity or reveal private entries.") } }
            if let notice { Section { Text(notice).foregroundStyle(.red) } }
            Button(busy ? "Checking…" : recovering ? "Verify device owner & replace PIN" : "Save local PIN") {
                busy = true
                Task { do { try await family.setPIN(pin, authorization: authorization, recovering: recovering); pin = ""; repeated = ""; dismiss() }
                    catch { notice = error.localizedDescription }; busy = false }
            }.disabled(busy || pin.count != 6 || pin != repeated || !pin.allSatisfy { $0.isASCII && $0.isNumber })
        }.navigationTitle(recovering ? "Recover local controls" : "Local parent PIN").toolbar { Button("Cancel") { dismiss() }.disabled(busy) } }
    }
}

private struct FamilyRulesEditor: View {
    @EnvironmentObject private var family: FamilyPreferences
    @Environment(\.dismiss) private var dismiss
    let authorization: FamilyEditAuthorization?
    @State private var rules = LocalFamilyRules()
    @State private var notice: String?
    @State private var removing = false
    var body: some View {
        NavigationStack { Form {
            Section("Limits for new sessions") {
                Picker("Focus cap", selection: $rules.focusMinutes) { ForEach([5, 10, 15, 25, 45, 60, 120], id: \.self) { Text("\($0) min").tag($0) } }
                Picker("Protection cap", selection: $rules.protectionMinutes) { ForEach([15, 30, 60, 1440], id: \.self) { Text($0 == 1440 ? "24 hours" : "\($0) min").tag($0) } }
                Toggle("Allow Task first protection", isOn: $rules.taskFirstAllowed)
                Text("Task first needs the 24-hour safety cap. A lower protection cap allows only timed windows within that limit. Stop and Clear always remain available.").font(.footnote).foregroundStyle(.secondary)
            }
            if let notice { Section { Text(notice).foregroundStyle(.red) } }
            Button("Save rules") { do { try family.saveRules(rules, authorization: authorization); dismiss() } catch { notice = error.localizedDescription } }
                .disabled(!rules.valid)
            Button("Remove local parent controls", role: .destructive) { removing = true }
        }.navigationTitle("Local parent rules").toolbar { Button("Cancel") { dismiss() } }
            .onAppear { rules = family.rules }
            .confirmationDialog("Remove this device's local parent PIN and limits? Private entries and Apple Screen Time settings stay as they are.", isPresented: $removing, titleVisibility: .visible) {
                Button("Remove local controls", role: .destructive) { do { try family.removeControls(authorization: authorization); dismiss() } catch { notice = error.localizedDescription } }
            }
        }
    }
}
