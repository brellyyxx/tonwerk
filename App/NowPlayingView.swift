import AVKit
import MediaPlayer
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

/// Dicker Balken ohne Knopf, der beim Anfassen wächst. Ziehen beginnt überall auf der Leiste.
private struct FatSlider: UIViewRepresentable {
    var title: String
    var value, total: Double
    /// Schrittweite für VoiceOver.
    var step: Double
    var spoken: String
    /// Abstand des Balkens zum Rand. Greifbar ist auch der Bereich daneben.
    var inset: CGFloat = 0
    /// Antippen springt an die Stelle.
    var jumps = false
    var scrub: (Double) -> Void
    var commit: (Double) -> Void

    final class Bar: UISlider, UIGestureRecognizerDelegate {
        var step = 1.0
        var inset: CGFloat = 0
        var jumps = false
        var scrub: (Double) -> Void = { _ in }
        var commit: (Double) -> Void = { _ in }
        private(set) var origin: (point: CGPoint, value: Float)?
        private var moved = false

        /// Erkennt jede Berührung sofort, damit die Wischgeste zum Schließen des Players sie nicht wegnimmt.
        func claimTouches() {
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(held))
            hold.minimumPressDuration = 0
            hold.delegate = self
            addGestureRecognizer(hold)
        }
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { true }

        override func trackRect(forBounds bounds: CGRect) -> CGRect {
            let height: CGFloat = origin == nil ? 9 : 16
            return CGRect(x: inset, y: bounds.midY - height / 2, width: bounds.width - 2 * inset, height: height)
        }
        private func resize() {
            setNeedsLayout()
            UIView.animate(withDuration: 0.2) { self.layoutIfNeeded() }
        }
        // Die Berührung läuft allein über die Geste, nicht über den Regler von iOS.
        override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool { false }
        @objc private func held(_ hold: UILongPressGestureRecognizer) {
            let point = hold.location(in: self), width = max(bounds.width - 2 * inset, 1)
            switch hold.state {
            case .began:
                origin = (point, value)
                moved = false
                resize()
            case .changed:
                guard let origin else { return }
                if hypot(point.x - origin.point.x, point.y - origin.point.y) > 5 { moved = true }
                guard moved else { return }
                value = origin.value + Float((point.x - origin.point.x) / width) * maximumValue
                scrub(Double(value))
            case .ended, .cancelled, .failed:
                if jumps, !moved, hold.state == .ended { value = Float((point.x - inset) / width) * maximumValue }
                if let origin, moved || origin.value != value { commit(Double(value)) }
                origin = nil
                resize()
            default: break
            }
        }
        override func accessibilityIncrement() { commit(min(Double(value) + step, Double(maximumValue))) }
        override func accessibilityDecrement() { commit(max(Double(value) - step, 0)) }
    }

    func makeUIView(context: Context) -> Bar {
        let bar = Bar()
        bar.claimTouches()
        bar.setThumbImage(UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }, for: .normal)
        bar.minimumTrackTintColor = .white
        bar.maximumTrackTintColor = .white.withAlphaComponent(0.28)
        bar.accessibilityLabel = title
        return bar
    }
    func updateUIView(_ bar: Bar, context: Context) {
        (bar.scrub, bar.commit, bar.step, bar.inset, bar.jumps) = (scrub, commit, step, inset, jumps)
        bar.maximumValue = Float(total)
        if bar.origin == nil { bar.value = Float(value) }
        bar.accessibilityValue = spoken
    }
    /// Füllt den ganzen Rahmen. Sonst nimmt SwiftUI die schmale Eigenhöhe von UISlider und nur die wäre greifbar.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Bar, context: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions() }
}

/// Systemlautstärke. iOS lässt Apps sie nur über den Regler einer MPVolumeView setzen, die dafür unsichtbar im Player liegt.
@MainActor @Observable private final class SystemVolume {
    static let shared = SystemVolume()
    private(set) var level = 0.0
    @ObservationIgnored let view = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
    @ObservationIgnored private var watch: NSKeyValueObservation?

