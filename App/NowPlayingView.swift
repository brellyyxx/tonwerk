import AVKit
import SwiftUI

struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        // Nur die Tippfläche; das Symbol zeichnet der Player selbst.
        view.tintColor = .clear
        view.activeTintColor = .clear
        view.prioritizesVideoDevices = false
        return view
    }
    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}

/// Schmale Zeitleiste mit kleinem Knopf. Ziehen beginnt überall auf der Leiste, nicht nur am Knopf.
private struct SeekBar: UIViewRepresentable {
    var position, duration: Double
    var scrub: (Double) -> Void
    var commit: (Double) -> Void

    final class Bar: UISlider {
        var scrub: (Double) -> Void = { _ in }
        var commit: (Double) -> Void = { _ in }
        private var origin: (x: CGFloat, value: Float)?

        override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
            origin = (touch.location(in: self).x, value)
            return true
        }
        override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
            guard let origin else { return false }
            value = origin.value + Float((touch.location(in: self).x - origin.x) / max(bounds.width, 1)) * maximumValue
            scrub(Double(value))
            return true
        }
        override func endTracking(_ touch: UITouch?, with event: UIEvent?) { finish() }
        override func cancelTracking(with event: UIEvent?) { finish() }
        private func finish() {
            if let origin, origin.value != value { commit(Double(value)) }
            origin = nil
        }
        override func accessibilityIncrement() { commit(min(Double(value) + 10, Double(maximumValue))) }
        override func accessibilityDecrement() { commit(max(Double(value) - 10, 0)) }
        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { bounds.insetBy(dx: 0, dy: -10).contains(point) }
    }

    func makeUIView(context: Context) -> Bar {
        let bar = Bar()
        let size = CGSize(width: 14, height: 14)
        bar.setThumbImage(UIGraphicsImageRenderer(size: size).image { c in
            UIColor.white.setFill()
            c.cgContext.fillEllipse(in: CGRect(origin: .zero, size: size))
        }, for: .normal)
        bar.minimumTrackTintColor = UIColor(Theme.current)
        bar.maximumTrackTintColor = .white.withAlphaComponent(0.35)
        bar.accessibilityLabel = "Position"
        return bar
    }
    func updateUIView(_ bar: Bar, context: Context) {
        (bar.scrub, bar.commit) = (scrub, commit)
        bar.maximumValue = Float(max(duration, 1))
        if !bar.isTracking { bar.value = Float(position) }
        bar.accessibilityValue = time(position)
    }
}

/// Füllt den Bildschirm mit den weich verlaufenden Farben des Covers.
private struct Backdrop: View {
    var id: String?
    @State private var image: UIImage?
    @State private var dim = 1.0
    var body: some View {
        ZStack {
            Color(white: 0.16)
            if let image {
                // Bewusst gestreckt: So laufen die Farben von oben nach unten wie im Cover.
                Image(uiImage: image).resizable().blur(radius: 55, opaque: true).saturation(1.25)
                    // Helle Cover werden genau so weit abgedunkelt, dass weiße Schrift lesbar bleibt, dunkle behalten ihre Farbe.
                    .colorMultiply(Color(white: dim)).transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.6), value: image)
        .task(id: id) {
            let new = id == nil ? nil : await Covers.shared.image(id!, size: 300)
            let tone = await Covers.shared.tone(id)
            if !Task.isCancelled { (image, dim) = (new, tone?.dim ?? 1) }
        }
        .accessibilityHidden(true)
    }
}

/// Eigene View, damit nur sie im Takt der Wiedergabe neu zeichnet und nicht der ganze Player samt offenem Menü.
private struct Timeline: View {
    @State private var player = Player.shared
    @State private var scrub: Double?

    var body: some View {
        let position = min(scrub ?? player.position, max(player.duration, 1))
        return VStack(spacing: 8) {
            SeekBar(position: position, duration: player.duration) { scrub = $0 } commit: { player.seek($0); scrub = nil }.frame(height: 30)
            HStack {
                Text(time(position)).accessibilityIdentifier("elapsed")
                Spacer()
                Text("−" + time(player.duration - position))
            }
            .font(.footnote.weight(.medium).monospacedDigit()).opacity(0.85)
        }
    }
}

