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
        do { value = try await load() } catch {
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

struct Heart: View {
    var id: String
    var server: String?
    var param = "id"
    var song: Song?
    @State private var store = Store.shared
    var body: some View {
        let on = store.isStarred(id, server)
        Button { store.setStar(!on, id, param: param, song: song) } label: {
            Image(systemName: on ? "heart.fill" : "heart").font(.title3).frame(width: 44, height: 44).contentShape(.rect)
        }
        .foregroundStyle(.tint)
        .accessibilityLabel(on ? "Aus Favoriten entfernen" : "Zu Favoriten hinzufügen")
    }
}

struct DownloadButton: View {
    var songs: [Song]
    @State private var downloads = Downloads.shared
    var body: some View {
        let missing = songs.filter { !downloads.has($0.id) }
        let waiting = missing.contains { downloads.isPending($0.id) }
        Button { missing.isEmpty ? downloads.remove(songs.map(\.id)) : downloads.add(songs) } label: {
            Image(systemName: missing.isEmpty ? "checkmark.circle.fill" : waiting ? "arrow.down.circle.dotted" : "arrow.down.circle")
                .font(.title3).frame(width: 44, height: 44).contentShape(.rect)
        }
        .foregroundStyle(.tint)
        .disabled(songs.isEmpty || waiting)
        .accessibilityLabel(missing.isEmpty ? "Download entfernen" : waiting ? "Wird geladen" : "Herunterladen")
    }
}

struct PlayButtons: View {
    var songs: [Song]
    /// Zufall nur als Symbol, wenn daneben noch andere Knöpfe stehen.
    var compact = false
    var body: some View {
        let playable = Store.shared.isOffline ? songs.filter { Downloads.shared.has($0.id) } : songs
        HStack(spacing: 10) {
            Button { Player.shared.play(playable) } label: { PillLabel("Abspielen", "play.fill") }
                .buttonStyle(Pill()).accessibilityIdentifier("playAll")
            Button { Player.shared.play(playable, shuffle: true) } label: {
                if compact { Image(systemName: "shuffle").accessibilityLabel("Zufall") } else { PillLabel("Zufall", "shuffle") }
            }
            .buttonStyle(Pill(filled: false, wide: !compact))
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
        Button(starred ? "Kein Favorit mehr" : "Favorit", systemImage: starred ? "heart.slash" : "heart") { store.setStar(!starred, song.id, song: song) }
        Menu("Bewerten", systemImage: "star") {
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
    @State private var store = Store.shared
    @State private var downloads = Downloads.shared
    @State private var player = Player.shared
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let song = songs[index], local = downloads.has(song.id), active = player.song?.id == song.id
        HStack(spacing: 12) {
            Button { player.play(songs, at: index) } label: {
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
                        Text(song.title).fontWeight(active ? .bold : .medium).foregroundStyle(active ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                        Text(song.artist ?? "").font(.footnote).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 4)
                    if local { Image(systemName: "arrow.down.circle.fill").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Heruntergeladen") }
                    let rating = store.rating(song.id, song.userRating)
                    if rating > 0 {
                        Label("\(rating)", systemImage: "star.fill").labelStyle(.titleAndIcon).font(.caption).foregroundStyle(.tint)
                            .accessibilityLabel("\(rating) Sterne")
                    }
                    Text(time(Double(song.duration ?? 0))).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(active ? .isSelected : [])
            .disabled(store.isOffline && !local)
            .opacity(store.isOffline && !local ? 0.4 : 1)
            Menu { SongMenu(song: song) } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(.rect) }
                .padding(.trailing, -10)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Optionen für \(song.title)")
        }
        .listRowBackground(Color.clear)
        .contextMenu { SongMenu(song: song) }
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
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Cover(id: cover, symbol: symbol, radius: round ? 200 : 14)
            Text(title).font(.subheadline.weight(.semibold)).padding(.top, 3)
            Text(subtitle ?? " ").font(.footnote).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

struct AlbumGrid: View {
    var albums: [Album]
    @AppStorage("compactGrid") private var compact = false
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: compact ? 100 : 150), spacing: 16)], spacing: 18) {
            ForEach(albums) { album in
                NavigationLink(value: Route.album(album.id)) { Tile(title: album.name, subtitle: album.artist, cover: album.coverArt) }
                    .buttonStyle(.plain)
                    .id(album.id)
            }
        }
        .padding(.horizontal)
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
