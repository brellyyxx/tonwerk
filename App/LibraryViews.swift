import SwiftUI

struct LibraryView: View {
    @State private var store = Store.shared
    @State private var newest: [Album] = []
    @Environment(\.dynamicTypeSize) private var type
    private let tiles: [(String, String, Route)] = [
        ("Alben", "square.stack.fill", .allAlbums), ("Interpreten", "music.mic", .artists),
        ("Titel", "music.note", .songs), ("Playlists", "music.note.list", .playlists),
    ]
    private let rows: [(String, String, Route)] = [
        ("Favoriten", "heart.fill", .favorites), ("Neu hinzugefügt", "clock.badge.checkmark", .albumList("newest", "Neu hinzugefügt")),
        ("Zuletzt gehört", "clock.arrow.circlepath", .albumList("recent", "Zuletzt gehört")), ("Genres", "guitars.fill", .genres),
        ("Radio", "antenna.radiowaves.left.and.right", .radios), ("Downloads", "arrow.down.circle.fill", .downloads),
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: type.isAccessibilitySize ? 300 : 150), spacing: 12)], spacing: 12) {
                    ForEach(tiles.indices, id: \.self) { i in
                        NavigationLink(value: tiles[i].2) {
                            LibraryTile(title: tiles[i].0, symbol: tiles[i].1, album: newest.isEmpty ? nil : newest[i % newest.count])
                        }
                        .buttonStyle(.plain)
                    }
                }
                VStack(spacing: 0) {
                    ForEach(rows.indices, id: \.self) { i in
                        NavigationLink(value: rows[i].2) {
                            HStack(spacing: 14) {
                                Image(systemName: rows[i].1).foregroundStyle(.tint).frame(width: 28).accessibilityHidden(true)
                                Text(rows[i].0)
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary).accessibilityHidden(true)
                            }
                            .padding(.horizontal, 16).frame(minHeight: 52).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        if i < rows.count - 1 { Divider().padding(.leading, 58) }
                    }
                }
                .background(Color(.secondarySystemGroupedBackground).opacity(0.8), in: .rect(cornerRadius: 20))
                Toggle("Offline-Modus", systemImage: "wifi.slash", isOn: $store.offlineMode)
                    .padding(.horizontal, 16).frame(minHeight: 56)
                    .background(Color(.secondarySystemGroupedBackground).opacity(0.8), in: .rect(cornerRadius: 20))
            }
            .padding(.horizontal).padding(.vertical, 8)
        }
        .navigationTitle("Mediathek")
        .task(id: store.context) { newest = (try? await store.albums("newest", size: 4)) ?? newest }
    }
}

/// Kachel in der Farbe eines Covers aus der eigenen Sammlung.
private struct LibraryTile: View {
    var title, symbol: String
    var album: Album?
    @State private var tone: Tone?

