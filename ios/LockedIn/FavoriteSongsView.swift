import SwiftUI

struct FavoriteSongsView: View {
    @EnvironmentObject var store: AppStore
    @State private var adding = false
    @State private var editing: FavoriteSong?
    @State private var deleting: FavoriteSong?
    @State private var search = ""
    @State private var limit = 20
    private var songs: [FavoriteSong] {
        store.state.favoriteSongs.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) || $0.artist.localizedCaseInsensitiveContains(search) }
            .sorted { $0.created > $1.created }
    }
    var body: some View {
        Page {
            Text("Songs you want to keep close.").font(.largeTitle.bold())
            Text("Add your own titles, artists, and an optional note. Links open in the music service; this app does not play or analyze songs.").foregroundStyle(.secondary)
            PrimaryButton(title: "Add a favorite song") { adding = true }.disabled(store.loadBlocked || store.state.favoriteSongs.count >= 500)
            if store.state.favoriteSongs.count >= 500 { Text("You have 500 saved songs. Export with journals and favorites included before removing songs to make room.").font(.footnote).foregroundStyle(.secondary) }
            if songs.isEmpty {
                ContentUnavailableView(search.isEmpty ? "Your favorites start here" : "No matching songs", systemImage: "music.note", description: Text(search.isEmpty ? "A title is enough. Artist, notes, and links are optional." : "Try a different title or artist."))
            }
            ForEach(Array(songs.prefix(limit))) { song in
                Card {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(song.title).font(.headline)
                            if !song.artist.isEmpty { Text(song.artist).foregroundStyle(.secondary) }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Menu {
                            Button("Edit song") { editing = song }
                            Button("Delete song", role: .destructive) { deleting = song }
                        } label: { Image(systemName: "ellipsis").padding(10) }.accessibilityLabel("Options for \(song.title)")
                    }
                    if !song.note.isEmpty { Text(song.note).font(.subheadline) }
                    if let url = FavoriteSong.spotifyURL(song.spotifyLink) { Link("Open in Spotify", destination: url) }
                    if let url = FavoriteSong.appleMusicURL(song.appleMusicLink) { Link("Open in Apple Music", destination: url) }
                }
            }
            if songs.count > limit { Button("Show more songs") { limit += 20 } }
            Text("Private on this device. Favorites are excluded from exports by default. Spotify and Apple Music are separate services; availability and subscriptions are handled by them.").font(.footnote).foregroundStyle(.secondary)
        }.navigationTitle("Favorite songs").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: "Find a title or artist")
            .onChange(of: search) { _, _ in limit = 20 }
            .sheet(isPresented: $adding) { FavoriteSongEditor(song: nil).defersQuickAccess() }
            .sheet(item: $editing) { FavoriteSongEditor(song: $0).defersQuickAccess() }
            .confirmationDialog("Delete this favorite from this device? Previously exported copies will stay.", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button("Delete song", role: .destructive) { if let id = deleting?.id { store.update { $0.favoriteSongs.removeAll { $0.id == id } } }; deleting = nil }
            }
    }
}

struct FavoriteSongEditor: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let song: FavoriteSong?
    @State private var title: String
    @State private var artist: String
    @State private var note: String
    @State private var spotify: String
    @State private var appleMusic: String
    @State private var discard = false
    @State private var message: String?
    init(song: FavoriteSong?) {
        self.song = song
        _title = State(initialValue: song?.title ?? ""); _artist = State(initialValue: song?.artist ?? "")
        _note = State(initialValue: song?.note ?? ""); _spotify = State(initialValue: song?.spotifyLink ?? "")
        _appleMusic = State(initialValue: song?.appleMusicLink ?? "")
    }
    private var changed: Bool { title != (song?.title ?? "") || artist != (song?.artist ?? "") || note != (song?.note ?? "") || spotify != (song?.spotifyLink ?? "") || appleMusic != (song?.appleMusicLink ?? "") }
    private var spotifyValid: Bool { spotify.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || FavoriteSong.spotifyURL(spotify) != nil }
    private var appleValid: Bool { appleMusic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || FavoriteSong.appleMusicURL(appleMusic) != nil }
    var body: some View {
        NavigationStack { Form {
            Section("Your favorite") {
                TextField("Song title", text: $title)
                TextField("Artist (optional)", text: $artist)
                TextField("What makes it a favorite? (optional)", text: $note, axis: .vertical).lineLimit(3...8)
                Text("Title and artist: up to 200 characters each. Note: up to 1,000.").font(.footnote).foregroundStyle(.secondary)
            }
            Section("Optional music links") {
                TextField("Spotify track link", text: $spotify).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                if !spotifyValid { Text("Use a full https://open.spotify.com/track/… link from Spotify's Share menu.").font(.footnote).foregroundStyle(.red) }
                TextField("Apple Music song or album link", text: $appleMusic).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                if !appleValid { Text("Use a full https://music.apple.com/… song or album link from Apple Music's Share menu.").font(.footnote).foregroundStyle(.red) }
                Text("Paste links yourself. We do not fetch titles, artwork, audio, or listening history. Tracking parameters are removed when saving; Apple Music's song ID is retained.").font(.footnote).foregroundStyle(.secondary)
            }
        }.navigationTitle(song == nil ? "Add a favorite" : "Edit favorite").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { if changed { discard = true } else { dismiss() } } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || title.count > 200 || artist.count > 200 || note.count > 1000 || spotify.count > 2000 || appleMusic.count > 2000 || !spotifyValid || !appleValid || store.loadBlocked) }
            }
        }.interactiveDismissDisabled(changed)
            .confirmationDialog("Discard unsaved changes?", isPresented: $discard, titleVisibility: .visible) { Button("Discard changes", role: .destructive) { dismiss() } }
            .alert("Favorite song", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("OK") { message = nil } } message: { Text(message ?? "") }
    }
    private func save() {
        var updated = song ?? FavoriteSong(title: "")
        updated.title = title.trimmingCharacters(in: .whitespacesAndNewlines); updated.artist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.spotifyLink = FavoriteSong.spotifyURL(spotify)?.absoluteString ?? ""
        updated.appleMusicLink = FavoriteSong.appleMusicURL(appleMusic)?.absoluteString ?? ""
        guard song != nil || store.state.favoriteSongs.count < 500 else { message = "Your local list is full. Export it before removing songs to make room."; return }
        if store.update({ state in
            if let index = state.favoriteSongs.firstIndex(where: { $0.id == updated.id }) { state.favoriteSongs[index] = updated }
            else { state.favoriteSongs.append(updated) }
        }) { dismiss() }
    }
}