    private init() {
        watch = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.initial, .new]) { [weak self] session, _ in
            let new = Double(session.outputVolume)
            Task { @MainActor in self?.level = new }
        }
    }
    func set(_ new: Double) {
        level = new
        let slider = view.subviews.compactMap { $0 as? UISlider }.first
        slider?.value = Float(new)
        slider?.sendActions(for: .valueChanged)
    }

    struct Host: UIViewRepresentable {
        func makeUIView(context: Context) -> UIView { SystemVolume.shared.view }
        func updateUIView(_ view: UIView, context: Context) {}
    }
}

/// Greifbar auf 68 Punkten Höhe, im Layout nur 36. Liegt vorn, damit Nachbarn nichts abfangen.
private struct Grip: ViewModifier {
    func body(content: Content) -> some View { content.frame(height: 68).padding(.vertical, -16).zIndex(1) }
}

private struct VolumeBar: View {
    @State private var volume = SystemVolume.shared
    var body: some View {
        FatSlider(title: "Lautstärke", value: volume.level, total: 1, step: 0.0625, spoken: volume.level.formatted(.percent.precision(.fractionLength(0))), inset: 32) { volume.set($0) } commit: { volume.set($0) }
            .modifier(Grip())
            .overlay {
                HStack { Image(systemName: "speaker.fill"); Spacer(); Image(systemName: "speaker.wave.3.fill") }
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            .font(.footnote).foregroundStyle(.white.opacity(0.75))
            .background { SystemVolume.Host().frame(width: 1, height: 1).opacity(0.01).allowsHitTesting(false).accessibilityHidden(true) }
    }
}

/// Fließender Hintergrund aus neun Farben des Covers.
private struct Backdrop: View {
    var id: String?
    @State private var player = Player.shared
    @State private var tone: Tone?
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack {
            Color(white: 0.16)
            if let tone, tone.mesh.count == 9 {
                TimelineView(.animation(minimumInterval: 1 / 30, paused: still || !player.isPlaying)) { context in
                    MeshGradient(width: 3, height: 3, points: Self.points(context.date.timeIntervalSinceReferenceDate),
                                 colors: tone.mesh.map { Color(.sRGBLinear, red: $0[0], green: $0[1], blue: $0[2]) }, colorSpace: .perceptual)
                }
                .id(tone.mesh).transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.8), value: tone)
        .task(id: id) {
            let new = await Covers.shared.tone(id)
            if !Task.isCancelled { tone = new }
        }
        .accessibilityHidden(true)
    }

    /// Ecken bleiben fest, Kantenpunkte gleiten auf ihrer Kante, die Mitte kreist.
    private static func points(_ t: Double) -> [SIMD2<Float>] {
        func wave(_ speed: Double, _ size: Double) -> Float { Float(0.5 + sin(t * speed) * size) }
        func at(_ x: Float, _ y: Float) -> SIMD2<Float> { SIMD2(x, y) }
        return [
            at(0, 0), at(wave(0.31, 0.24), 0), at(1, 0),
            at(0, wave(0.27, 0.22)), at(wave(0.43, 0.26), wave(0.37, 0.24)), at(1, wave(0.35, 0.22)),
            at(0, 1), at(wave(0.23, 0.24), 1), at(1, 1),
        ]
    }
}

/// Eigene View, damit nur sie im Takt der Wiedergabe neu zeichnet und nicht der ganze Player samt offenem Menü.
private struct Timeline: View {
    var badge: String?
    @State private var player = Player.shared
    @State private var scrub: Double?

    var body: some View {
        let position = min(scrub ?? player.position, max(player.duration, 1))
        return VStack(spacing: 2) {
            FatSlider(title: "Position", value: position, total: max(player.duration, 1), step: 10, spoken: time(position), jumps: true) { scrub = $0 } commit: { player.seek($0); scrub = nil }
                .modifier(Grip())
            HStack {
                Text(time(position)).accessibilityIdentifier("elapsed").frame(maxWidth: .infinity, alignment: .leading)
                if let badge { Text(badge).layoutPriority(1) }
                Text("−" + time(player.duration - position)).frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(.caption.weight(.semibold).monospacedDigit()).opacity(0.8).lineLimit(1).dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .allowsHitTesting(false)
        }
    }
}

struct NowPlayingView: View {
    private enum Mode { case cover, lyrics, queue }