    var body: some View {
        VStack(alignment: .leading) {
            Image(systemName: symbol).font(.title3.weight(.semibold)).accessibilityHidden(true)
            Spacer(minLength: 24)
            Text(title).font(.display(.headline)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(16).frame(maxWidth: .infinity, minHeight: 124, alignment: .leading)
        .background(alignment: .topTrailing) {
            if let album {
                Cover(id: album.coverArt, radius: 10).frame(width: 84).rotationEffect(.degrees(14)).shadow(color: .black.opacity(0.35), radius: 8, y: 4).offset(x: 14, y: -10)
            }
        }
        .background { if let tone { tone.color } else { Rectangle().fill(.tint.opacity(0.16)).background(Color(.secondarySystemGroupedBackground)) } }
        .clipShape(.rect(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5) }
        .contentShape(.rect)
        .task(id: album?.coverArt) { tone = await Covers.shared.tone(album?.coverArt) }
    }
}

struct AlbumView: View {
    var id: String
    @State private var store = Store.shared
    var body: some View {
        Loader { try await store.call("getAlbum", [("id", id)]).album } content: { album in
            if let album {
                let songs = album.song ?? []
                List {
                    Hero(cover: album.coverArt, title: album.name) {
                        if let artist = album.artistId {
                            // NavigationLink in Listen reagiert sonst auf die ganze Zeile.
                            NavigationLink(value: Route.artist(artist)) { Text(album.artist ?? "").font(.title3.weight(.medium)) }.buttonStyle(.borderless).fixedSize()
                        } else { Text(album.artist ?? "").font(.title3.weight(.medium)) }
                        Text([album.year.map(String.init), album.genre, "\(songs.count) Titel", album.duration.map { "\(max($0 / 60, 1)) Min." }]
                            .compactMap { $0 }.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary)
                        Stars(id: album.id, server: album.userRating)
                        HStack(spacing: 10) {
                            PlayButtons(songs: songs, compact: true)
                            Heart(id: album.id, server: album.starred, param: "albumId").buttonStyle(.borderless)
                            DownloadButton(songs: songs).buttonStyle(.borderless)
                        }
                        .padding(.horizontal).padding(.bottom, 12)
                    }
                    .listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.clear)
                    let discs = Set(songs.map { $0.discNumber ?? 1 }).sorted()
                    ForEach(discs, id: \.self) { disc in
                        Section(discs.count > 1 ? "CD \(disc)" : "") {
                            ForEach(songs.indices.filter { (songs[$0].discNumber ?? 1) == disc }, id: \.self) {
                                SongRow(songs: songs, index: $0, numbered: true)
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .modifier(HeroPage(cover: album.coverArt, title: album.name))
                .toolbar {
                    Menu("Album-Optionen", systemImage: "ellipsis.circle") {
                        Button("Als Nächstes", systemImage: "text.line.first.and.arrowtriangle.forward") { Player.shared.playNext(songs) }
                        Button("Ans Ende der Warteschlange", systemImage: "text.append") { Player.shared.enqueue(songs) }
                        Button("Zu Playlist hinzufügen", systemImage: "text.badge.plus") { store.addToPlaylist = SongBatch(songs: songs) }
                    }
                    .tint(.primary)
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ArtistView: View {
    var id: String
    @State private var store = Store.shared
    @State private var showSongs = false
    var body: some View {
        Loader { try await store.call("getArtist", [("id", id)]).artist } content: { artist in
            if let artist {
                ScrollView {
                    VStack(spacing: 14) {
                        Hero(cover: artist.coverArt, symbol: "music.mic", title: artist.name) {
                            HStack(spacing: 10) {
                                Button { store.perform { Player.shared.play(try await store.artistSongs(id)) } } label: { PillLabel("Abspielen", "play.fill") }
                                    .buttonStyle(Pill())
                                Button { store.perform { Player.shared.play(try await store.artistSongs(id), shuffle: true) } } label: { Image(systemName: "shuffle") }
                                    .buttonStyle(Pill(filled: false, wide: false)).accessibilityLabel("Zufall")
                                Heart(id: id, server: artist.starred, param: "artistId")
                                Button { store.perform { Downloads.shared.add(try await store.artistSongs(id)) } } label: {
                                    Image(systemName: "arrow.down.circle").font(.title3).frame(width: 44, height: 44).contentShape(.rect)
                                }
                                .accessibilityLabel("Alles herunterladen")
                            }
                            .padding(.horizontal).padding(.top, 8)
                        }
                        Picker("Ansicht", selection: $showSongs) { Text("Alben").tag(false); Text("Lieder").tag(true) }
                            .pickerStyle(.segmented).padding(.horizontal)
                        if showSongs {
                            Loader { try await store.artistSongs(id) } content: { songs in
                                SortedSongs(songs: songs) { sorted in
                                    LazyVStack(spacing: 10) { SongRows(songs: sorted) }.padding(.horizontal)
                                }
                            }
                        } else { AlbumGrid(albums: (artist.album ?? []).sorted { ($0.year ?? 0) > ($1.year ?? 0) }) }
                    }
                    .padding(.bottom)
                }
                .modifier(HeroPage(cover: artist.coverArt, title: artist.name))
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct AllAlbumsView: View {
    var body: some View {
        Loader { try await Store.shared.allAlbums() } content: { albums in
            let letters = albums.reduce(into: [String]()) { list, a in
                let l = IndexRail.letter(a.name)
                if !list.contains(l) { list.append(l) }
            }
            ScrollViewReader { proxy in
                ScrollView { AlbumGrid(albums: albums).padding(.vertical).padding(.trailing, 12) }
                    .overlay(alignment: .trailing) {
                        if letters.count > 1 {
                            IndexRail(letters: letters) { l in
                                if let hit = albums.first(where: { IndexRail.letter($0.name) == l }) { proxy.scrollTo(hit.id, anchor: .top) }
                            }
                        }
                    }
            }
        }
        .navigationTitle("Alben")
    }
}

struct AlbumListView: View {
    var type: String
    var title: String
    var body: some View {
        Loader { try await Store.shared.albums(type, size: 200) } content: { albums in
            ScrollView { AlbumGrid(albums: albums).padding(.vertical) }
        }
        .navigationTitle(title)
    }
}

struct ArtistsView: View {
    var body: some View {
        Loader { try await Store.shared.call("getArtists").artists?.index ?? [] } content: { index in
            ScrollViewReader { proxy in
                List(index, id: \.name) { group in
                    Section(group.name) {
                        ForEach(group.artist ?? []) { artist in
                            NavigationLink(value: Route.artist(artist.id)) {
                                HStack(spacing: 12) {
                                    Cover(id: artist.coverArt, symbol: "music.mic", radius: 30).frame(width: 44)
                                    VStack(alignment: .leading) {
                                        Text(artist.name)
                                        Text(artist.albumCount == 1 ? "1 Album" : "\(artist.albumCount ?? 0) Alben").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .listRowBackground(Color.clear)
                        }
                    }
                    .id(group.name)
                }
                .listStyle(.plain)
                .overlay(alignment: .trailing) {
                    if index.count > 1 { IndexRail(letters: index.map(\.name)) { proxy.scrollTo($0, anchor: .top) } }
                }
            }
        }
        .navigationTitle("Interpreten")
    }
}

/// Sortiert Titel, merkt sich die Wahl und bietet das Menü dafür an.
struct SortedSongs<Content: View>: View {
    private struct Key: Equatable { var songs: [Song]; var sort: SongSort; var down: Bool }
    var songs: [Song]
    @ViewBuilder var content: ([Song]) -> Content
    @AppStorage("songSort") private var sort = SongSort.added
    @AppStorage("songSortDown") private var down = true
    @State private var sorted: [Song]?

    var body: some View {
        Group {
            if let sorted { content(sorted) } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .task(id: Key(songs: songs, sort: sort, down: down)) {
            let (list, sort, down) = (songs.map(Store.shared.current), sort, down)
            // Große Mediatheken nicht auf dem Hauptthread sortieren.
            let result = await Task.detached { sort.apply(to: list, down: down) }.value
            if !Task.isCancelled { sorted = result }
        }
        .toolbar {
            Menu("Sortieren", systemImage: "arrow.up.arrow.down") {
                Picker("Sortieren nach", selection: Binding { sort } set: { (sort, down) = ($0, $0.startsDown) }) {
                    ForEach(SongSort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Picker("Reihenfolge", selection: $down) {
                    Text(sort.orders.up).tag(false)
                    Text(sort.orders.down).tag(true)
                }
            }
            .pickerStyle(.inline).tint(.primary)
        }
    }
}

struct SongsView: View {
    @State private var filter = ""
    var body: some View {
        Loader { try await Store.shared.allSongs(refresh: true) } content: { songs in SortedSongs(songs: songs) { list($0) } }
            .searchable(text: $filter, prompt: "Titel filtern")
            .navigationTitle("Titel")
    }

    private func list(_ all: [Song]) -> some View {
        let songs = filter.isEmpty ? all : all.filter { "\($0.title) \($0.artist ?? "") \($0.album ?? "")".localizedStandardContains(filter) }
        return List {
            PlayButtons(songs: songs).listRowSeparator(.hidden).listRowBackground(Color.clear)
            SongRows(songs: songs)
        }
        .listStyle(.plain)
    }
}

struct FavoritesView: View {
    var body: some View {
        Loader { try await Store.shared.call("getStarred2").starred2 } content: { hits in
            MixedResults(artists: hits?.artist ?? [], albums: hits?.album ?? [], songs: hits?.song ?? [], buttons: true)
                .overlay {
                    if (hits?.artist ?? []).isEmpty, (hits?.album ?? []).isEmpty, (hits?.song ?? []).isEmpty {
                        ContentUnavailableView("Noch keine Favoriten", systemImage: "heart", description: Text("Tippe bei Titeln, Alben oder Interpreten auf das Herz."))
                    }
                }
        }
        .navigationTitle("Favoriten")
    }
}

struct MixedResults: View {
    var artists: [Artist]
    var albums: [Album]
    var songs: [Song]
    var buttons = false
    var body: some View {
        List {
            if !artists.isEmpty {
                Section("Interpreten") {
                    ForEach(artists) { a in
                        NavigationLink(value: Route.artist(a.id)) { HStack { Cover(id: a.coverArt, symbol: "music.mic", radius: 30).frame(width: 44); Text(a.name) } }
                    }
                    .listRowBackground(Color.clear)
                }
            }
            if !albums.isEmpty {
                Section("Alben") {
                    ForEach(albums) { a in
                        NavigationLink(value: Route.album(a.id)) {
                            HStack {
                                Cover(id: a.coverArt, radius: 6).frame(width: 44)
                                VStack(alignment: .leading) { Text(a.name); Text(a.artist ?? "").font(.caption).foregroundStyle(.secondary) }.lineLimit(1)
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                }
            }
            if !songs.isEmpty {
                Section("Titel") {
                    if buttons { PlayButtons(songs: songs).listRowBackground(Color.clear) }
                    SongRows(songs: songs)
                }
            }
        }
        .listStyle(.plain)
    }
}

struct SearchView: View {
    @State private var query = ""
    @State private var hits: Payload.Mixed?
    @State private var store = Store.shared
    @State private var downtify = Downtify.shared
    @AppStorage("searchDowntify") private var remote = false
    var body: some View {
        Group {
            if remote, downtify.account != nil { DowntifySearch(query: query) } else { local }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if downtify.account != nil {
                Picker("Quelle", selection: $remote) { Text("Mediathek").tag(false); Text("Downtify").tag(true) }
                    .pickerStyle(.segmented).padding(.horizontal).padding(.vertical, 8).background(.bar)
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: remote && downtify.account != nil ? "Titel suchen oder Link einfügen" : "Suchen")
        .autocorrectionDisabled().textInputAutocapitalization(.never)
        .navigationTitle("Suche")
    }

    private var local: some View {
        MixedResults(artists: hits?.artist ?? [], albums: hits?.album ?? [], songs: hits?.song ?? [])
            .overlay {
                if query.isEmpty {
                    ContentUnavailableView("Musik suchen", systemImage: "magnifyingglass", description: Text("Interpreten, Alben und Titel auf deinem Server"))
                } else if let hits, (hits.artist ?? []).isEmpty, (hits.album ?? []).isEmpty, (hits.song ?? []).isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
            .task(id: query) {
                let text = query.trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty else { hits = nil; return }
                do {
                    try await Task.sleep(for: .milliseconds(300))
                    if store.isOffline {
                        hits = .init(song: Downloads.shared.songs.filter { "\($0.title) \($0.artist ?? "") \($0.album ?? "")".localizedStandardContains(text) })
                    } else {
                        hits = try await store.call("search3", [("query", text), ("artistCount", "10"), ("albumCount", "20"), ("songCount", "50")]).searchResult3 ?? .init()
                    }
                } catch { if !Task.isCancelled { store.error = error.localizedDescription } }
            }
    }
}

struct GenresView: View {
    var body: some View {
        Loader { try await Store.shared.call("getGenres").genres?.genre ?? [] } content: { genres in
            List(genres.sorted { $0.value.localizedStandardCompare($1.value) == .orderedAscending }, id: \.value) { g in
                NavigationLink(value: Route.genre(g.value)) { LabeledContent(g.value, value: "\(g.songCount ?? 0) Titel") }
            }
        }
        .navigationTitle("Genres")
    }
}

struct GenreView: View {
    var name: String
    var body: some View {
        Loader { try await Store.shared.call("getSongsByGenre", [("genre", name), ("count", "500")]).songsByGenre?.song ?? [] } content: { songs in
            List { PlayButtons(songs: songs).listRowSeparator(.hidden).listRowBackground(Color.clear); SongRows(songs: songs) }.listStyle(.plain)
        }
        .navigationTitle(name)
    }
}

struct RadiosView: View {
    var body: some View {
        Loader { try await Store.shared.call("getInternetRadioStations").internetRadioStations?.internetRadioStation ?? [] } content: { radios in
            List(radios) { r in Button(r.name, systemImage: "antenna.radiowaves.left.and.right") { Player.shared.play([r.song]) } }
                .overlay {
                    if radios.isEmpty { ContentUnavailableView("Keine Sender", systemImage: "antenna.radiowaves.left.and.right", description: Text("Lege Sender in der Weboberfläche von Navidrome an.")) }
                }
        }
        .navigationTitle("Radio")
    }
}

struct DownloadsView: View {
    @State private var downloads = Downloads.shared
    @State private var filter = ""
    @State private var library: [Song] = []
    @State private var confirmAll = false
    @State private var confirmDelete = false

    var body: some View {
        let all = downloads.songs
        let songs = filter.isEmpty ? all : all.filter { "\($0.title) \($0.artist ?? "") \($0.album ?? "")".localizedStandardContains(filter) }
        List {
            if !downloads.pending.isEmpty {
                Section("Wird geladen: noch \(downloads.pending.count)") {
                    ForEach(downloads.pending.prefix(5)) { song in
                        VStack(alignment: .leading) {
                            Text(song.title).lineLimit(1)
                            ProgressView(value: min(max(downloads.progress[song.id] ?? 0, 0), 1))
                        }
                    }
                    Button("Abbrechen", role: .destructive) { downloads.cancelPending() }
                }
            }
            if !downloads.failed.isEmpty {
                Section { Button("\(downloads.failed.count) fehlgeschlagen, erneut versuchen", systemImage: "arrow.clockwise") { downloads.retryFailed() } }
            }
            if !songs.isEmpty {
                Section("\(songs.count) Titel") {
                    PlayButtons(songs: songs).listRowBackground(Color.clear)
                    SongRows(songs: songs)
                }
            }
        }
        .listStyle(.plain)
        .overlay {
            if all.isEmpty, downloads.pending.isEmpty, downloads.failed.isEmpty {
                ContentUnavailableView("Keine Downloads", systemImage: "arrow.down.circle", description: Text("Geladene Musik spielt auch ohne Netz."))
            }
        }
        .searchable(text: $filter, prompt: "Downloads durchsuchen")
        .navigationTitle("Downloads")
        .toolbar {
            Menu("Download-Optionen", systemImage: "ellipsis.circle") {
                Button("Ganze Mediathek laden", systemImage: "square.and.arrow.down.on.square") {
                    Store.shared.perform { library = try await Store.shared.allSongs(refresh: true); confirmAll = true }
                }
                Button("Alle Downloads löschen", systemImage: "trash", role: .destructive) { confirmDelete = true }.disabled(all.isEmpty)
            }
            .tint(.primary)
        }
        .alert("Ganze Mediathek laden?", isPresented: $confirmAll) {
            Button("\(library.count) Titel laden") { downloads.add(library) }
            Button("Abbrechen", role: .cancel) {}
        } message: { Text("Das kann lange dauern und viel Speicher belegen. Du kannst jederzeit abbrechen.") }
        .alert("Alle Downloads löschen?", isPresented: $confirmDelete) {
            Button("Löschen", role: .destructive) { downloads.removeAll() }
            Button("Abbrechen", role: .cancel) {}
        } message: { Text("Die Musik auf deinem Server bleibt erhalten.") }
    }
}
