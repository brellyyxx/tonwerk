import SwiftUI

struct LibrarySection: Codable, Identifiable, Hashable {
    enum Kind: String, Codable, CaseIterable {
        case playlists, artists, albums, songs, favorites, genres, radios, downloads, newest
        var title: String {
            switch self {
            case .playlists: "Playlists"
            case .artists: "Interpreten"
            case .albums: "Alben"
            case .songs: "Titel"
            case .favorites: "Favoriten"
            case .genres: "Genres"
            case .radios: "Radio"
            case .downloads: "Downloads"
            case .newest: "Zuletzt hinzugefügt"
            }
        }
        var symbol: String {
            switch self {
            case .playlists: "music.note.list"
            case .artists: "music.mic"
            case .albums: "square.stack"
            case .songs: "music.note"
            case .favorites: "star"
            case .genres: "guitars"
            case .radios: "antenna.radiowaves.left.and.right"
            case .downloads: "arrow.down.circle"
            case .newest: "clock"
            }
        }
        var route: Route {
            switch self {
            case .playlists: .playlists
            case .artists: .artists
            case .albums: .allAlbums
            case .songs: .songs
            case .favorites: .favorites
            case .genres: .genres
            case .radios: .radios
            case .downloads: .downloads
            case .newest: .albumList("newest", title)
            }
        }
    }
    var kind: Kind
    var on = true
    var id: Kind { kind }

    /// Gespeicherte Reihenfolge, ergänzt um Einträge, die noch nicht gespeichert waren.
    static func load() -> [LibrarySection] {
        let saved = Folder.load([LibrarySection].self, "library.json") ?? []
        return saved + Kind.allCases.filter { k in !saved.contains { $0.kind == k } }.map { LibrarySection(kind: $0) }
    }
}

struct LibraryEditor: View {
    @State private var sections = LibrarySection.load()
    var body: some View {
        List {
            Section {
                ForEach($sections) { $s in Toggle(isOn: $s.on) { Label(s.kind.title, systemImage: s.kind.symbol) } }
                    .onMove { sections.move(fromOffsets: $0, toOffset: $1) }
            } footer: { Text("Zum Sortieren rechts am Griff ziehen. „Zuletzt hinzugefügt“ mit den Covern steht immer unter der Liste.") }
        }
        .environment(\.editMode, .constant(.active))
        .onChange(of: sections) { Folder.save(sections, "library.json") }
        .navigationTitle("Mediathek anpassen").navigationBarTitleDisplayMode(.inline)
    }
}