struct NowPlayingView: View {
    @State private var player = Player.shared
    @State private var store = Store.shared
    @State private var drag = 0.0
    @State private var showQueue = false
    @State private var showLyrics = false
    @State private var showEqualizer = false
    @AppStorage("filledCover") private var filledSetting = false
    @AppStorage("showStars") private var showStars = true
    @AppStorage("showBadge") private var showBadge = false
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
                .presentationBackground(.clear).preferredColorScheme(.dark)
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
        let cover = Cover(id: song.coverArt, large: true, symbol: song.isRadio ? "antenna.radiowaves.left.and.right" : "music.note", radius: filled ? 0 : 24)
        return VStack(spacing: 0) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down").font(.body.bold()).frame(width: 40, height: 40).background(.black.opacity(0.28), in: .circle)
            }
            .buttonStyle(.plain).accessibilityLabel("Player schließen")
            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, -8).padding(.top, 6)
            if filled { Spacer(minLength: 8) } else {
                cover.frame(maxWidth: 460).shadow(color: .black.opacity(0.35), radius: 22, y: 10).padding(.horizontal, 9).padding(.top, 8).padding(.bottom, 16)
                    .scaleEffect(player.isPlaying ? 1 : 0.94).animation(.spring(duration: 0.45), value: player.isPlaying)
            }
            details(song)
            gap(filled)
            if !song.isRadio { Timeline() }
            gap(filled)
            controls
            gap(filled)
            extras(song).padding(.bottom, 16)
        }
        .padding(.horizontal, 28)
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

    /// Randlos gehört der freie Platz dem Cover, sonst verteilt er sich zwischen den Bedienelementen.
    @ViewBuilder private func gap(_ filled: Bool) -> some View {
        if filled { Color.clear.frame(height: 20) } else { Spacer(minLength: 4) }
    }

    private func details(_ song: Song) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(song.title).font(.display(.title2)).minimumScaleFactor(0.75).accessibilityIdentifier("nowTitle")
                    Text(song.artist ?? "").font(.body.weight(.medium)).opacity(0.85)
                    if let album = song.album { Text(album).font(.subheadline).opacity(0.85) }
                }
                .lineLimit(1)
                Spacer()
                if !song.isRadio { Heart(id: song.id, server: song.starred, song: song).opacity(0.8) }
            }
            HStack {
                if showStars, !song.isRadio { Stars(id: song.id, server: song.userRating, gap: 6).opacity(0.85).padding(.leading, -6) }
                Spacer()
                if showBadge {
                    Text(song.qualityLabel).font(.caption2.weight(.semibold))
                        .padding(.horizontal, 10).padding(.vertical, 6).background(.white.opacity(0.16), in: .capsule)
                }
            }
        }
    }

    private var controls: some View {
        HStack {
            Button { player.toggleShuffle() } label: { Image(systemName: "shuffle").font(.title3.weight(.semibold)).frame(width: 44, height: 44).contentShape(.rect) }
                .foregroundStyle(player.isShuffled ? Theme.current : .white.opacity(0.85))
                .background { if player.isShuffled { Circle().fill(.white.opacity(0.16)) } }
                .accessibilityLabel("Zufallswiedergabe").accessibilityValue(player.isShuffled ? "ein" : "aus")
            Spacer()
            Button { player.back() } label: { Image(systemName: "backward.fill").font(.largeTitle).frame(width: 56, height: 56).contentShape(.rect) }.accessibilityLabel("Zurück")
            Spacer()
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 54)).frame(width: 76, height: 76).contentTransition(.symbolEffect(.replace)).contentShape(.rect)
            }
            .accessibilityLabel(player.isPlaying ? "Pause" : "Abspielen").accessibilityIdentifier("playPause")
            Spacer()
            Button { player.skip() } label: { Image(systemName: "forward.fill").font(.largeTitle).frame(width: 56, height: 56).contentShape(.rect) }
                .accessibilityLabel("Weiter").accessibilityIdentifier("skip")
            Spacer()
            Button { player.cycleRepeat() } label: { Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat").font(.title3.weight(.semibold)).frame(width: 44, height: 44).contentShape(.rect) }
                .foregroundStyle(player.repeatMode == .off ? .white.opacity(0.85) : Theme.current)
                .background { if player.repeatMode != .off { Circle().fill(.white.opacity(0.16)) } }
                .accessibilityLabel("Wiederholen").accessibilityValue(player.repeatMode == .off ? "aus" : player.repeatMode == .one ? "Titel" : "alle")
        }
        .buttonStyle(.plain)
    }

    /// Rahmen und Form gehören in das Label, sonst reagiert nur das Symbol selbst auf Tippen.
    private func icon(_ title: String, _ symbol: String) -> some View {
        Image(systemName: symbol).frame(width: 44, height: 44).contentShape(.rect).accessibilityLabel(title)
    }

    private func extras(_ song: Song) -> some View {
        HStack {
            ZStack { Image(systemName: "hifispeaker.fill").accessibilityHidden(true); RoutePicker().accessibilityLabel("Ausgabegerät") }
                .frame(width: 44, height: 44)
            Spacer()
            Button { showQueue = true } label: { icon("Warteschlange", "list.bullet") }
            Spacer()
            Button { showLyrics = true } label: { icon("Songtext", "quote.bubble") }.disabled(song.isRadio)
            Spacer()
            Menu {
                Button("Equalizer", systemImage: "slider.vertical.3") { showEqualizer = true }
                Menu("Schlaftimer", systemImage: player.sleepDate != nil || player.sleepAtEnd ? "moon.zzz.fill" : "moon.zzz") {
                    if player.sleepDate != nil || player.sleepAtEnd { Button("Ausschalten", role: .destructive) { player.sleepDate = nil; player.sleepAtEnd = false } }
                    Button("Am Ende des Titels") { player.sleepDate = nil; player.sleepAtEnd = true }
                    ForEach([15, 30, 45, 60, 90], id: \.self) { m in
                        Button("\(m) Minuten") { player.sleepAtEnd = false; player.sleepDate = .now.addingTimeInterval(Double(m) * 60) }
                    }
                }
                if !song.isRadio { Divider(); SongMenu(song: song) }
            } label: { icon("Mehr", "ellipsis") }
        }
        .font(.title3.weight(.semibold))
        .padding(.horizontal, 14).padding(.vertical, 4)
        .background(.white.opacity(0.14), in: .capsule)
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
                .listRowBackground(Color.white.opacity(0.1))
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
                        .listRowBackground(Color.white.opacity(0.1))
                    }
                    .onDelete { player.removeUpcoming($0) }
                    .onMove { player.moveUpcoming($0, $1) }
                }
            }
            .scrollContentBackground(.hidden)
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
        .environment(\.colorScheme, .dark).tint(.white)
        .presentationDetents([.medium, .large])
        .presentationBackground { Backdrop(id: player.song?.coverArt).overlay(.black.opacity(0.4)) }
    }
}

