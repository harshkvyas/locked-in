import SwiftUI
import PhotosUI
import CoreTransferable
import UniformTypeIdentifiers
import ImageIO

// A selected photo is downsampled inside the transfer before its bytes enter app state.
private struct CompletionPhoto: Transferable, Sendable {
    let data: Data
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            let size = try received.file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size > 0, size <= 20_000_000,
                  let source = CGImageSourceCreateWithURL(received.file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1600,
                    kCGImageSourceShouldCacheImmediately: true
                  ] as CFDictionary) else { throw CocoaError(.fileReadTooLarge) }
            for quality in [0.75, 0.55, 0.35] {
                let output = NSMutableData()
                guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { throw CocoaError(.fileReadCorruptFile) }
                // Encode only the raster: source location/camera metadata is not copied.
                CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
                guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileReadCorruptFile) }
                if output.length <= CompletionReceipt.maxImageBytes { return CompletionPhoto(data: output as Data) }
            }
            throw CocoaError(.fileReadTooLarge)
        }
    }
}

struct CompletionEvidenceFields: View {
    @EnvironmentObject private var store: AppStore
    @Binding var note: String
    @Binding var link: String
    @Binding var screenshot: Data?
    @Binding var loading: Bool
    var required: Bool
    @State private var photo: PhotosPickerItem?
    @State private var request = UUID()
    @State private var loadTask: Task<Void, Never>?
    @State private var notice: String?
    var body: some View {
        Section(required ? "Required completion proof" : "Optional completion evidence") {
            TextField("What did you finish?", text: $note, axis: .vertical).lineLimit(2...6)
                .onChange(of: note) { _, value in if value.count > 1000 { note = String(value.prefix(1000)) } }
            TextField("HTTPS evidence link", text: $link).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                .onChange(of: link) { _, value in if value.count > 2048 { link = String(value.prefix(2048)) } }
            PhotosPicker(selection: $photo, matching: .images) { Label("Choose a screenshot or photo", systemImage: "photo") }
            if loading { ProgressView("Preparing your selected image…") }
            if let bytes = screenshot, let image = UIImage(data: bytes) {
                Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 200).accessibilityLabel("Your selected completion evidence")
            }
            if screenshot != nil || loading { Button("Remove image", role: .destructive) { cancelImage(); screenshot = nil; photo = nil } }
            if let notice { Text(notice).foregroundStyle(.red) }
            Text(required ? "Add at least one: a completion note, HTTPS link, or screenshot. Saving it with a completed task unlocks this task's app block." : "For example: a Duolingo lesson result screenshot, a finished document link, or a short note about your work.").font(.footnote).foregroundStyle(.secondary)
            Text("Evidence is supplied by you and is not independently verified. Selected images stay in this app; no upload, OCR, or Duolingo account connection. Links open only when you tap them.").font(.footnote).foregroundStyle(.secondary)
        }
        .onChange(of: photo) { _, value in
            cancelImage(); guard let value else { return }
            let token = request, generation = store.dataGeneration
            loading = true; notice = nil
            loadTask = Task { @MainActor in
                do {
                    guard let selected = try await value.loadTransferable(type: CompletionPhoto.self) else { throw CocoaError(.fileReadCorruptFile) }
                    guard !Task.isCancelled, request == token, store.dataGeneration == generation else { return }
                    screenshot = selected.data; loading = false
                } catch {
                    guard !Task.isCancelled, request == token else { return }
                    loading = false; notice = "Could not prepare that image. Choose an image under 20 MB, crop it, or use a note or link."
                }
            }
        }
        .onDisappear { cancelImage() }
    }
    private func cancelImage() { request = UUID(); loadTask?.cancel(); loadTask = nil; loading = false }
}

