import SwiftUI

struct HomeSection: Codable, Identifiable, Hashable {
    enum Kind: String, Codable, CaseIterable {
        case resume, quick, playlists, radios, newest, recent, frequent, random
        var title: String {
            switch self {
            case .resume: "Weiterhören"
            case .quick: "Schnellstart"
            case .playlists: "Deine Playlists"
            case .radios: "Radiosender"
            case .newest: "Neu hinzugefügt"
            case .recent: "Zuletzt gehört"
            case .frequent: "Meistgehört"
            case .random: "Zum Entdecken"
            }
        }
    }
    var kind: Kind
    var on = true
    var id: Kind { kind }

    /// Gespeicherte Reihenfolge, ergänzt um Bereiche, die noch nicht gespeichert waren.
    static func load() -> [HomeSection] {
        let saved = Folder.load([HomeSection].self, "home.json") ?? []
        return saved + Kind.allCases.filter { k in !saved.contains { $0.kind == k } }.map { HomeSection(kind: $0) }
    }
}

struct HomeView: View {
    @State private var sections = HomeSection.load()
    @State private var editing = false
    @State private var store = Store.shared
    @State private var reload = 0
    /// Das Cover, das im großen Regal gerade vorn steht.
    @State private var front: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if store.isOffline {
                    HStack {
                        Label(store.offlineMode ? "Offline-Modus" : "Kein Netz", systemImage: "wifi.slash")
                        Spacer()
                        if store.offlineMode { Button("Ausschalten") { store.offlineMode = false } }
                    }
                    .padding().background(.quaternary, in: .rect(cornerRadius: 12)).padding(.horizontal).padding(.bottom, 26)
                }
                ForEach(sections.filter(\.on)) { Shelf(kind: $0.kind, front: $front).id("\($0.kind)-\(reload)") }
            }
            .padding(.vertical)
        }
        .refreshable { reload += 1 }
        .background(Ambience(cover: front ?? Player.shared.song?.coverArt))
        .navigationTitle("Start")
        .toolbar {
            Button("Start anpassen", systemImage: "slider.horizontal.3") { editing = true }.tint(.primary)
        }
        .sheet(isPresented: $editing) {
            NavigationStack {
                HomeEditor()
                .navigationTitle("Start anpassen").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Fertig") { editing = false } }
            }
        }
        .onChange(of: editing) { if !editing { sections = HomeSection.load() } }
        .onAppear { sections = HomeSection.load() }
    }
}

struct HomeEditor: View {
    @State private var sections = HomeSection.load()
    var body: some View {
        List {
            ForEach($sections) { $s in Toggle(s.kind.title, isOn: $s.on) }
                .onMove { sections.move(fromOffsets: $0, toOffset: $1) }
        }
        .environment(\.editMode, .constant(.active))
        .onChange(of: sections) { Folder.save(sections, "home.json") }
    }
}

private struct Shelf: View {
    var kind: HomeSection.Kind
    @Binding var front: String?
    @State private var focused: String?
    @State private var fresh = false
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var albums: [Album] = []
    @State private var playlists: [Playlist] = []
    @State private var radios: [Radio] = []
    @State private var failed = false
    @State private var store = Store.shared

    var body: some View {
        // Der VStack ist auch ohne Inhalt vorhanden, sonst würde .task nie starten.
        VStack(spacing: 0) { content.padding(.bottom, 32) }.frame(maxWidth: .infinity).task(id: store.context) {
            failed = false
            do {
                switch kind {
                case .quick: break
                case .playlists: playlists = try await store.call("getPlaylists").playlists?.playlist ?? []
                case .radios: radios = try await store.call("getInternetRadioStations").internetRadioStations?.internetRadioStation ?? []
                case .resume:
                    let recent = try await store.albums("recent", size: 8)
                    // Beim ersten Start gibt es noch keinen Verlauf.
                    fresh = recent.isEmpty
                    albums = fresh ? try await store.albums("random", size: 8) : recent
                    front = albums.first?.coverArt
                case .newest, .recent, .frequent, .random: albums = try await store.albums(kind.rawValue)
                }
            } catch { failed = !Task.isCancelled }
        }
    }

