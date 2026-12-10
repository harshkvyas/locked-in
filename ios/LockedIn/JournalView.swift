import SwiftUI

struct FeelingMeter: View {
    @Binding var feeling: Int?
    @Binding var tags: [FeelingTag]
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("How are you feeling right now?").font(.title2.bold())
            Text(feeling.map(FeelingScale.label) ?? "Choose what fits this moment.").font(.headline).foregroundStyle(Theme.green)
            Slider(value: Binding(get: { Double(feeling ?? 3) }, set: { feeling = Int($0) }), in: 1...5, step: 1)
                .accessibilityLabel("How you feel, from struggling to good")
                .accessibilityValue(feeling.map(FeelingScale.label) ?? "Not selected")
            HStack(alignment: .top, spacing: 4) {
                ForEach(1...5, id: \.self) { value in
                    Button { feeling = value } label: {
                        Text(FeelingScale.label(value)).font(.caption.weight(feeling == value ? .bold : .regular))
                            .frame(maxWidth: .infinity, minHeight: 44).foregroundStyle(feeling == value ? Theme.green : .secondary)
                    }.buttonStyle(.plain).accessibilityAddTraits(feeling == value ? .isSelected : [])
                }
            }
            DisclosureGroup("Add a word, if it helps") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 110))], spacing: 8) {
                    ForEach(FeelingTag.allCases, id: \.self) { tag in
                        Button { if tags.contains(tag) { tags.removeAll { $0 == tag } } else { tags.append(tag) } } label: {
                            Text(tag.label).font(.subheadline).frame(maxWidth: .infinity, minHeight: 44)
                        }.buttonStyle(.bordered).tint(tags.contains(tag) ? Theme.green : .secondary).accessibilityAddTraits(tags.contains(tag) ? .isSelected : [])
                    }
                }.padding(.top, 8)
            }
            Text("Your choice, not an assessment. It is only saved when you tap Save.").font(.footnote).foregroundStyle(.secondary)
        }
    }
}
struct FeelingCheckInView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    @State private var feeling: Int?
    @State private var tags: [FeelingTag] = []
    var body: some View {
        NavigationStack { Page {
            Card { FeelingMeter(feeling: $feeling, tags: $tags) }
            PrimaryButton(title: "Save my feeling") {
                if store.saveJournal(JournalEntry(text: "", feeling: feeling, tags: tags)) { dismiss() }
            }.disabled(feeling == nil || store.loadBlocked || store.state.journal.count >= 1000)
            Text("A snapshot of this moment. It does not change your timer or decide what you should do.").font(.footnote).foregroundStyle(.secondary)
        }.navigationTitle("A quick check-in").navigationBarTitleDisplayMode(.inline).toolbar { Button("Close") { dismiss() } } }
    }
}
struct JournalView: View {
    @EnvironmentObject var store: AppStore
    @State private var feeling: Int?
    @State private var tags: [FeelingTag] = []
    @State private var writing = false
    @State private var musicNew = false
    @State private var musicEditing: JournalEntry?
    @State private var editing: JournalEntry?
    @State private var deleting: JournalEntry?
    @State private var limit = 20
    @State private var notice: String?
    private var entries: [JournalEntry] { store.state.journal.sorted { $0.created > $1.created } }
    var body: some View {
        Page {
            Text("A little room\nfor what's here.").font(.system(.largeTitle, design: .rounded, weight: .bold))
            Text("You do not need a good mood or a perfect sentence.").foregroundStyle(.secondary)
            Card {
                FeelingMeter(feeling: $feeling, tags: $tags)
                PrimaryButton(title: "Save just my feeling") {
                    if store.saveJournal(JournalEntry(text: "", feeling: feeling, tags: tags)) { feeling = nil; tags = []; notice = "Saved on this device." }
                }.disabled(feeling == nil || store.loadBlocked || entries.count >= 1000)
                if let notice { Text(notice).font(.footnote).foregroundStyle(Theme.green) }
            }
            Card {
                Label("Put something down", systemImage: "square.and.pencil").font(.headline)
                Text("A brain dump, a small win, or something you want to leave for later. No need to write about anything painful.")
                PrimaryButton(title: "Write a little") { writing = true }.disabled(store.loadBlocked || entries.count >= 1000)
                Text("Private on this device. Journals and feeling check-ins are excluded from exports unless you choose to include them.").font(.footnote).foregroundStyle(.secondary)
            }
            if entries.count >= 1000 { Text("Your local journal has 1,000 entries. Export an archive with journal included before removing entries to make room.").font(.footnote).foregroundStyle(.secondary) }
            Card {
                Label("Music & this moment", systemImage: "music.note").font(.headline)
                Text("Notice how you feel before and after listening. Use Spotify or any music you like.")
                PrimaryButton(title: "Start a music check-in") { musicNew = true }.disabled(store.loadBlocked || entries.count >= 1000)
                NavigationLink { FavoriteSongsView() } label: { Label("Favorite songs (\(store.state.favoriteSongs.count))", systemImage: "heart") }
                Text("Only your own ratings are saved. No Spotify login, listening history, song analysis, or mood prediction.").font(.footnote).foregroundStyle(.secondary)
            }
            if entries.isEmpty { ContentUnavailableView("No entries to keep up with", systemImage: "book.closed", description: Text("Use this when it helps. There is no streak, target, or missed day.")) }
            else {
                Text("Your recent moments").font(.title2.bold())
                ForEach(Array(entries.prefix(limit))) { entry in
                    Card {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(entry.created.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                                if let music = entry.music {
                                    Label("Music check-in", systemImage: "music.note").font(.headline)
                                    Text("Before: \(FeelingScale.label(music.before))").font(.subheadline)
                                    Text(music.after.map { "After: \(FeelingScale.label($0))" } ?? "After: not yet recorded").font(.subheadline)
                                } else if let feeling = entry.feeling { Text(FeelingScale.label(feeling)).font(.headline) }
                                if !entry.tags.isEmpty { Text(entry.tags.map(\.label).joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary) }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Menu { Button("Read or edit") { edit(entry) }; Button("Delete entry", role: .destructive) { deleting = entry } } label: { Image(systemName: "ellipsis").padding(10) }.accessibilityLabel("Entry options")
                        }
                        if !entry.text.isEmpty { Text(entry.text).lineLimit(5) }
                        if entry.music != nil || !entry.text.isEmpty { Button(entry.music != nil && entry.music?.after == nil ? "Finish my check-in" : "Read or edit") { edit(entry) } }
                    }
                }
                if entries.count > limit { Button("Show more entries") { limit += 20 }.frame(maxWidth: .infinity) }
            }
            NavigationLink { PatternsView() } label: { Label("Focus session history", systemImage: "chart.bar.xaxis") }.padding(.vertical, 8)
        }.navigationTitle("Your journal").navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $writing) { JournalEditor(entry: nil).defersQuickAccess() }
            .sheet(item: $editing) { JournalEditor(entry: $0).defersQuickAccess() }
            .sheet(isPresented: $musicNew) { MusicCheckInView(entry: nil).defersQuickAccess() }
            .sheet(item: $musicEditing) { MusicCheckInView(entry: $0).defersQuickAccess() }
            .confirmationDialog("Delete this entry from this device? Previously exported copies will stay.", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button("Delete entry", role: .destructive) { if let id = deleting?.id { store.update { $0.journal.removeAll { $0.id == id } } }; deleting = nil }
            }
    }
    private func edit(_ entry: JournalEntry) { if entry.music != nil { musicEditing = entry } else { editing = entry } }
}