struct CompletionEditor: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var protection: ScreenTimeController
    @Environment(\.dismiss) private var dismiss
    let taskID: UUID
    let existing: CompletionReceipt?
    let markDone: Bool
    @State private var note = ""
    @State private var link = ""
    @State private var screenshot: Data?
    @State private var loading = false
    @State private var initialized = false
    @State private var generation: UUID?
    @State private var notice: String?
    private var task: PlanTask? { store.state.tasks.first { $0.id == taskID } }
    private var required: Bool { protection.session?.taskID == taskID }
    private var hasEvidence: Bool { !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || screenshot != nil }
    var body: some View {
        NavigationStack { Form {
            Section("Finished work") {
                Text(task?.title ?? "This task is no longer available.").font(.headline)
                Text("A focus timer finishing does not complete this task. This is your explicit completion record.").font(.footnote).foregroundStyle(.secondary)
            }
            CompletionEvidenceFields(note: $note, link: $link, screenshot: $screenshot, loading: $loading, required: required)
            if let notice { Section { Text(notice).foregroundStyle(.red) } }
            Section {
                Button(markDone ? (required ? "Save proof & mark task done" : "Save completion & mark done") : "Save completion record", action: save)
                    .disabled(task == nil || store.loadBlocked || loading || (required && !hasEvidence))
                Text("Recorded using this device's date and time. Reopening the task preserves this as a previous completion. Completion records are excluded from exports unless you include them in Settings.").font(.footnote).foregroundStyle(.secondary)
            }
        }.navigationTitle(required ? "Finish to unlock" : "Completion record").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Cancel") { dismiss() } }
            .onAppear {
                guard !initialized else { return }; initialized = true; generation = store.dataGeneration
                note = existing?.note ?? ""; link = existing?.evidenceURL ?? ""; screenshot = existing?.screenshotJPEG
            }
        }
    }
    private func save() {
        guard let generation, generation == store.dataGeneration else { notice = "Your data changed. Close this form and open the current task again."; return }
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.isEmpty || CompletionReceipt.safeURL(text) != nil else { notice = "Use a complete HTTPS link without a username or password."; return }
        var receipt = existing ?? CompletionReceipt()
        receipt.note = note.trimmingCharacters(in: .whitespacesAndNewlines); receipt.evidenceURL = text.isEmpty ? nil : text; receipt.screenshotJPEG = screenshot
        guard !required || receipt.hasEvidence else { notice = "Add a note, link, or screenshot before unlocking."; return }
        let saved = markDone ? store.completeTask(taskID, receipt: receipt, expectedGeneration: generation) : store.saveReceipt(receipt, taskID: taskID, expectedGeneration: generation)
        if saved { protection.reconcileTaskGoal(tasks: store.state.tasks); dismiss() }
        else { notice = store.error ?? "The completion record could not be saved. Your task has not changed." }
    }
}

struct CompletionHistoryView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let taskID: UUID
    @State private var editor = false
    @State private var deleting: CompletionReceipt?
    private var task: PlanTask? { store.state.tasks.first { $0.id == taskID } }
    var body: some View {
        NavigationStack { List {
            if let task {
                Section { Text(task.title).font(.headline); Text("Your records of finished work. Notes, links, and screenshots are user-supplied, not independently verified.").font(.footnote).foregroundStyle(.secondary) }
                if task.done {
                    Button(task.receipts.isEmpty ? "Add completion evidence" : "Edit current completion record") { editor = true }
                }
                if task.receipts.isEmpty { Text("No completion record is included for this task. Older tasks and privacy-redacted backups may not have one.").foregroundStyle(.secondary) }
                ForEach(Array(task.receipts.reversed())) { receipt in
                    Section(receipt.completedAt.formatted(date: .abbreviated, time: .shortened)) {
                        Text(receipt.reopenedAt == nil && task.done ? "Marked complete by you" : "Previous completion · task reopened").font(.subheadline.weight(.semibold))
                        if !receipt.note.isEmpty { Text(receipt.note).textSelection(.enabled) }
                        if let text = receipt.evidenceURL, let url = CompletionReceipt.safeURL(text) { Link("Open your evidence link", destination: url) }
                        if let bytes = receipt.screenshotJPEG, let image = UIImage(data: bytes) { Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 300).accessibilityLabel("User-supplied completion screenshot") }
                        if !receipt.hasEvidence { Text("Self-reported completion; no evidence attached.").font(.footnote).foregroundStyle(.secondary) }
                        Button("Delete this record", role: .destructive) { deleting = receipt }
                    }
                }
            } else { Text("This task is no longer available.") }
        }.navigationTitle("Finished work").toolbar { Button("Close") { dismiss() } }
            .sheet(isPresented: $editor) { CompletionEditor(taskID: taskID, existing: task?.receipts.last(where: { $0.reopenedAt == nil }), markDone: false).defersQuickAccess() }
            .confirmationDialog("Delete this completion record? The task stays as it is. Exported copies are separate.", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button("Delete record", role: .destructive) {
                    if let id = deleting?.id { store.update { state in
                        guard let index = state.tasks.firstIndex(where: { $0.id == taskID }) else { return }
                        state.tasks[index].completionReceipts?.removeAll { $0.id == id }
                    } }; deleting = nil
                }
            }
        }
    }
}
