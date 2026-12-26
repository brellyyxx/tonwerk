import AVKit
import SwiftUI

struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .label
        view.activeTintColor = .tintColor
        view.prioritizesVideoDevices = false
        return view
    }
    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}

struct NowPlayingView: View {
    @State private var player = Player.shared
    @State private var store = Store.shared
    @State private var scrub: Double?
    @State private var showQueue = false
    @State private var showLyrics = false
    @State private var showEqualizer = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let song = player.song {
            VStack(spacing: 18) {
                Capsule().fill(.secondary.opacity(0.5)).frame(width: 38, height: 5).padding(.top, 10).accessibilityHidden(true)
                Spacer(minLength: 0)
                Cover(id: song.coverArt, large: true, symbol: song.isRadio ? "antenna.radiowaves.left.and.right" : "music.note", radius: 16)
                    .frame(maxWidth: 420).shadow(color: .black.opacity(0.35), radius: 24, y: 12)
                    .scaleEffect(player.isPlaying ? 1 : 0.9)
                    .animation(.spring(duration: 0.4), value: player.isPlaying)
                Spacer(minLength: 0)
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(song.title).font(.title3.bold()).accessibilityIdentifier("nowTitle")
                        Text([song.artist, song.album].compactMap { $0 }.joined(separator: " · ")).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    Spacer()
                    if !song.isRadio { Heart(id: song.id, server: song.starred) }
                }
                HStack {
                    if !song.isRadio { Stars(id: song.id, server: song.userRating) }
                    Spacer()
                    Button { showEqualizer = true } label: {
                        HStack(spacing: 5) { Text(song.qualityLabel); Image(systemName: "slider.vertical.3") }
                            .font(.caption2.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 6).background(.quaternary, in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Equalizer, \(song.qualityLabel)").accessibilityIdentifier("equalizer")
                }
                if !song.isRadio {
                    let position = scrub ?? player.position
                    VStack(spacing: 2) {
                        Slider(value: Binding { min(position, max(player.duration, 1)) } set: { scrub = $0 }, in: 0...max(player.duration, 1)) { editing in
                            if !editing, let target = scrub { player.seek(target); scrub = nil }
                        }
                        .accessibilityLabel("Position")
                        .accessibilityValue(time(position))
                        HStack {
                            Text(time(position)).accessibilityIdentifier("elapsed")
                            Spacer()
                            Text("-" + time(player.duration - position))
                        }
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                controls
                extras(song)
            }
            .padding(.horizontal, 26).padding(.bottom, 14)
            .background {
                Cover(id: song.coverArt, radius: 0).scaleEffect(2.4).blur(radius: 70).opacity(0.45).ignoresSafeArea()
            }
            .sheet(isPresented: $showQueue) { QueueView() }
            .sheet(isPresented: $showLyrics) { LyricsView() }
            .sheet(isPresented: $showEqualizer) {
                NavigationStack { EqualizerView().toolbar { Button("Fertig") { showEqualizer = false } } }
            }
            .sheet(item: $store.addToPlaylist) { AddToPlaylistView(songs: $0.songs) }
            .modifier(ErrorAlert())
        } else { Color.clear.onAppear { dismiss() } }
    }

    private var controls: some View {
        HStack {
            Button { player.toggleShuffle() } label: { Image(systemName: "shuffle").frame(width: 44, height: 44) }
                .foregroundStyle(player.isShuffled ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .accessibilityLabel("Zufallswiedergabe").accessibilityValue(player.isShuffled ? "ein" : "aus")
            Spacer()
            Button { player.back() } label: { Image(systemName: "backward.fill").font(.title).frame(width: 56, height: 56) }.accessibilityLabel("Zurück")
            Spacer()
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 46)).frame(width: 72, height: 72).contentTransition(.symbolEffect(.replace))
            }
            .accessibilityLabel(player.isPlaying ? "Pause" : "Abspielen").accessibilityIdentifier("playPause")
            Spacer()
            Button { player.skip() } label: { Image(systemName: "forward.fill").font(.title).frame(width: 56, height: 56) }
                .accessibilityLabel("Weiter").accessibilityIdentifier("skip")
            Spacer()
            Button { player.cycleRepeat() } label: { Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat").frame(width: 44, height: 44) }
                .foregroundStyle(player.repeatMode == .off ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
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
        .labelStyle(.iconOnly).foregroundStyle(.primary).font(.title3)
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
    @State private var store = Store.shared

    var body: some View {
        if let song = player.song {
            VStack(spacing: 0) {
                Text(song.title).font(.headline).lineLimit(1).padding(.top, 24).padding(.bottom, 8)
                Loader { () -> Lyrics? in
                    let all = try await store.call("getLyricsBySongId", [("id", song.id)]).lyricsList?.structuredLyrics ?? []
                    return all.first(where: \.synced) ?? all.first
                } content: { lyrics in
                    if let lyrics, let lines = lyrics.line, !lines.isEmpty { text(lines, lyrics) } else {
                        ContentUnavailableView("Kein Songtext", systemImage: "quote.bubble", description: Text("Dein Server hat für diesen Titel keinen Text."))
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
                                .font(.title3.weight(i == active ? .bold : .medium))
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
