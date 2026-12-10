import SwiftUI
import UniformTypeIdentifiers

struct NativeBackupView: View {
    @EnvironmentObject private var store: AppStore
    @State private var includeProfile = false
    @State private var includeJournal = false
    @State private var includeReceipts = false
    @State private var encrypted = true
    @State private var password = ""
    @State private var confirmation = ""
    @State private var importPassword = ""
    @State private var encryptedCandidate: Data?
    @State private var pendingImport: Data?
    @State private var working = false
    @State private var operation: Task<Void, Never>?
    @State private var exporting = false
    @State private var importing = false
    @State private var backup = BackupDocument()
    @State private var message: String?
    var body: some View {
        Form {
            Section("A backup you control") {
                Text("Your planning data stays on this device. A password-encrypted file lets you move a backup without exposing its contents to its storage provider or recipient. Share the password separately.")
                Text("This protects exported files. The working app uses iOS file protection; there is no server sync or encrypted messaging service. Someone using your unlocked app can still read its contents.").font(.footnote).foregroundStyle(.secondary)
            }
            Section("Export") {
                if store.loadBlocked {
                    Text("The original saved file cannot be redacted while unreadable. A recovery export includes whatever private data it contains.").foregroundStyle(.secondary)
                }
                Toggle("Include private setup", isOn: $includeProfile).disabled(store.loadBlocked || working)
                Toggle("Include journals, feelings & favorites", isOn: $includeJournal).disabled(store.loadBlocked || working)
                Toggle("Include completion records & images", isOn: $includeReceipts).disabled(store.loadBlocked || working)
                Toggle("Password-encrypt this backup", isOn: $encrypted).disabled(working)
                if encrypted {
                    SecureField("New backup password (12+ characters)", text: $password).textContentType(.newPassword).privacySensitive()
                    SecureField("Repeat backup password", text: $confirmation).textContentType(.newPassword).privacySensitive()
                    Text("We do not receive or recover this password. Losing it means losing access to this backup. Keep it in your password manager.").font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text("Unencrypted JSON is readable by anyone who gets the file, including a cloud storage provider. Use this only when you deliberately need a readable copy.").foregroundStyle(.red).font(.footnote)
                }
                Button(store.loadBlocked ? "Export recovery file" : "Create backup", action: prepareExport)
                    .disabled(working || (encrypted && (password.unicodeScalars.count < 12 || password != confirmation)))
            }
            Section("Restore") {
                Button("Choose a native backup file") { importing = true }.disabled(working)
                if encryptedCandidate != nil {
                    SecureField("Password for the selected backup", text: $importPassword).textContentType(.password).privacySensitive()
                    Button("Unlock & review backup", action: unlockImport).disabled(working || importPassword.isEmpty)
                    Button("Cancel selected backup") { encryptedCandidate = nil; importPassword = "" }.disabled(working)
                }
                Text("Encrypted and older readable native backups are supported. Web backups use a different format. A wrong password or invalid file leaves your current data and timer unchanged. Replacement requires a separate confirmation. Parent settings and PINs are not in planning backups.").font(.footnote).foregroundStyle(.secondary)
            }
            if working { Section { ProgressView("Protecting your data…") } }
            if let message { Section { Text(message).foregroundStyle(.red) } }
        }
        .navigationTitle("Backup & restore")
        .fileExporter(isPresented: $exporting, document: backup, contentType: .json, defaultFilename: encrypted ? "locked-in-encrypted-backup" : "locked-in-readable-backup") { result in
            if case .failure(let error) = result { message = error.localizedDescription }
            else { includeProfile = false; includeJournal = false; includeReceipts = false }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get(); let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                encryptedCandidate = nil; importPassword = ""; pendingImport = nil
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= BackupEncryption.maxEncryptedBytes else { throw BackupEncryption.Failure.invalidFile }
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                guard data.count <= BackupEncryption.maxEncryptedBytes else { throw BackupEncryption.Failure.invalidFile }
                message = nil
                if BackupEncryption.isEncrypted(data) { encryptedCandidate = data; importPassword = "" }
                else { try reviewImport(data) }
            } catch { message = "Backup not opened. Your data has not changed. \(error.localizedDescription)" }
        }
        .confirmationDialog("Replace local planning data with this backup? Timers will stop. Local parent rules remain.", isPresented: Binding(get: { pendingImport != nil }, set: { if !$0 { pendingImport = nil } }), titleVisibility: .visible) {
            Button("Replace planning data", role: .destructive) {
                if let data = pendingImport { do { try store.importData(data) } catch { message = error.localizedDescription } }
                pendingImport = nil; encryptedCandidate = nil; importPassword = ""
            }
        }
        .onDisappear { operation?.cancel(); password = ""; confirmation = ""; importPassword = ""; encryptedCandidate = nil; pendingImport = nil }
    }
    private func prepareExport() {
        guard !working else { return }
        do {
            let data = try store.export(includeProfile: includeProfile, includeJournal: includeJournal, includeReceipts: includeReceipts)
            let secret = password, protect = encrypted, generation = store.dataGeneration
            guard !protect || secret == confirmation else { throw BackupEncryption.Failure.password }
            working = true; message = nil
            operation = Task { @MainActor in
                do {
                    let output = try await Task.detached(priority: .userInitiated) { protect ? try BackupEncryption.encrypt(data, password: secret) : data }.value
                    guard !Task.isCancelled, generation == store.dataGeneration else { working = false; return }
                    backup = BackupDocument(data: output); password = ""; confirmation = ""; exporting = true
                } catch { if !Task.isCancelled { message = error.localizedDescription } }
                working = false
            }
        } catch { message = error.localizedDescription }
    }
    private func unlockImport() {
        guard !working, let candidate = encryptedCandidate else { return }
        let secret = importPassword, generation = store.dataGeneration
        working = true; message = nil
        operation = Task { @MainActor in
            do {
                let data = try await Task.detached(priority: .userInitiated) { try BackupEncryption.decrypt(candidate, password: secret) }.value
                guard !Task.isCancelled, generation == store.dataGeneration else { working = false; return }
                try reviewImport(data); encryptedCandidate = nil; importPassword = ""
            } catch { if !Task.isCancelled { message = error.localizedDescription } }
            working = false
        }
    }
    private func reviewImport(_ data: Data) throws {
        guard data.count <= AppStore.maxBackupBytes else { throw BackupEncryption.Failure.invalidFile }
        let state = try JSONDecoder().decode(AppState.self, from: data)
        try AppStore.validate(state); pendingImport = data
    }
}

