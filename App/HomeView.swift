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
                ForEach(sections.filter(\.on)) { Shelf(kind: $0.kind).id("\($0.kind)-\(reload)") }
            }
            .padding(.vertical)
        }
        .refreshable { reload += 1 }
        .navigationTitle("Start")
        .toolbar {
            Button("Start anpassen", systemImage: "slider.horizontal.3") { editing = true }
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
    @State private var albums: [Album] = []
    @State private var playlists: [Playlist] = []
    @State private var radios: [Radio] = []
    @State private var failed = false
    @State private var store = Store.shared

    var body: some View {
        // Der VStack ist auch ohne Inhalt vorhanden, sonst würde .task nie starten.
        VStack(spacing: 0) { content.padding(.bottom, 26) }.frame(maxWidth: .infinity).task(id: store.context) {
            failed = false
            do {
                switch kind {
                case .quick: break
                case .playlists: playlists = try await store.call("getPlaylists").playlists?.playlist ?? []
                case .radios: radios = try await store.call("getInternetRadioStations").internetRadioStations?.internetRadioStation ?? []
                case .resume: albums = try await store.albums("recent", size: 1)
                case .newest, .recent, .frequent, .random: albums = try await store.albums(kind.rawValue)
                }
            } catch { failed = !Task.isCancelled }
        }
    }

    @ViewBuilder private var content: some View {
        switch kind {
        case .resume:
            if let album = albums.first {
                NavigationLink(value: Route.album(album.id)) {
                    HStack(spacing: 16) {
                        Cover(id: album.coverArt).frame(width: 110)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(kind.title).font(.caption.weight(.semibold)).foregroundStyle(.tint)
                            Text(album.name).font(.title3.bold()).lineLimit(2)
                            Text(album.artist ?? "").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                            Button("Abspielen", systemImage: "play.fill") {
                                store.perform { Player.shared.play(try await store.albumSongs(album.id)) }
                            }
                            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.small).padding(.top, 4)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding().background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 18))
                }
                .buttonStyle(.plain).padding(.horizontal)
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
                    NavigationLink(value: Route.playlist(p)) { Tile(title: p.name, subtitle: "\(p.songCount ?? 0) Titel", cover: p.coverArt).frame(width: 140) }
                }
            }
        case .radios:
            row(radios.isEmpty, Route.radios) {
                ForEach(radios) { r in
                    Button { Player.shared.play([r.song]) } label: { Tile(title: r.name, symbol: "antenna.radiowaves.left.and.right").frame(width: 140) }
                }
            }
        case .newest, .recent, .frequent, .random:
            row(albums.isEmpty, Route.albumList(kind.rawValue, kind.title)) {
                ForEach(albums) { a in
                    NavigationLink(value: Route.album(a.id)) { Tile(title: a.name, subtitle: a.artist, cover: a.coverArt).frame(width: 140) }
                }
            }
        }
    }

    private func quick(_ title: String, _ symbol: String, _ action: @escaping @MainActor () async throws -> Void) -> some View {
        Button { store.perform(action) } label: {
            VStack(spacing: 8) {
                Image(systemName: symbol).font(.title3).frame(height: 26).foregroundStyle(.tint)
                Text(title).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 14).background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func row(_ empty: Bool, _ route: Route, @ViewBuilder _ items: () -> some View) -> some View {
        if !empty {
            VStack(alignment: .leading, spacing: 10) {
                NavigationLink(value: route) {
                    HStack(spacing: 4) { Text(kind.title).font(.title3.bold()); Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tint) }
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
