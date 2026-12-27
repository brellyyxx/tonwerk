import SwiftUI

/// Lädt Daten und zeigt Ladezustand, Fehler und Inhalt.
struct Loader<T, Content: View>: View {
    var load: () async throws -> T
    @ViewBuilder var content: (T) -> Content
    @State private var value: T?
    @State private var error: String?
    @State private var attempt = 0
    @State private var store = Store.shared

    init(_ load: @escaping () async throws -> T, @ViewBuilder content: @escaping (T) -> Content) {
        self.load = load
        self.content = content
    }

    var body: some View {
        Group {
            if let value { content(value) } else if let error {
                ContentUnavailableView {
                    Label("Nicht geladen", systemImage: "wifi.exclamationmark")
                } description: { Text(error) } actions: { Button("Erneut versuchen") { attempt += 1 } }
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .task(id: "\(attempt)-\(store.context)") { await run() }
        .refreshable { await run() }
    }

    private func run() async {
        error = nil
        do {
            let new = try await load()
            withAnimation(.smooth(duration: 0.3)) { value = new }
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}

func time(_ seconds: Double) -> String {
    let s = max(Int(seconds), 0)
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}

struct Stars: View {
    var id: String
    var server: Int?
    var gap: CGFloat = 0
    @State private var store = Store.shared
    var body: some View {
        let rating = store.rating(id, server)
        HStack(spacing: gap) {
            ForEach(1...5, id: \.self) { n in
                Button { store.setRating(n == rating ? 0 : n, id) } label: {
                    Image(systemName: n <= rating ? "star.fill" : "star").frame(width: 30, height: 40).contentShape(.rect)
                }
                .accessibilityLabel("\(n) Sterne")
                .accessibilityAddTraits(n == rating ? .isSelected : [])
            }
        }
        .font(.callout).buttonStyle(.plain).foregroundStyle(.tint)
    }
}

struct DownloadButton: View {
    var songs: [Song]
    /// Als runder Knopf in der Navigationsleiste.
    var round = false
    @State private var downloads = Downloads.shared
    var body: some View {
        let missing = songs.filter { !downloads.has($0.id) }
        let waiting = missing.contains { downloads.isPending($0.id) }
        let act = { missing.isEmpty ? downloads.remove(songs.map(\.id)) : downloads.add(songs) }
        Group {
            if round {
                GlassButton(action: act, label: { RoundIcon("Herunterladen", missing.isEmpty ? "checkmark" : waiting ? "ellipsis" : "arrow.down") })
            } else {
                Button(action: act) { Image(systemName: missing.isEmpty ? "checkmark.circle.fill" : waiting ? "arrow.down.circle.dotted" : "arrow.down.circle")
                    .font(.title3).frame(width: 44, height: 44).contentShape(.rect) }
            }
        }
        .foregroundStyle(round ? AnyShapeStyle(.primary) : AnyShapeStyle(.tint))
        .disabled(songs.isEmpty || waiting)
        .accessibilityLabel(missing.isEmpty ? "Download entfernen" : waiting ? "Wird geladen" : "Herunterladen")
    }
}

struct PlayButtons: View {
    var songs: [Song]
    var plain = false
    var body: some View {
        let playable = Store.shared.isOffline ? songs.filter { Downloads.shared.has($0.id) } : songs
        HStack(spacing: 10) {
            Button { Player.shared.play(playable) } label: { PillLabel("Abspielen", "play.fill") }
                .buttonStyle(Pill(plain: plain)).accessibilityIdentifier("playAll")
            Button { Player.shared.play(playable, shuffle: true) } label: {
                PillLabel("Zufall", "shuffle")
            }
            .buttonStyle(Pill(filled: false))
        }
        .disabled(playable.isEmpty)
    }
}

/// Label würde sein Symbol in Listen in der Akzentfarbe zeichnen, auf dem gefüllten Knopf also unsichtbar.
struct PillLabel: View {
    var title, symbol: String
    init(_ title: String, _ symbol: String) { (self.title, self.symbol) = (title, symbol) }
    var body: some View { HStack(spacing: 8) { Image(systemName: symbol).accessibilityHidden(true); Text(title) } }
}

struct SongMenu: View {
    var song: Song
    var body: some View {
        let store = Store.shared, downloads = Downloads.shared, starred = store.isStarred(song.id, song.starred)
        Button("Als Nächstes", systemImage: "text.line.first.and.arrowtriangle.forward") { Player.shared.playNext([song]) }
        Button("Ans Ende der Warteschlange", systemImage: "text.append") { Player.shared.enqueue([song]) }
        Button("Zu Playlist hinzufügen", systemImage: "text.badge.plus") { store.addToPlaylist = SongBatch(songs: [song]) }
        Button(starred ? "Kein Favorit mehr" : "Favorit", systemImage: starred ? "star.slash" : "star") { store.setStar(!starred, song.id, song: song) }
        GlassSubmenu("Bewerten", "star") {
            ForEach((0...5).reversed(), id: \.self) { n in
                Button(n == 0 ? "Keine Bewertung" : String(repeating: "★", count: n)) { store.setRating(n, song.id) }
            }
        }
        if downloads.has(song.id) {
            Button("Download entfernen", systemImage: "trash", role: .destructive) { downloads.remove([song.id]) }
        } else {
            Button("Herunterladen", systemImage: "arrow.down.circle") { downloads.add([song]) }
        }
    }
}

struct SongRow: View {
    var songs: [Song]
    var index: Int
    var numbered = false
    /// Auf Albumseiten steht der Interpret nur dabei, wenn er abweicht.
    var owner: String?
    @State private var store = Store.shared
    @State private var downloads = Downloads.shared
    @State private var player = Player.shared
    @State private var menu = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let song = songs[index], local = downloads.has(song.id), active = player.song?.id == song.id
        HStack(spacing: 12) {
            Button { if !GlassPopup.isOpen { player.play(songs, at: index) } } label: {
                HStack(spacing: 12) {
                    if numbered {
                        ZStack {
                            if active { bars.foregroundStyle(.tint).accessibilityLabel("\(song.track ?? index + 1)") } else {
                                Text("\(song.track ?? index + 1)").monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                        .frame(minWidth: 26)
                    } else {
                        Cover(id: song.coverArt, radius: 8).frame(width: 48).overlay {
                            if active { RoundedRectangle(cornerRadius: 8).fill(.black.opacity(0.5)).overlay { bars.foregroundStyle(.white) }.accessibilityHidden(true) }
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title).fontWeight(active ? .semibold : .regular).foregroundStyle(active ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                        if owner == nil || song.artist != owner { Text(song.artist ?? "").font(.footnote).foregroundStyle(.secondary) }
                    }
                    .lineLimit(1)
                    Spacer(minLength: 4)
                    if local { Image(systemName: "arrow.down.circle.fill").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Heruntergeladen") }
                    let rating = store.rating(song.id, song.userRating)
                    if rating > 0 {
                        Label("\(rating)", systemImage: "star.fill").labelStyle(.titleAndIcon).font(.caption).foregroundStyle(.tint)
                            .accessibilityLabel("\(rating) Sterne")
                    }
                    if !numbered { Text(time(Double(song.duration ?? 0))).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                }
                .frame(minHeight: numbered ? 36 : nil)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(active ? .isSelected : [])
            .disabled(store.isOffline && !local)
            .opacity(store.isOffline && !local ? 0.4 : 1)
            GlassMenu(elastic: false, isOpen: $menu) { SongMenu(song: song) } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(.rect) }
                .padding(.trailing, -10)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Optionen für \(song.title)")
        }
        .listRowBackground(Color.clear)
        .gesture(Hold { menu = true })
        .swipeActions(edge: .leading) {
            Button("Als Nächstes", systemImage: "text.line.first.and.arrowtriangle.forward") { player.playNext([song]) }.tint(.indigo)
        }
    }

    /// Bewegt sich nur, solange wirklich etwas läuft.
    private var bars: some View {
        // Schrittweise statt als Daueranimation, das hält Bildschirm und Akku ruhig.
        TimelineView(.periodic(from: .now, by: 0.4)) { context in
            let step = Int(context.date.timeIntervalSinceReferenceDate / 0.4) % 4
            Image(systemName: "waveform", variableValue: player.isPlaying && !still ? 0.25 + Double(step) * 0.25 : 1)
        }
    }
}

struct SongRows: View {
    var songs: [Song]
    var numbered = false
    var body: some View {
        ForEach(songs.indices, id: \.self) { SongRow(songs: songs, index: $0, numbered: numbered) }
    }
}

struct Tile: View {
    var title: String
    var subtitle: String?
    var cover: String?
    var symbol = "music.note"
    var round = false
    /// Schlüssel, unter dem das Cover zur Albumseite aufgezogen wird.
    var zoom: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Cover(id: cover, size: 600, symbol: symbol, radius: round ? 200 : 10).modifier(ZoomSource(id: zoom))
            Text(title).font(.subheadline).padding(.top, 3)
            Text(subtitle ?? " ").font(.subheadline).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// Karten geben beim Antippen nach.
struct Press: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var still
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed && !still ? 0.95 : 1)
            .animation(.spring(duration: 0.3, bounce: 0.4), value: configuration.isPressed)
    }
}

struct AlbumGrid: View {
    var albums: [Album]
    var from = "raster"
    @AppStorage("compactGrid") private var compact = false
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: compact ? 100 : 150), spacing: 16)], spacing: 18) {
            ForEach(albums) { album in
                NavigationLink(value: Route.album(album.id, from: from)) { Tile(title: album.name, subtitle: album.artist, cover: album.coverArt, zoom: from + album.id) }
                    .buttonStyle(Press())
                    .id(album.id)
            }
        }
        .padding(.horizontal, 20)
    }
}

/// Sprungleiste A–Z am rechten Rand.
struct IndexRail: View {
    var letters: [String]
    var jump: (String) -> Void
    @State private var last = ""
    var body: some View {
        GeometryReader { geo in
            let step = min(geo.size.height / CGFloat(max(letters.count, 1)), 18)
            VStack(spacing: 0) {
                ForEach(letters, id: \.self) { Text($0).font(.system(size: 11, weight: .semibold)).frame(width: 22, height: step) }
            }
            .foregroundStyle(.tint)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                let letter = letters[min(max(Int(g.location.y / step), 0), letters.count - 1)]
                if letter != last { last = letter; jump(letter) }
            }.onEnded { _ in last = "" })
            .frame(maxHeight: .infinity)
        }
        .frame(width: 22)
        .sensoryFeedback(.selection, trigger: last)
        .accessibilityHidden(true)
    }

    static func letter(_ name: String) -> String {
        guard let c = name.folding(options: .diacriticInsensitive, locale: nil).uppercased().first, c.isLetter, c.isASCII else { return "#" }
        return String(c)
    }
}