struct LyricsView: View {
    @State private var player = Player.shared
    @State private var browsing = false
    @AppStorage("lyricsSize") private var size = 30.0

    var body: some View {
        if let song = player.song {
            VStack(spacing: 0) {
                VStack(spacing: 1) {
                    Text(song.title).font(.subheadline.bold())
                    Text(song.artist ?? "").font(.caption).foregroundStyle(.secondary)
                }
                .lineLimit(1).padding(.horizontal, 28).padding(.top, 14).padding(.bottom, 12)
                .frame(maxWidth: .infinity)
                .background(.white.opacity(0.1))
                .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.15)).frame(height: 0.5) }
                .accessibilityElement(children: .combine).accessibilityIdentifier("lyricsTitle")
                Loader { try await LyricsSource.load(song) } content: { lyrics in
                    if let lyrics, let lines = lyrics.line, !lines.isEmpty { text(lines, lyrics) } else {
                        ContentUnavailableView("Kein Songtext", systemImage: "quote.bubble", description: Text("Für diesen Titel wurde kein Text gefunden. Die Online-Suche kannst du unter Einstellungen → Songtexte einschalten."))
                    }
                }
                .id(song.id)
            }
            .environment(\.colorScheme, .dark).foregroundStyle(.white)
            .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
            .presentationContentInteraction(.scrolls).presentationCornerRadius(12)
            .presentationBackground { Backdrop(id: song.coverArt).overlay(.black.opacity(0.4)) }
        }
    }

    private func text(_ lines: [LyricLine], _ lyrics: Lyrics) -> some View {
        // Positiver Offset heißt laut OpenSubsonic: Text erscheint früher.
        let now = player.position * 1000 + Double(lyrics.offset ?? 0)
        let active = lyrics.synced ? lines.lastIndex { Double($0.start ?? 0) <= now } : nil
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: size * 0.95) {
                    ForEach(lines.indices, id: \.self) { i in
                        let ahead = i - (active ?? 0), clear = browsing || !lyrics.synced
                        Button { player.seek(Double((lines[i].start ?? 0) - (lyrics.offset ?? 0)) / 1000) } label: {
                            Text(lines[i].value.isEmpty ? "♪" : lines[i].value)
                                .font(.system(size: i == active ? size * 1.28 : size, weight: .heavy))
                                .foregroundStyle(i == active ? Theme.current : .white.opacity(clear ? 0.85 : ahead < 0 ? 0.35 : 0.6))
                                .multilineTextAlignment(.leading)
                        }
                        // Je weiter weg, desto unschärfer. Beim Blättern bleibt alles lesbar.
                        .blur(radius: clear || i == active ? 0 : min(Double(max(abs(ahead) - 1, 0)) * 0.8, 3))
                        .buttonStyle(.plain).disabled(!lyrics.synced)
                        .accessibilityIdentifier(i == active ? "activeLyric" : "")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 25).padding(.top, 24).padding(.bottom, lyrics.synced ? 320 : 40)
                .animation(.easeInOut(duration: 0.35), value: active)
            }
            .onScrollPhaseChange { _, phase in if phase == .interacting { browsing = true } }
            .task(id: "\(browsing) \(active ?? -1)") {
                if browsing {
                    // Nach dem Blättern erst wieder folgen, wenn eine Weile Ruhe ist.
                    try? await Task.sleep(for: .seconds(3))
                    if !Task.isCancelled { withAnimation { browsing = false } }
                } else { withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(active ?? 0, anchor: UnitPoint(x: 0.5, y: 0.18)) } }
            }
        }
    }
}
