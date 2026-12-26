import AVKit
import SwiftUI

struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = .white
        view.prioritizesVideoDevices = false
        return view
    }
    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}

/// Füllt den Bildschirm mit den weich verlaufenden Farben des Covers.
private struct Backdrop: View {
    var id: String?
    @State private var image: UIImage?
    var body: some View {
        ZStack {
            Color(white: 0.16)
            if let image {
                // Bewusst gestreckt: So laufen die Farben von oben nach unten wie im Cover.
                Image(uiImage: image).resizable().blur(radius: 55, opaque: true).saturation(1.25).transition(.opacity)
            }
            LinearGradient(colors: [.black.opacity(0.2), .black.opacity(0.42)], startPoint: .top, endPoint: .bottom)
        }
        .animation(.easeInOut(duration: 0.6), value: image)
        .task(id: id) {
            let new = id == nil ? nil : await Covers.shared.image(id!, size: 300)
            if !Task.isCancelled { image = new }
        }
        .accessibilityHidden(true)
    }
}

struct NowPlayingView: View {
    @State private var player = Player.shared
    @State private var store = Store.shared
    @State private var scrub: Double?
    @State private var drag = 0.0
    @State private var showQueue = false
    @State private var showLyrics = false
    @State private var showEqualizer = false
    @AppStorage("filledCover") private var filledSetting = false
    @AppStorage("showStars") private var showStars = true
    @AppStorage("showBadge") private var showBadge = true
    @AppStorage("keepAwake") private var keepAwake = false
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let song = player.song {
            page(song)
                // Farben gelten nur für den Player, nicht für die Sheets darüber.
                .environment(\.colorScheme, .dark).tint(.white)
                .offset(y: drag)
                .gesture(
                    DragGesture(minimumDistance: 20)
                        .onChanged { g in if abs(g.translation.height) > abs(g.translation.width) { drag = max(g.translation.height, 0) } }
                        .onEnded { g in
                            if drag > 0, g.translation.height > 140 || g.predictedEndTranslation.height > 400 { dismiss() } else { withAnimation(.spring(duration: 0.3)) { drag = 0 } }
                        }
                )
                .accessibilityAction(.escape) { dismiss() }
                .presentationBackground(.clear)
                .onAppear { UIApplication.shared.isIdleTimerDisabled = keepAwake }
                .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
                .sheet(isPresented: $showQueue) { QueueView() }
                .sheet(isPresented: $showLyrics) { LyricsView() }
                .sheet(isPresented: $showEqualizer) {
                    NavigationStack { EqualizerView().toolbar { Button("Fertig") { showEqualizer = false } } }
                }
                .sheet(item: $store.addToPlaylist) { AddToPlaylistView(songs: $0.songs) }
                .modifier(ErrorAlert())
        } else { Color.clear.onAppear { dismiss() } }
    }

    private func page(_ song: Song) -> some View {
        let filled = filledSetting && width == .compact
        let cover = Cover(id: song.coverArt, large: true, symbol: song.isRadio ? "antenna.radiowaves.left.and.right" : "music.note", radius: filled ? 0 : 16)
        return VStack(spacing: 0) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down").font(.body.bold()).frame(width: 44, height: 44).background(.black.opacity(0.28), in: .circle)
            }
            .buttonStyle(.plain).accessibilityLabel("Player schließen")
            .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 12)
            if !filled {
                cover.frame(maxWidth: 460).shadow(color: .black.opacity(0.4), radius: 26, y: 14).padding(.horizontal, 10)
                    .scaleEffect(player.isPlaying ? 1 : 0.94).animation(.spring(duration: 0.45), value: player.isPlaying)
                Spacer(minLength: 16)
            }
            details(song)
            controls.padding(.top, 14)
            extras(song).padding(.top, 22).padding(.bottom, 8)
        }
        .padding(.horizontal, 26)
        .frame(maxWidth: 620).frame(maxWidth: .infinity)
        .background(alignment: .top) {
            if filled {
                cover.mask(LinearGradient(stops: [.init(color: .black, location: 0.72), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                    .ignoresSafeArea()
            }
        }
        .background { Backdrop(id: song.coverArt).ignoresSafeArea() }
        .contentShape(.rect)
        .foregroundStyle(.white)
    }

    private func details(_ song: Song) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(song.title).font(.title2.bold()).accessibilityIdentifier("nowTitle")
                    Text(song.artist ?? "").font(.body.weight(.medium)).opacity(0.75)
                    if let album = song.album { Text(album).font(.body.weight(.medium)).opacity(0.75) }
                }
                .lineLimit(1)
                Spacer()
                if !song.isRadio { Heart(id: song.id, server: song.starred, song: song) }
            }
            HStack {
                if showStars, !song.isRadio { Stars(id: song.id, server: song.userRating).opacity(0.8).padding(.leading, -4) }
                Spacer()
                if showBadge {
                    Button { showEqualizer = true } label: {
                        HStack(spacing: 5) { Text(song.qualityLabel); Image(systemName: "slider.vertical.3") }
                            .font(.caption2.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 6).background(.white.opacity(0.16), in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Equalizer, \(song.qualityLabel)").accessibilityIdentifier("equalizer")
                }
            }
            if !song.isRadio {
                let position = scrub ?? player.position
                VStack(spacing: 0) {
                    Slider(value: Binding { min(position, max(player.duration, 1)) } set: { scrub = $0 }, in: 0...max(player.duration, 1)) { editing in
                        if !editing, let target = scrub { player.seek(target); scrub = nil }
                    }
                    .accessibilityLabel("Position")
                    .accessibilityValue(time(position))
                    HStack {
                        Text(time(position)).accessibilityIdentifier("elapsed")
                        Spacer()
                        Text("−" + time(player.duration - position))
                    }
                    .font(.footnote.monospaced()).opacity(0.7)
                }
            }
        }
    }

    private var controls: some View {
        HStack {
            Button { player.toggleShuffle() } label: { Image(systemName: "shuffle").font(.title3.weight(.semibold)).frame(width: 44, height: 44) }
                .opacity(player.isShuffled ? 1 : 0.55)
                .overlay(alignment: .bottom) { if player.isShuffled { Circle().frame(width: 4, height: 4) } }
                .accessibilityLabel("Zufallswiedergabe").accessibilityValue(player.isShuffled ? "ein" : "aus")
            Spacer()
            Button { player.back() } label: { Image(systemName: "backward.fill").font(.largeTitle).frame(width: 56, height: 56) }.accessibilityLabel("Zurück")
            Spacer()
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 54)).frame(width: 76, height: 76).contentTransition(.symbolEffect(.replace))
            }
            .accessibilityLabel(player.isPlaying ? "Pause" : "Abspielen").accessibilityIdentifier("playPause")
            Spacer()
            Button { player.skip() } label: { Image(systemName: "forward.fill").font(.largeTitle).frame(width: 56, height: 56) }
                .accessibilityLabel("Weiter").accessibilityIdentifier("skip")
            Spacer()
            Button { player.cycleRepeat() } label: { Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat").font(.title3.weight(.semibold)).frame(width: 44, height: 44) }
                .opacity(player.repeatMode == .off ? 0.55 : 1)
                .overlay(alignment: .bottom) { if player.repeatMode != .off { Circle().frame(width: 4, height: 4) } }
                .accessibilityLabel("Wiederholen").accessibilityValue(player.repeatMode == .off ? "aus" : player.repeatMode == .one ? "Titel" : "alle")
        }
        .buttonStyle(.plain)
    }

    private func extras(_ song: Song) -> some View {
        HStack {
            RoutePicker().frame(width: 44, height: 44).accessibilityLabel("Ausgabegerät")
            Spacer()
            Button("Warteschlange", systemImage: "list.bullet") { showQueue = true }.frame(width: 44, height: 44)
            Spacer()
            Button("Songtext", systemImage: "quote.bubble") { showLyrics = true }.frame(width: 44, height: 44).disabled(song.isRadio)
            Spacer()
            Menu {
                if player.sleepDate != nil || player.sleepAtEnd { Button("Ausschalten", role: .destructive) { player.sleepDate = nil; player.sleepAtEnd = false } }
                Button("Am Ende des Titels") { player.sleepDate = nil; player.sleepAtEnd = true }
                ForEach([15, 30, 45, 60, 90], id: \.self) { m in
                    Button("\(m) Minuten") { player.sleepAtEnd = false; player.sleepDate = .now.addingTimeInterval(Double(m) * 60) }
                }
            } label: { Label("Schlaftimer", systemImage: player.sleepDate != nil || player.sleepAtEnd ? "moon.zzz.fill" : "moon.zzz") }
                .frame(width: 44, height: 44)
            Spacer()
            Menu("Mehr", systemImage: "ellipsis") { SongMenu(song: song) }.frame(width: 44, height: 44).disabled(song.isRadio)
        }
        .labelStyle(.iconOnly).font(.title3.weight(.semibold)).opacity(0.8)
    }
}