struct MusicCheckInView: View {
    @FocusState private var noteFocused: Bool
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var saved: JournalEntry?
    @State private var before: Int?
    @State private var after: Int?
    @State private var words: [FeelingTag] = []
    @State private var note: String
    @State private var discard = false
    init(entry: JournalEntry?) {
        _saved = State(initialValue: entry)
        _before = State(initialValue: entry?.music?.before)
        _after = State(initialValue: entry?.music?.after)
        _words = State(initialValue: entry?.music?.after == nil ? [] : entry?.tags ?? [])
        _note = State(initialValue: entry?.text ?? "")
    }
    private var changed: Bool { saved == nil ? before != nil || !words.isEmpty : after != saved?.music?.after || note != saved?.text || words != (saved?.music?.after == nil ? [] : saved?.tags ?? []) }
    var body: some View {
        NavigationStack { Page {
            if let saved, let music = saved.music {
                Text("After listening").font(.largeTitle.bold())
                Text("Before: \(FeelingScale.label(music.before)) · \(saved.created.formatted(date: .abbreviated, time: .shortened))").foregroundStyle(.secondary)
                Card {
                    Text("Listen in your own way").font(.headline)
                    Link("Open Spotify", destination: URL(string: "https://open.spotify.com/")!)
                    Link("Open Apple Music", destination: URL(string: "https://music.apple.com/")!)
                    NavigationLink("My favorite songs") { FavoriteSongsView() }
                    Text("These open the music service separately. LOCKED IN cannot see whether, what, or how long you listen. Any music source works.").font(.footnote).foregroundStyle(.secondary)
                }
                Card { FeelingMeter(feeling: $after, tags: $words) }
                Card {
                    Text("Anything you noticed? (optional)").font(.headline)
                    TextEditor(text: $note).frame(minHeight: 120).scrollContentBackground(.hidden).focused($noteFocused).accessibilityLabel("Optional music reflection")
                    VoiceInputButton(field: "reflection") { noteFocused = true }
                    Text("\(note.count.formatted()) / 10,000 characters").font(.caption).foregroundStyle(.secondary)
                }
                PrimaryButton(title: "Save my after rating") {
                    guard let after else { return }
                    var updated = saved
                    updated.music = MusicReflection(before: music.before, after: after)
                    updated.feeling = after; updated.tags = words
                    updated.text = note.trimmingCharacters(in: .whitespacesAndNewlines); updated.updated = Date()
                    if store.saveJournal(updated) { dismiss() }
                }.disabled(after == nil || note.count > 10000 || store.loadBlocked)
                Text("Two observations, not proof that music changed your mood. Other things may have changed too. There is no expected or correct result.").font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("Before listening").font(.largeTitle.bold())
                Text("A moment for your own experience. No song or genre tells us how you feel.").foregroundStyle(.secondary)
                Card { FeelingMeter(feeling: $before, tags: $words) }
                PrimaryButton(title: "Save my before rating") {
                    guard let before else { return }
                    var entry = JournalEntry(text: "", feeling: before, tags: words)
                    entry.music = MusicReflection(before: before)
                    if store.saveJournal(entry) { saved = entry; words = [] }
                }.disabled(before == nil || store.loadBlocked || store.state.journal.count >= 1000)
                Text("Your before rating is saved first, so you can return from Journal even if the app closes. Afterward is optional; there is no deadline or reminder.").font(.footnote).foregroundStyle(.secondary)
            }
            Text("Private on this device. Music check-ins follow your journal's export and deletion controls.").font(.footnote).foregroundStyle(.secondary)
        }.navigationTitle("Music check-in").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Close") { if changed { discard = true } else { dismiss() } } }
        }.interactiveDismissDisabled(changed)
            .confirmationDialog("Close without saving these changes? Any previously saved before rating will stay in Journal.", isPresented: $discard, titleVisibility: .visible) {
                Button("Discard unsaved changes", role: .destructive) { dismiss() }
            }
    }
}
struct JournalEditor: View {
    @FocusState private var textFocused: Bool
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    let entry: JournalEntry?
    var initialText = ""
    var onSaved: (() -> Void)? = nil
    @State private var initialized = false
    @State private var text = ""
    @State private var feeling: Int?
    @State private var tags: [FeelingTag] = []
    @State private var discard = false
    private var changed: Bool { text != (entry?.text ?? "") || feeling != entry?.feeling || tags != (entry?.tags ?? []) }
    var body: some View {
        NavigationStack { Page {
            Text("It can be one sentence.").font(.title.bold())
            if entry == nil {
                Text("Try a prompt, or just write.").foregroundStyle(.secondary)
                ForEach(["What's taking up space in my head?", "What felt a little easier today?", "What would I like to leave for later?"], id: \.self) { prompt in
                    Button(prompt) { if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { text = prompt + "\n\n" } }.font(.subheadline).disabled(!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            Card {
                TextEditor(text: $text).frame(minHeight: 220).scrollContentBackground(.hidden).focused($textFocused).accessibilityLabel("Your private journal entry").accessibilityIdentifier("journalText")
                VoiceInputButton(field: "journal") { textFocused = true }
                Text("\(text.count.formatted()) / 10,000 characters").font(.caption).foregroundStyle(text.count > 10000 ? .red : .secondary)
            }
            Card {
                FeelingMeter(feeling: $feeling, tags: $tags)
                if feeling != nil { Button("Leave the feeling out") { feeling = nil; tags = [] } }
            }
            Text("This is your space, not therapy or a test. You can stop if writing feels unhelpful. Only Save stores an entry.").font(.footnote).foregroundStyle(.secondary)
        }.navigationTitle(entry == nil ? "Write a little" : "Your entry").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { if changed { discard = true } else { dismiss() } } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") {
                    var updated = entry ?? JournalEntry(text: "", feeling: nil)
                    updated.text = text.trimmingCharacters(in: .whitespacesAndNewlines); updated.feeling = feeling; updated.tags = tags; updated.updated = Date()
                    if store.saveJournal(updated) { onSaved?(); dismiss() }
                }.disabled((text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && feeling == nil) || text.count > 10000 || store.loadBlocked).accessibilityIdentifier("saveJournal") }
            }
        }.interactiveDismissDisabled(changed)
            .onAppear {
                guard !initialized else { return }; initialized = true
                if let entry { text = entry.text; feeling = entry.feeling; tags = entry.tags }
                else { text = initialText }
            }
            .confirmationDialog("Leave without saving this draft?", isPresented: $discard, titleVisibility: .visible) { Button("Discard draft", role: .destructive) { dismiss() } }
    }
}
struct QuietColorField: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var drift = false
    private var canMove: Bool { WellbeingPreferences.shouldAnimate(enabled: store.state.wellbeing.gentleMotion, reduceMotion: reduceMotion, active: phase == .active && store.state.active == nil) }
    private var shade: Color {
        switch store.state.journal.filter({ $0.feeling != nil }).max(by: { $0.created < $1.created })?.feeling {
        case 1: Color(red: 0.61, green: 0.56, blue: 0.76)
        case 2: Color(red: 0.46, green: 0.63, blue: 0.72)
        case 4: Color(red: 0.74, green: 0.67, blue: 0.53)
        case 5: Color(red: 0.52, green: 0.69, blue: 0.56)
        default: Color(red: 0.59, green: 0.66, blue: 0.67)
        }
    }
    var body: some View {
        Color(.systemGroupedBackground).overlay {
            RadialGradient(colors: [shade.opacity(0.12), shade.opacity(0.035), .clear], center: .topLeading, startRadius: 0, endRadius: 450)
                .scaleEffect(1.1).offset(x: drift ? 12 : -12, y: drift ? 8 : -8)
                .animation(canMove ? .easeInOut(duration: 18).repeatForever(autoreverses: true) : nil, value: drift)
        }.clipped().allowsHitTesting(false).accessibilityHidden(true)
            .onAppear { drift = canMove }
            .onChange(of: canMove) { _, value in drift = value }
    }
}