struct LibraryView: View {
    @State private var store = Store.shared
    @State private var newest: [Album] = []
    @State private var sections = LibrarySection.load()
    @State private var editing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                RootHeader(title: "Mediathek") {
                    GlassMenu {
                        Button("Mediathek anpassen", systemImage: "slider.horizontal.3") { editing = true }
                        GlassChoice("Offline-Modus", on: store.offlineMode) { store.offlineMode.toggle() }
                    } label: { RoundIcon("Mediathek-Optionen", "ellipsis") }
                    .tint(.primary)
                }
                .padding(.bottom, 6)
                ForEach(sections.filter { $0.on && $0.kind != .newest }) { section in
                    NavigationLink(value: section.kind.route) {
                        HStack(spacing: 15) {
                            Image(systemName: section.kind.symbol).foregroundStyle(.tint).frame(width: 28).accessibilityHidden(true)
                            Text(section.kind.title)
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary).accessibilityHidden(true)
                        }
                        .font(.title3).padding(.trailing, 20).frame(minHeight: 50).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    Divider()
                }
                .padding(.leading, 20)
                if !newest.isEmpty, sections.contains(where: { $0.kind == .newest && $0.on }) {
                    NavigationLink(value: Route.albumList("newest", "Zuletzt hinzugefügt")) {
                        HStack(spacing: 5) { Text("Zuletzt hinzugefügt").font(.title2.bold()); Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.secondary) }
                    }
                    .buttonStyle(.plain).padding(.horizontal, 20).padding(.top, 28).padding(.bottom, 12)
                    AlbumGrid(albums: newest, from: "neu")
                }
            }
            .padding(.bottom)
        }
        .rootPage()
        .onAppear { sections = LibrarySection.load() }
        .sheet(isPresented: $editing, onDismiss: { withAnimation(.smooth(duration: 0.3)) { sections = LibrarySection.load() } }) {
            NavigationStack { LibraryEditor().toolbar { Button("Fertig") { editing = false } } }
        }
        .task(id: store.context) {
            let new = try? await store.albums("newest", size: 20)
            withAnimation(.smooth(duration: 0.4)) { newest = new ?? newest }
        }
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
                            NavigationLink(value: Route.artist(artist)) { Text(album.artist ?? "").font(.title3) }.buttonStyle(.borderless).fixedSize()
                        } else { Text(album.artist ?? "").font(.title3) }
                        Text([album.genre, album.year.map(String.init), songs.allSatisfy(\.isLossless) && !songs.isEmpty ? "Lossless" : nil, "\(songs.count) Titel"]
                            .compactMap { $0 }.joined(separator: " · ")).font(.footnote.weight(.semibold)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        PlayButtons(songs: songs, plain: true).padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 8)
                    }
                    .listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.clear)
                    let discs = Set(songs.map { $0.discNumber ?? 1 }).sorted()
                    if discs.count > 1 {
                        ForEach(discs, id: \.self) { disc in Section("CD \(disc)") { rows(songs, album, songs.indices.filter { (songs[$0].discNumber ?? 1) == disc }) } }
                    } else { rows(songs, album, Array(songs.indices)) }
                }
                .listStyle(.plain)
                .modifier(HeroPage(cover: album.coverArt, title: album.name))
                .toolbar {
                    DownloadButton(songs: songs, round: true).tint(.primary)
                    GlassMenu {
                        let starred = store.isStarred(album.id, album.starred)
                        Button(starred ? "Kein Favorit mehr" : "Favorit", systemImage: starred ? "star.slash" : "star") { store.setStar(!starred, album.id, param: "albumId", song: nil) }
                        GlassSubmenu("Bewerten", "star.leadinghalf.filled") {
                            ForEach((0...5).reversed(), id: \.self) { n in Button(n == 0 ? "Keine Bewertung" : String(repeating: "★", count: n)) { store.setRating(n, album.id) } }
                        }
                        Button("Als Nächstes", systemImage: "text.line.first.and.arrowtriangle.forward") { Player.shared.playNext(songs) }
                        Button("Ans Ende der Warteschlange", systemImage: "text.append") { Player.shared.enqueue(songs) }
                        Button("Zu Playlist hinzufügen", systemImage: "text.badge.plus") { store.addToPlaylist = SongBatch(songs: songs) }
                    } label: { RoundIcon("Album-Optionen", "ellipsis") }
                    .tint(.primary)
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private func rows(_ songs: [Song], _ album: Album, _ indices: [Int]) -> some View {
        ForEach(indices, id: \.self) { SongRow(songs: songs, index: $0, numbered: true, owner: album.artist) }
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
                                    .buttonStyle(Pill(plain: true))
                                Button { store.perform { Player.shared.play(try await store.artistSongs(id), shuffle: true) } } label: { PillLabel("Zufall", "shuffle") }
                                    .buttonStyle(Pill(filled: false))
                            }
                            .padding(.horizontal, 20).padding(.top, 14)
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
                .toolbar {
                    GlassMenu {
                        let starred = store.isStarred(id, artist.starred)
                        Button(starred ? "Kein Favorit mehr" : "Favorit", systemImage: starred ? "star.slash" : "star") { store.setStar(!starred, id, param: "artistId", song: nil) }
                        Button("Alles herunterladen", systemImage: "arrow.down.circle") { store.perform { Downloads.shared.add(try await store.artistSongs(id)) } }
                    } label: { RoundIcon("Interpret-Optionen", "ellipsis") }
                    .tint(.primary)
                }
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
            GlassMenu {
                ForEach(SongSort.allCases, id: \.self) { item in
                    GlassChoice(item.rawValue, on: sort == item) { (sort, down) = (item, item.startsDown) }
                }
                Divider().padding(.vertical, 6)
                GlassChoice(sort.orders.up, on: !down) { down = false }
                GlassChoice(sort.orders.down, on: down) { down = true }
            } label: { RoundIcon("Sortieren", "arrow.up.arrow.down") }
            .tint(.primary)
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
                        ContentUnavailableView("Noch keine Favoriten", systemImage: "star", description: Text("Tippe bei Titeln, Alben oder Interpreten auf den Stern."))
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
                        NavigationLink(value: Route.album(a.id, from: "suche")) {
                            HStack {
                                Cover(id: a.coverArt, radius: 6).frame(width: 44).modifier(ZoomSource(id: "suche" + a.id, radius: 6))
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
    @FocusState private var focused: Bool
    var body: some View {
        // ZStack statt Group: Eine Group reicht den Kopf an ihren Inhalt weiter. Baut der sich neu auf, verlöre das Suchfeld die Tastatur.
        ZStack {
            if remote, downtify.account != nil { DowntifySearch(query: query) } else { local }
        }
        .scrollDismissesKeyboard(.immediately)
        // Eigener Kopf: Der große Titel von iOS federt beim Ziehen mit, der Umschalter darunter nicht, beide lägen übereinander.
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 10) {
                RootHeader(title: "Suche") {}
                field.padding(.horizontal, 20)
                if downtify.account != nil {
                    Picker("Quelle", selection: $remote) { Text("Mediathek").tag(false); Text("Downtify").tag(true) }
                        .pickerStyle(.segmented).padding(.horizontal, 20)
                }
            }
            .padding(.bottom, 10).background(Color(.systemBackground))
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationTitle("Suche")
    }

    private var field: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField(remote && downtify.account != nil ? "Titel suchen oder Link einfügen" : "Suchen", text: $query)
                    .focused($focused).submitLabel(.search).autocorrectionDisabled().textInputAutocapitalization(.never)
                    .accessibilityAddTraits(.isSearchField)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 32, height: 44).contentShape(.rect) }
                        .buttonStyle(.plain).accessibilityLabel("Suchtext löschen")
                }
            }
            .padding(.horizontal, 10).frame(minHeight: 44)
            .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 12))
            .contentShape(.rect).onTapGesture { focused = true }
            if focused { Button("Abbrechen") { query = ""; focused = false }.transition(.move(edge: .trailing).combined(with: .opacity)) }
        }
        .animation(.smooth(duration: 0.25), value: focused)
    }

    private var local: some View {
        MixedResults(artists: hits?.artist ?? [], albums: hits?.album ?? [], songs: hits?.song ?? [])
            .overlay {
                if query.isEmpty { GenreTiles() } else if let hits, (hits.artist ?? []).isEmpty, (hits.album ?? []).isEmpty, (hits.song ?? []).isEmpty {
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

/// Bunte Kacheln zum Stöbern, solange nichts gesucht wird.
private struct GenreTiles: View {
    var body: some View {
        Loader { try await Store.shared.call("getGenres").genres?.genre ?? [] } content: { genres in
            if genres.isEmpty {
                ContentUnavailableView("Musik suchen", systemImage: "magnifyingglass", description: Text("Interpreten, Alben und Titel auf deinem Server"))
            } else {
                // Die meistgenutzten zuerst.
                let sorted = genres.sorted { ($0.songCount ?? 0) > ($1.songCount ?? 0) }
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Nach Genre stöbern").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                            ForEach(sorted.indices, id: \.self) { i in
                                NavigationLink(value: Route.genre(sorted[i].value)) { GenreTile(name: sorted[i].value, index: i) }.buttonStyle(Press())
                            }
                        }
                    }
                    .padding(.horizontal, 20).padding(.vertical, 12)
                }
                .background(Color(.systemBackground))
            }
        }
    }
}