    @State private var player = Player.shared
    @State private var store = Store.shared
    @State private var mode = Mode.cover
    @State private var showEqualizer = false
    @Namespace private var space
    @AppStorage("filledCover") private var filledSetting = false
    @AppStorage("showStars") private var showStars = false
    @AppStorage("showBadge") private var showBadge = true
    @AppStorage("keepAwake") private var keepAwake = false
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let song = player.song {
            page(song)
                // Farben gelten nur für den Player, nicht für die Sheets darüber.
                .environment(\.colorScheme, .dark).tint(.white)
                .accessibilityAction(.escape) { dismiss() }
                .preferredColorScheme(.dark)
                .onAppear { UIApplication.shared.isIdleTimerDisabled = keepAwake }
                .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
                .onChange(of: song.isRadio) { if song.isRadio, mode == .lyrics { mode = .cover } }
                .sheet(isPresented: $showEqualizer) {
                    NavigationStack { EqualizerView().toolbar { Button("Fertig") { showEqualizer = false } } }
                }
                .sheet(item: $store.addToPlaylist) { AddToPlaylistView(songs: $0.songs) }
                .modifier(ErrorAlert())
        } else { Color.clear.onAppear { dismiss() } }
    }

    private func page(_ song: Song) -> some View {
        let filled = filledSetting && width == .compact && mode == .cover
        return VStack(spacing: 0) {
            VStack(spacing: 0) {
                Button { dismiss() } label: { Capsule().fill(.white.opacity(0.45)).frame(width: 36, height: 5).frame(width: 90, height: 32).contentShape(.rect) }
                    .buttonStyle(.plain).accessibilityLabel("Player schließen")
                if mode != .cover {
                    HStack(spacing: 13) {
                        cover(song, radius: 9).frame(width: 64)
                        details(song, .headline)
                    }
                    .padding(.top, 2).padding(.bottom, 10)
                }
            }
            switch mode {
            case .cover:
                if filled { Spacer(minLength: 8) } else {
                    cover(song, radius: 14).frame(maxWidth: 460).shadow(color: .black.opacity(0.45), radius: 28, y: 16).padding(.top, 10)
                        .scaleEffect(player.isPlaying || still ? 1 : 0.82).animation(.spring(duration: 0.5, bounce: 0.3), value: player.isPlaying)
                        .frame(maxHeight: .infinity)
                }
                details(song, .title2).padding(.top, 14)
                if showStars, !song.isRadio { Stars(id: song.id, server: song.userRating, gap: 6).padding(.leading, -6).frame(maxWidth: .infinity, alignment: .leading) }
            case .lyrics: LyricsView(song: song).transition(.opacity)
            case .queue: QueueView().transition(.opacity)
            }
            if !song.isRadio { Timeline(badge: showBadge ? song.qualityLabel : nil).padding(.top, 14) }
            controls.padding(.vertical, mode == .cover ? 20 : 10)
            VolumeBar()
            extras(song).padding(.top, 14).padding(.bottom, 10)
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: 620).frame(maxWidth: .infinity)
        .background(alignment: .top) {
            if filled {
                Cover(id: song.coverArt, large: true, radius: 0)
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0.72), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                    .ignoresSafeArea().transition(.opacity)
            }
        }
        .background { Backdrop(id: song.coverArt).ignoresSafeArea() }
        // Runterziehen zum Schließen bringt der Zoom-Übergang selbst mit.
        .contentShape(.rect)
        .sensoryFeedback(.impact(weight: .light), trigger: player.isPlaying)
        .foregroundStyle(.white)
    }

    private func cover(_ song: Song, radius: CGFloat) -> some View {
        Cover(id: song.coverArt, large: true, symbol: song.isRadio ? "antenna.radiowaves.left.and.right" : "music.note", radius: radius)
            .matchedGeometryEffect(id: "cover", in: space)
    }

    private func details(_ song: Song, _ style: Font.TextStyle) -> some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(song.title).font(.system(style, weight: .bold)).minimumScaleFactor(0.75).accessibilityIdentifier("nowTitle")
                Text(song.artist ?? "").font(style == .headline ? .callout : .title3).opacity(0.75)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if !song.isRadio {
                let on = store.isStarred(song.id, song.starred)
                Button { store.setStar(!on, song.id, song: song) } label: { chip(on ? "star.fill" : "star") }
                    .accessibilityLabel(on ? "Aus Favoriten entfernen" : "Zu Favoriten hinzufügen")
            }
            GlassMenu {
                Button("Equalizer", systemImage: "slider.vertical.3") { showEqualizer = true }
                GlassSubmenu("Schlaftimer", player.sleepDate != nil || player.sleepAtEnd ? "moon.zzz.fill" : "moon.zzz") {
                    if player.sleepDate != nil || player.sleepAtEnd { Button("Ausschalten", role: .destructive) { player.sleepDate = nil; player.sleepAtEnd = false } }
                    Button("Am Ende des Titels") { player.sleepDate = nil; player.sleepAtEnd = true }
                    ForEach([15, 30, 45, 60, 90], id: \.self) { m in
                        Button("\(m) Minuten") { player.sleepAtEnd = false; player.sleepDate = .now.addingTimeInterval(Double(m) * 60) }
                    }
                }
                if !song.isRadio { Divider().padding(.vertical, 6); SongMenu(song: song) }
            } label: { chip("ellipsis").accessibilityLabel("Mehr") }
        }
        .buttonStyle(.plain).dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    /// Rahmen und Form gehören in das Label, sonst reagiert nur das Symbol selbst auf Tippen.
    private func chip(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).frame(width: 32, height: 32)
            .background(.white.opacity(0.16), in: .circle).frame(width: 40, height: 44).contentShape(.rect)
    }

    private var controls: some View {
        HStack(spacing: 44) {
            Button { player.back() } label: { Image(systemName: "backward.fill").font(.system(size: 34)).frame(width: 64, height: 60).contentShape(.rect) }.accessibilityLabel("Zurück")
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 48)).frame(width: 64, height: 60).contentTransition(.symbolEffect(.replace)).contentShape(.rect)
            }
            .accessibilityLabel(player.isPlaying ? "Pause" : "Abspielen").accessibilityIdentifier("playPause")
            Button { player.skip() } label: { Image(systemName: "forward.fill").font(.system(size: 34)).frame(width: 64, height: 60).contentShape(.rect) }
                .accessibilityLabel("Weiter").accessibilityIdentifier("skip")
        }
        .buttonStyle(GlassPress(scale: 0.8))
    }

    private func extras(_ song: Song) -> some View {
        HStack {
            tab("Songtext", "quote.bubble", .lyrics).disabled(song.isRadio).opacity(song.isRadio ? 0.4 : 1)
            Spacer()
            ZStack { Image(systemName: "airplay.audio").accessibilityHidden(true); RoutePicker().accessibilityLabel("Ausgabegerät") }
                .frame(width: 44, height: 44)
            Spacer()
            tab("Warteschlange", "list.bullet", .queue)
        }
        .font(.system(size: 21, weight: .semibold)).padding(.horizontal, 24)
    }

    private func tab(_ title: String, _ symbol: String, _ target: Mode) -> some View {
        let on = mode == target
        return Button { withAnimation(still ? nil : .smooth(duration: 0.45)) { mode = on ? .cover : target } } label: {
            Image(systemName: symbol).frame(width: 44, height: 44)
                .foregroundStyle(on ? .black.opacity(0.8) : .white.opacity(0.85))
                .background { if on { RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.88)) } }
                .contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct QueueView: View {
    @State private var player = Player.shared

    var body: some View {
        let upcoming = player.queue.dropFirst(player.index + 1)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                toggle("Zufallswiedergabe", "shuffle", player.isShuffled, player.isShuffled ? "ein" : "aus") { player.toggleShuffle() }
                toggle("Wiederholen", player.repeatMode == .one ? "repeat.1" : "repeat", player.repeatMode != .off,
                       player.repeatMode == .off ? "aus" : player.repeatMode == .one ? "Titel" : "alle") { player.cycleRepeat() }
                toggle("AutoMix, spielt am Ende ähnliche Titel weiter", "infinity", player.autoMix, player.autoMix ? "ein" : "aus") { player.autoMix.toggle() }
            }
            HStack {
                Text("Als Nächstes").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { player.removeUpcoming(IndexSet(0..<upcoming.count)) } label: { Text("Leeren").font(.subheadline).frame(minHeight: 32).contentShape(.rect) }
                    .disabled(upcoming.isEmpty)
            }
            if upcoming.isEmpty {
                Text(player.autoMix ? "Danach geht es mit ähnlichen Titeln weiter." : "Danach ist Schluss.").font(.subheadline).opacity(0.75)
                Spacer(minLength: 0)
            } else {
                List {
                    ForEach(upcoming) { entry in
                        Button { player.jump(to: entry) } label: {
                            HStack(spacing: 12) {
                                Cover(id: entry.song.coverArt, radius: 6).frame(width: 46)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(entry.song.title)
                                    Text(entry.song.artist ?? "").font(.subheadline).opacity(0.7)
                                }
                                .lineLimit(1)
                                Spacer(minLength: 0)
                                // Halten und ziehen sortiert um, Wischen entfernt.
                                Image(systemName: "line.3.horizontal").font(.subheadline).opacity(0.6).accessibilityHidden(true)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .listRowInsets(EdgeInsets(top: 5, leading: 0, bottom: 5, trailing: 0)).listRowSeparator(.hidden).listRowBackground(Color.clear)
                    }
                    .onDelete { player.removeUpcoming($0) }
                    .onMove { player.moveUpcoming($0, $1) }
                }
                .listStyle(.plain).scrollContentBackground(.hidden).scrollIndicators(.hidden)
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.88), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func toggle(_ title: String, _ symbol: String, _ on: Bool, _ value: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(on ? .black.opacity(0.8) : .white).background(.white.opacity(on ? 0.88 : 0.16), in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(.plain).accessibilityLabel(title).accessibilityValue(value)
    }
}

private struct LyricsView: View {
    var song: Song
    @State private var player = Player.shared
    @State private var browsing = false
    @AppStorage("lyricsSize") private var size = 30.0

    var body: some View {
        Loader { try await LyricsSource.load(song) } content: { lyrics in
            if let lyrics, let lines = lyrics.line, !lines.isEmpty { text(lines, lyrics) } else {
                ContentUnavailableView("Kein Songtext", systemImage: "quote.bubble", description: Text("Für diesen Titel wurde kein Text gefunden. Die Online-Suche kannst du unter Einstellungen → Songtexte einschalten."))
            }
        }
        .id(song.id).frame(maxHeight: .infinity)
    }

    private func text(_ lines: [LyricLine], _ lyrics: Lyrics) -> some View {
        // Positiver Offset heißt laut OpenSubsonic: Text erscheint früher.
        let now = player.position * 1000 + Double(lyrics.offset ?? 0)
        let active = lyrics.synced ? lines.lastIndex { Double($0.start ?? 0) <= now } : nil
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: size * 0.8) {
                    ForEach(lines.indices, id: \.self) { i in
                        let ahead = i - (active ?? 0), clear = browsing || !lyrics.synced
                        Button { player.seek(Double((lines[i].start ?? 0) - (lyrics.offset ?? 0)) / 1000) } label: {
                            Text(lines[i].value.isEmpty ? "♪" : lines[i].value)
                                .font(.system(size: size, weight: .bold))
                                .foregroundStyle(.white.opacity(i == active ? 1 : clear ? 0.8 : ahead < 0 ? 0.35 : 0.5))
                                .multilineTextAlignment(.leading)
                                .scaleEffect(i == active ? 1.04 : 1, anchor: .leading)
                        }
                        // Je weiter weg, desto unschärfer. Beim Blättern bleibt alles lesbar.
                        .blur(radius: clear || i == active ? 0 : min(Double(abs(ahead)) * 0.8, 3.5))
                        .buttonStyle(.plain).disabled(!lyrics.synced)
                        .accessibilityIdentifier(i == active ? "activeLyric" : "")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 30).padding(.bottom, lyrics.synced ? 320 : 40).padding(.trailing, 14)
                .animation(.smooth(duration: 0.45), value: active)
            }
            .scrollIndicators(.hidden)
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.07), .init(color: .black, location: 0.8), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
            .onScrollPhaseChange { _, phase in if phase == .interacting { browsing = true } }
            .task(id: "\(browsing) \(active ?? -1)") {
                if browsing {
                    // Nach dem Blättern erst wieder folgen, wenn eine Weile Ruhe ist.
                    try? await Task.sleep(for: .seconds(3))
                    if !Task.isCancelled { withAnimation { browsing = false } }
                } else { withAnimation(.smooth(duration: 0.5)) { proxy.scrollTo(active ?? 0, anchor: UnitPoint(x: 0.5, y: 0.22)) } }
            }
        }
    }
}