private enum ReportAge: String, CaseIterable { case child = "Under 13", teen = "13–17", adult = "18 or older" }
@MainActor private final class ReportEligibility: ObservableObject {
    static let shared = ReportEligibility()
    @Published private(set) var known: ReportAge?
    func record(_ value: ReportAge) {
        if value == .child { known = .child }
        else if value == .teen, known != .child { known = .teen }
    }
}
struct FeedbackView: View {
    private typealias Age = ReportAge
    @Environment(\.openURL) private var openURL
    @ObservedObject private var eligibility = ReportEligibility.shared
    @State private var age: Age?
    @State private var kind = "Bug report"
    @State private var text = ""
    @State private var reviewed = false
    @State private var notice: String?
    private let recipient = "harshkapilvyas@gmail.com"
    private var effectiveAge: Age? { eligibility.known ?? age }
    private var subject: String { "LOCKED IN — \(effectiveAge == .adult ? kind : "Bug report")" }
    var body: some View {
        Form {
            Section("Optional support") {
                Text("Nothing is sent automatically. No tasks, journals, proof, device logs, or screenshots are attached. Keep health information, passwords, and other people's details out of your message.")
                Picker("Your age range", selection: $age) {
                    Text("Choose an age range").tag(Age?.none)
                    ForEach(Age.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }
                Text("Used only for local support eligibility during this app session. No birth date is requested, saved, or included in the draft; this is not verified age or parental consent. An earlier under-18 answer keeps its protections for this session.").font(.footnote).foregroundStyle(.secondary)
            }
            if effectiveAge == .child {
                Section { Text("This release is for ages 13+. Ask a parent or guardian to describe the general technical problem through adult-led support. They should omit your name, health details, screenshots, and backups.") }
            } else if age != nil, let effectiveAge {
                Section(effectiveAge == .teen ? "Technical help" : "Your message") {
                    if effectiveAge == .adult { Picker("Message type", selection: $kind) { Text("Bug report").tag("Bug report"); Text("Product feedback").tag("Product feedback") } }
                    else { Text("For users under 18, this form is for technical help. Optional product research and idea collection are not enabled.").font(.footnote).foregroundStyle(.secondary) }
                    TextField("Describe the technical issue", text: $text, axis: .vertical).lineLimit(4...12)
                        .onChange(of: text) { _, value in if value.count > 2000 { text = String(value.prefix(2000)) }; reviewed = false }
                }
                Section("Review before opening email") {
                    LabeledContent("To", value: recipient)
                    Text(subject).font(.headline)
                    Text(text.isEmpty ? "Your message will appear here." : text).textSelection(.enabled)
                    Text("Your email app/provider may add your sender name and address and sync drafts. The developer receives the message only if you send it in that app. Email is not end-to-end encrypted by this app. You can request deletion by contacting the same address.").font(.footnote).foregroundStyle(.secondary)
                    Toggle("I reviewed this message and want to open an email draft", isOn: $reviewed)
                    Button("Open email draft") {
                        var parts = URLComponents(); parts.scheme = "mailto"; parts.path = recipient
                        parts.queryItems = [URLQueryItem(name: "subject", value: subject), URLQueryItem(name: "body", value: text)]
                        if let url = parts.url { openURL(url) { accepted in notice = accepted ? "Email app requested. Review the message before sending." : "No email app opened. You can contact \(recipient) with your general technical issue." } }
                    }.disabled(!reviewed || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            if let notice { Section { Text(notice) } }
        }
        .navigationTitle("Feedback & reports")
        .onChange(of: age) { _, value in if let value { eligibility.record(value) }; text = ""; reviewed = false; notice = nil; kind = "Bug report" }
        .onChange(of: kind) { _, _ in reviewed = false }
        .onAppear { if FamilyPreferences.shared.isTeen { eligibility.record(.teen) } }
    }
}
