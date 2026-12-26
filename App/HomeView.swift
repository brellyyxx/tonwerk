import SwiftUI

struct HomeSection: Codable, Identifiable, Hashable {
    enum Kind: String, Codable, CaseIterable {
        case resume, recent, newest, playlists, quick, frequent, radios, random
        var title: String {
            switch self {
            case .resume: "Top-Auswahl für dich"
            case .quick: "Schnellstart"
            case .playlists: "Deine Playlists"
            case .radios: "Radiosender"
            case .newest: "Neu hinzugefügt"
            case .recent: "Zuletzt gespielt"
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
    @State private var store = Store.shared
    @State private var reload = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                RootHeader(title: "Start") {
                    NavigationLink(value: Route.settings(.server)) {
                        Text(store.api?.user.prefix(1).uppercased() ?? "").font(.headline).foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(LinearGradient(colors: [Color(.systemGray2), Color(.systemGray3)], startPoint: .top, endPoint: .bottom), in: .circle)
                            .frame(width: 44, height: 44).contentShape(.circle)
                    }
                    .buttonStyle(.plain).accessibilityLabel("Konto und Server")
                }
                .padding(.bottom, 14)
                if store.isOffline {
                    HStack {
                        Label(store.offlineMode ? "Offline-Modus" : "Kein Netz", systemImage: "wifi.slash")
                        Spacer()
                        if store.offlineMode { Button("Ausschalten") { store.offlineMode = false } }
                    }
                    .padding().background(.quaternary, in: .rect(cornerRadius: 14)).padding(.horizontal, 20).padding(.bottom, 26)
                }
                ForEach(sections.filter(\.on)) { Shelf(kind: $0.kind).id("\($0.kind)-\(reload)") }
            }
            .padding(.bottom)
        }
        .refreshable { reload += 1 }
        .rootPage()
        .onAppear { sections = HomeSection.load() }
    }
}

/// Hohe Karte in der Farbe ihres Covers.
private struct PickCard: View {
    var label: String
    var album: Album
    var zoom: String
    @State private var tone: Tone?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            Color.clear.frame(width: 262, height: 352)
                .background(alignment: .top) {
                    Cover(id: album.coverArt, large: true, radius: 0).frame(width: 262)
                        .mask(LinearGradient(stops: [.init(color: .black, location: 0.78), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                }
                .overlay(alignment: .bottom) {
                    VStack(spacing: 3) {
                        Text(album.name).font(.headline).lineLimit(1)
                        Text(album.artist ?? "").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        Text("\(album.songCount ?? 0) Titel").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16).padding(.bottom, 14)
                }
                .background(tone?.color ?? Color(.secondarySystemBackground))
                .clipShape(.rect(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5) }
                .modifier(ZoomSource(id: zoom, radius: 14))
        }
        .frame(width: 262).contentShape(.rect).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .combine)
        .task(id: album.coverArt) {
            let new = await Covers.shared.tone(album.coverArt)
            withAnimation(.easeOut(duration: 0.3)) { tone = new }
        }
    }
}

/// Karten treten am Rand der Reihe leicht zurück.
private struct Recede: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content: Content) -> some View {
        content.scrollTransition(axis: .horizontal) { [still] view, phase in
            view.scaleEffect(phase.isIdentity || still ? 1 : 0.93).opacity(phase.isIdentity || still ? 1 : 0.65)
        }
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
    @State private var picks: [(label: String, album: Album)] = []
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
                    var found: [(label: String, album: Album)] = []
                    for (label, type, count) in [("Weiterhören", "recent", 1), ("Neu auf deinem Server", "newest", 1), ("Oft gehört", "frequent", 2), ("Zum Entdecken", "random", 4)] {
                        for album in try await store.albums(type, size: count) where !found.contains(where: { $0.album.id == album.id }) { found.append((label, album)) }
                    }
                    withAnimation(.smooth(duration: 0.4)) { picks = found }
                case .newest, .recent, .frequent, .random:
                    let new = try await store.albums(kind.rawValue)
                    withAnimation(.smooth(duration: 0.4)) { albums = new }
                }
            } catch { failed = !Task.isCancelled }
        }
    }

    @ViewBuilder private var content: some View {
        switch kind {
        case .resume:
            if !picks.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(kind.title).font(.title2.bold()).padding(.horizontal, 20).accessibilityAddTraits(.isHeader)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 12) {
                            ForEach(picks, id: \.album.id) { pick in
                                NavigationLink(value: Route.album(pick.album.id, from: "auswahl")) { PickCard(label: pick.label, album: pick.album, zoom: "auswahl" + pick.album.id) }.buttonStyle(Press())
                                    .modifier(Recede())
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .contentMargins(.horizontal, 20, for: .scrollContent).scrollTargetBehavior(.viewAligned)
                }
            }
        case .quick:
            HStack(spacing: 12) {
                quick("Zufallsmix", "shuffle") { Player.shared.play(try await store.randomSongs()) }
                quick("Zufallsalbum", "square.stack") {
                    guard let album = try await store.albums("random", size: 1).first else { return }
                    Player.shared.play(try await store.albumSongs(album.id))
                }
                quick("Favoriten", "star") {
                    Player.shared.play(try await store.call("getStarred2").starred2?.song ?? [], shuffle: true)
                }
            }
            .padding(.horizontal, 20)
        case .playlists:
            row(playlists.isEmpty, Route.playlists) {
                ForEach(playlists) { p in
                    NavigationLink(value: Route.playlist(p)) { Tile(title: p.name, subtitle: "\(p.songCount ?? 0) Titel", cover: p.coverArt).frame(width: 160) }
                }
            }
        case .radios:
            row(radios.isEmpty, Route.radios) {
                ForEach(radios) { r in
                    Button { Player.shared.play([r.song]) } label: { Tile(title: r.name, symbol: "antenna.radiowaves.left.and.right").frame(width: 160) }
                }
            }
        case .newest, .recent, .frequent, .random:
            row(albums.isEmpty, Route.albumList(kind.rawValue, kind.title)) {
                ForEach(albums) { a in
                    NavigationLink(value: Route.album(a.id, from: kind.rawValue)) { Tile(title: a.name, subtitle: a.artist, cover: a.coverArt, zoom: kind.rawValue + a.id).frame(width: 160) }
                        .modifier(Recede())
                }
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
        .buttonStyle(Press())
    }

    @ViewBuilder private func row(_ empty: Bool, _ route: Route, @ViewBuilder _ items: () -> some View) -> some View {
        if !empty {
            VStack(alignment: .leading, spacing: 10) {
                NavigationLink(value: route) {
                    HStack(spacing: 4) { Text(kind.title).font(.title2.bold()); Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.secondary) }
                        .frame(minHeight: 32).contentShape(.rect)
                }
                .buttonStyle(.plain).padding(.horizontal, 20)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14, content: items).buttonStyle(Press()).padding(.horizontal, 20)
                }
            }
        } else if failed, !store.isOffline {
            Text("\(kind.title): konnte nicht geladen werden").font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 20)
        }
    }
}