private struct GenreTile: View {
    /// Alle Farben tragen weiße, fette Schrift mit mindestens 3:1.
    private static let colors: [UInt32] = [0xE0284F, 0xC96A00, 0xB51717, 0x087A9C, 0xC9308B, 0x23854A, 0x5C6475, 0x4457D6, 0x8A3FD1, 0x9A7400]
    var name: String
    var index: Int
    @State private var album: Album?

    var body: some View {
        let hex = Self.colors[index % Self.colors.count]
        let color = Color(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
        LinearGradient(colors: [color, color.mix(with: .black, by: 0.3)], startPoint: .topLeading, endPoint: .bottomTrailing)
            .frame(height: 112)
            .overlay(alignment: .topTrailing) {
                if let album {
                    Cover(id: album.coverArt, radius: 8).frame(width: 84)
                        // Flächiger Schatten statt weicher: Den müsste iOS beim Scrollen für jede Kachel neu rechnen.
                        .background { RoundedRectangle(cornerRadius: 8).fill(.black.opacity(0.22)).offset(x: -3, y: 4) }
                        .rotationEffect(.degrees(14)).offset(x: 14, y: 12).transition(.scale(scale: 0.7).combined(with: .opacity))
                }
            }
            .overlay(alignment: .bottomLeading) {
                Text(name).font(.headline).foregroundStyle(.white).lineLimit(2).padding(12)
            }
            .clipShape(.rect(cornerRadius: 12)).contentShape(.rect)
            .task(id: name) {
                guard album == nil else { return }
                let new = try? await Store.shared.albums("byGenre", size: 1, extra: [("genre", name)]).first
                withAnimation(.spring(duration: 0.4, bounce: 0.3)) { album = new }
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
            GlassMenu {
                Button("Ganze Mediathek laden", systemImage: "square.and.arrow.down.on.square") {
                    Store.shared.perform { library = try await Store.shared.allSongs(refresh: true); confirmAll = true }
                }
                Button("Alle Downloads löschen", systemImage: "trash", role: .destructive) { confirmDelete = true }.disabled(all.isEmpty)
            } label: { RoundIcon("Download-Optionen", "ellipsis") }
            .tint(.primary)
        }
        .glassAlert("Ganze Mediathek laden?", isPresented: $confirmAll) {
            Button("\(library.count) Titel laden") { downloads.add(library) }
            Button("Abbrechen", role: .cancel) {}
        } message: { Text("Das kann lange dauern und viel Speicher belegen. Du kannst jederzeit abbrechen.") }
        .glassAlert("Alle Downloads löschen?", isPresented: $confirmDelete) {
            Button("Löschen", role: .destructive) { downloads.removeAll() }
            Button("Abbrechen", role: .cancel) {}
        } message: { Text("Die Musik auf deinem Server bleibt erhalten.") }
    }
}