struct QueueView: View {
    @State private var player = Player.shared
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Toggle(isOn: $player.autoMix) {
                    Text("AutoMix")
                    Text("Spielt am Ende ähnliche Titel weiter")
                }
                Section("Als Nächstes") {
                    ForEach(player.queue.dropFirst(player.index + 1)) { entry in
                        Button { player.jump(to: entry) } label: {
                            HStack {
                                Cover(id: entry.song.coverArt, radius: 6).frame(width: 40)
                                VStack(alignment: .leading) {
                                    Text(entry.song.title)
                                    Text(entry.song.artist ?? "").font(.caption).foregroundStyle(.secondary)
                                }
                                .lineLimit(1)
                            }
                        }
                        .foregroundStyle(.primary)
                    }
                    .onDelete { player.removeUpcoming($0) }
                    .onMove { player.moveUpcoming($0, $1) }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Warteschlange").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Schließen") { dismiss() } }
                ToolbarItem(placement: .destructiveAction) {
                    Button("Leeren") { player.removeUpcoming(IndexSet(0..<(player.queue.count - player.index - 1))) }
                        .disabled(player.queue.count <= player.index + 1)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct LyricsView: View {
    @State private var player = Player.shared
    @AppStorage("lyricsSize") private var size = 24.0

    var body: some View {
        if let song = player.song {
            VStack(spacing: 0) {
                Text(song.title).font(.headline).lineLimit(1).padding(.top, 24).padding(.bottom, 8)
                Loader { try await LyricsSource.load(song) } content: { lyrics in
                    if let lyrics, let lines = lyrics.line, !lines.isEmpty { text(lines, lyrics) } else {
                        ContentUnavailableView("Kein Songtext", systemImage: "quote.bubble", description: Text("Für diesen Titel wurde kein Text gefunden. Die Online-Suche kannst du unter Einstellungen → Songtexte einschalten."))
                    }
                }
                .id(song.id)
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func text(_ lines: [LyricLine], _ lyrics: Lyrics) -> some View {
        // Positiver Offset heißt laut OpenSubsonic: Text erscheint früher.
        let now = player.position * 1000 + Double(lyrics.offset ?? 0)
        let active = lyrics.synced ? lines.lastIndex { Double($0.start ?? 0) <= now } : nil
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(lines.indices, id: \.self) { i in
                        Button { player.seek(Double((lines[i].start ?? 0) - (lyrics.offset ?? 0)) / 1000) } label: {
                            Text(lines[i].value.isEmpty ? "♪" : lines[i].value)
                                .font(.system(size: size, weight: i == active ? .bold : .semibold))
                                .foregroundStyle(i == active ? AnyShapeStyle(.tint) : lyrics.synced ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                                .multilineTextAlignment(.leading)
                        }
                        .buttonStyle(.plain).disabled(!lyrics.synced)
                        .accessibilityIdentifier(i == active ? "activeLyric" : "")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(24)
            }
            .onChange(of: active, initial: true) { withAnimation { proxy.scrollTo(active ?? 0, anchor: .center) } }
        }
    }
}