    @ViewBuilder private var content: some View {
        switch kind {
        case .resume:
            if !albums.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text(fresh ? "Für den Anfang" : kind.title).font(.display(.title3)).padding(.horizontal).accessibilityAddTraits(.isHeader)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 16) {
                            ForEach(albums) { album in
                                stage(album)
                                    .containerRelativeFrame(.horizontal) { width, _ in min(width * 0.82, 360) }
                                    .scrollTransition(.interactive) { [still] card, phase in
                                        card.scaleEffect(1 - abs(phase.value) * 0.08)
                                            .rotation3DEffect(.degrees(still ? 0 : phase.value * -22), axis: (0, 1, 0), perspective: 0.5)
                                    }
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .contentMargins(.horizontal, 20, for: .scrollContent)
                    .scrollTargetBehavior(.viewAligned).scrollPosition(id: $focused).scrollClipDisabled()
                    .onChange(of: focused) { if let hit = albums.first(where: { $0.id == focused }) { front = hit.coverArt } }
                }
            }
        case .quick:
            HStack(spacing: 12) {
                quick("Zufallsmix", "shuffle") { Player.shared.play(try await store.randomSongs()) }
                quick("Zufallsalbum", "square.stack") {
                    guard let album = try await store.albums("random", size: 1).first else { return }
                    Player.shared.play(try await store.albumSongs(album.id))
                }
                quick("Favoriten", "heart") {
                    Player.shared.play(try await store.call("getStarred2").starred2?.song ?? [], shuffle: true)
                }
            }
            .padding(.horizontal)
        case .playlists:
            row(playlists.isEmpty, Route.playlists) {
                ForEach(playlists) { p in
                    NavigationLink(value: Route.playlist(p)) { Tile(title: p.name, subtitle: "\(p.songCount ?? 0) Titel", cover: p.coverArt).frame(width: 156) }
                }
            }
        case .radios:
            row(radios.isEmpty, Route.radios) {
                ForEach(radios) { r in
                    Button { Player.shared.play([r.song]) } label: { Tile(title: r.name, symbol: "antenna.radiowaves.left.and.right").frame(width: 156) }
                }
            }
        case .newest, .recent, .frequent, .random:
            row(albums.isEmpty, Route.albumList(kind.rawValue, kind.title)) {
                ForEach(albums) { a in
                    NavigationLink(value: Route.album(a.id)) { Tile(title: a.name, subtitle: a.artist, cover: a.coverArt).frame(width: 156) }
                }
            }
        }
    }

    /// Großes Cover zum Durchwischen, der Knopf spielt sofort los.
    private func stage(_ album: Album) -> some View {
        NavigationLink(value: Route.album(album.id)) {
            VStack(alignment: .leading, spacing: 4) {
                Cover(id: album.coverArt, large: true, radius: 24).shadow(color: .black.opacity(0.3), radius: 18, y: 10).padding(.bottom, 10)
                Text(album.name).font(.display(.title2)).lineLimit(1).minimumScaleFactor(0.7)
                Text(album.artist ?? "").foregroundStyle(.secondary).lineLimit(1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) {
            Color.clear.aspectRatio(1, contentMode: .fit).overlay(alignment: .bottomTrailing) {
                Button { store.perform { Player.shared.play(try await store.albumSongs(album.id)) } } label: {
                    Image(systemName: "play.fill").font(.title2).frame(width: 60, height: 60)
                }
                .buttonStyle(Pill(wide: false)).shadow(color: .black.opacity(0.35), radius: 10, y: 4)
                .padding(16).accessibilityLabel("\(album.name) abspielen")
            }
        }
    }

    private func quick(_ title: String, _ symbol: String, _ action: @escaping @MainActor () async throws -> Void) -> some View {
        Button { store.perform(action) } label: {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: symbol).font(.title2.weight(.semibold)).frame(height: 28).foregroundStyle(.tint)
                Text(title).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(14).background(.primary.opacity(0.09), in: .rect(cornerRadius: 20))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func row(_ empty: Bool, _ route: Route, @ViewBuilder _ items: () -> some View) -> some View {
        if !empty {
            VStack(alignment: .leading, spacing: 10) {
                NavigationLink(value: route) {
                    HStack(spacing: 4) { Text(kind.title).font(.display(.title3)); Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.secondary) }
                        .frame(minHeight: 32).contentShape(.rect)
                }
                .buttonStyle(.plain).padding(.horizontal)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14, content: items).buttonStyle(.plain).padding(.horizontal)
                }
            }
        } else if failed, !store.isOffline {
            Text("\(kind.title): konnte nicht geladen werden").font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
        }
    }
}
