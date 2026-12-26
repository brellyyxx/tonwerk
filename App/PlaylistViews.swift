import SwiftUI

struct PlaylistsView: View {
    @State private var store = Store.shared
    @State private var newSmart: SmartPlaylist?
    @State private var naming = false
    @State private var name = ""
    @State private var reload = 0

    var body: some View {
        Loader { try await store.call("getPlaylists").playlists?.playlist ?? [] } content: { playlists in
            List {
                if !store.smartPlaylists.isEmpty {
                    Section("Intelligent") {
                        ForEach(store.smartPlaylists) { p in
                            NavigationLink(value: Route.smart(p.id)) { Label(p.name, systemImage: "wand.and.stars") }
                        }
                        .onDelete { store.smartPlaylists.remove(atOffsets: $0) }
                    }
                }
                Section("Auf dem Server") {
                    ForEach(playlists) { p in
                        NavigationLink(value: Route.playlist(p)) {
                            HStack(spacing: 12) {
                                Cover(id: p.coverArt, symbol: "music.note.list", radius: 6).frame(width: 52)
                                VStack(alignment: .leading) {
                                    Text(p.name).lineLimit(1)
                                    Text("\(p.songCount ?? 0) Titel").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
        }
        .id(reload)
        .navigationTitle("Playlists")
        .toolbar {
            Menu("Neue Playlist", systemImage: "plus") {
                Button("Playlist", systemImage: "music.note.list") { name = ""; naming = true }
                Button("Intelligente Playlist", systemImage: "wand.and.stars") { newSmart = SmartPlaylist() }
            }
            .labelStyle(RoundLabel()).tint(.primary)
        }
        .alert("Neue Playlist", isPresented: $naming) {
            TextField("Name", text: $name)
            Button("Anlegen") { store.perform { try await store.call("createPlaylist", [("name", name)], post: true); reload += 1 } }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Abbrechen", role: .cancel) {}
        }
        .sheet(item: $newSmart) { SmartEditor(playlist: $0) }
    }
}

struct PlaylistView: View {
    var playlist: Playlist
    @State private var store = Store.shared
    @State private var reload = 0
    @State private var confirm = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Loader { try await store.call("getPlaylist", [("id", playlist.id)]).playlist?.entry ?? [] } content: { songs in
            List {
                HStack { PlayButtons(songs: songs); DownloadButton(songs: songs).buttonStyle(.borderless) }.listRowSeparator(.hidden).listRowBackground(Color.clear)
                ForEach(songs.indices, id: \.self) { i in
                    SongRow(songs: songs, index: i).swipeActions(edge: .trailing) {
                        Button("Entfernen", role: .destructive) {
                            store.perform {
                                try await store.call("updatePlaylist", [("playlistId", playlist.id), ("songIndexToRemove", "\(i)")])
                                reload += 1
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
        }
        .id(reload)
        .navigationTitle(playlist.name)
        .toolbar { Button("Playlist löschen", systemImage: "trash") { confirm = true }.labelStyle(RoundLabel()).tint(.primary) }
        .alert("„\(playlist.name)“ löschen?", isPresented: $confirm) {
            Button("Löschen", role: .destructive) {
                store.perform { try await store.call("deletePlaylist", [("id", playlist.id)]); dismiss() }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: { Text("Die Playlist wird auf dem Server gelöscht. Die Titel bleiben erhalten.") }
    }
}

struct AddToPlaylistView: View {
    var songs: [Song]
    @State private var name = ""
    @State private var store = Store.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Loader { try await store.call("getPlaylists").playlists?.playlist ?? [] } content: { playlists in
                List {
                    HStack {
                        TextField("Neue Playlist", text: $name)
                        Button("Anlegen") { send("createPlaylist", [("name", name)], "songId") }
                            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    ForEach(playlists) { p in Button(p.name) { send("updatePlaylist", [("playlistId", p.id)], "songIdToAdd") } }
                }
            }
            .navigationTitle(songs.count == 1 ? "Titel hinzufügen" : "\(songs.count) Titel hinzufügen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Abbrechen") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }

    private func send(_ endpoint: String, _ params: [(String, String)], _ key: String) {
        dismiss()
        store.perform { try await store.call(endpoint, params + songs.map { (key, $0.id) }, post: true) }
    }
}

struct SmartPlaylistView: View {
    var id: UUID
    @State private var store = Store.shared
    @State private var editing: SmartPlaylist?
    @State private var saved: String?

    var body: some View {
        if let playlist = store.smartPlaylists.first(where: { $0.id == id }) {
            Loader { try await store.resolve(playlist) } content: { songs in
                List {
                    PlayButtons(songs: songs).listRowSeparator(.hidden).listRowBackground(Color.clear)
                    SongRows(songs: songs)
                }
                .listStyle(.plain)
                .overlay { if songs.isEmpty { ContentUnavailableView("Keine Treffer", systemImage: "wand.and.stars", description: Text("Kein Titel erfüllt die Regeln.")) } }
                .toolbar {
                    Menu("Playlist-Optionen", systemImage: "ellipsis") {
                        Button("Regeln bearbeiten", systemImage: "slider.horizontal.3") { editing = playlist }
                        Button("Auf dem Server speichern", systemImage: "square.and.arrow.up") {
                            store.perform {
                                try await store.saveSnapshot(playlist, songs)
                                saved = "„\(playlist.name)“ liegt jetzt mit \(songs.count) Titeln auf dem Server."
                            }
                        }
                        .disabled(songs.isEmpty)
                    }
                    .labelStyle(RoundLabel()).tint(.primary)
                }
            }
            .id([playlist.name, "\(playlist.matchAll)", "\(playlist.rules.hashValue)", playlist.sort.rawValue, "\(playlist.limit ?? -1)"])
            .navigationTitle(playlist.name)
            .sheet(item: $editing) { SmartEditor(playlist: $0) }
            .alert("Gespeichert", isPresented: Binding { saved != nil } set: { if !$0 { saved = nil } }) { Button("OK") {} } message: { Text(saved ?? "") }
        }
    }
}

struct SmartEditor: View {
    @State var playlist: SmartPlaylist
    @State private var hits: Int?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $playlist.name)
                Section("Regeln") {
                    Picker("Verknüpfung", selection: $playlist.matchAll) { Text("Alle Regeln").tag(true); Text("Eine Regel").tag(false) }.pickerStyle(.segmented)
                    ForEach($playlist.rules) { $rule in
                        VStack(alignment: .leading) {
                            HStack {
                                Picker("Feld", selection: $rule.field) { ForEach(SmartRule.Field.allCases, id: \.self) { Text($0.rawValue) } }
                                Picker("Bedingung", selection: $rule.op) { ForEach(rule.field.ops, id: \.self) { Text($0.rawValue) } }
                            }
                            .labelsHidden().fixedSize()
                            if rule.field != .starred {
                                TextField("Wert", text: $rule.value).keyboardType(rule.field.isText ? .default : .decimalPad)
                            }
                        }
                        .onChange(of: rule.field) { if !rule.field.ops.contains(rule.op) { rule.op = rule.field.ops[0]; rule.value = "" } }
                    }
                    .onDelete { playlist.rules.remove(atOffsets: $0) }
                    Button("Regel hinzufügen", systemImage: "plus") { playlist.rules.append(SmartRule()) }
                }
                Section {
                    Picker("Sortierung", selection: $playlist.sort) { ForEach(SmartPlaylist.Sort.allCases, id: \.self) { Text($0.rawValue) } }
                    LabeledContent("Höchstens") {
                        TextField("Kein Limit", value: $playlist.limit, format: .number).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                    }
                } footer: { if let hits { Text("\(hits) Titel passen gerade.") } }
            }
            .task(id: playlist) {
                hits = nil
                guard !playlist.rules.isEmpty, playlist.rules.allSatisfy(\.isValid) else { return }
                try? await Task.sleep(for: .milliseconds(400))
                if !Task.isCancelled { hits = try? await Store.shared.resolve(playlist).count }
            }
            .navigationTitle("Intelligente Playlist").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") {
                        let store = Store.shared
                        if let i = store.smartPlaylists.firstIndex(where: { $0.id == playlist.id }) { store.smartPlaylists[i] = playlist } else { store.smartPlaylists.append(playlist) }
                        dismiss()
                    }
                    .disabled(!playlist.isValid)
                }
            }
        }
    }
}
