import SwiftUI

enum AppTab: String, CaseIterable {
    case home = "Start", library = "Mediathek", settings = "Einstellungen", search = "Suche"
    var symbol: String {
        switch self {
        case .home: "house.fill"
        case .library: "music.note.list"
        case .settings: "gearshape.fill"
        case .search: "magnifyingglass"
        }
    }
}

/// Schwebende Leiste aus drei Glasstücken. Beim Runterscrollen schrumpfen die Tabs zu einem Knopf und der Mini-Player rutscht dazwischen.
struct GlassBar: View {
    @Binding var tab: AppTab
    /// Der Player wächst aus dem Mini-Player heraus.
    var space: Namespace.ID
    /// Nochmal auf den offenen Tab tippen führt an seinen Anfang.
    var again: () -> Void

    @State private var player = Player.shared
    @State private var preview = Preview.shared
    @State private var typing = false
    @State private var compact = false
    @State private var width: CGFloat = 0
    /// Letzter Tab links, damit die geschrumpfte Leiste auch in der Suche etwas zeigt.
    @State private var last = AppTab.home
    @State private var lifted = false
    @State private var grown = false
    @State private var lens: CGFloat = 0
    @State private var stretch: CGFloat = 1
    @State private var hover = AppTab.home
    @State private var touches = 0
    @State private var bounces: [AppTab: Int] = [:]
    @Environment(\.accessibilityReduceMotion) private var still

    private let tabs: [AppTab] = [.home, .library, .settings]
    private let height: CGFloat = 58, gap: CGFloat = 8

    var body: some View {
        let small = compact && !typing && preview.song == nil
        let top: CGFloat = preview.song != nil ? 90 : player.song != nil ? 54 : 0
        let long = max(width - height - gap, 0)
        ZStack(alignment: .bottom) {
            if !typing {
                HStack(spacing: 0) {
                    switcher(small, max(long - 8, 0) / 3).frame(width: small ? height : long, height: height).glass(height / 2)
                        .scaleEffect(grown ? 1.03 : 1)
                    Spacer(minLength: 0)
                    search
                }
                .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
            if top > 0 {
                Group {
                    if let song = preview.song { PreviewBar(song: song).padding(.horizontal, 14).padding(.vertical, 6) } else if let song = player.song { mini(song, small) }
                }
                .frame(width: small ? max(width - 2 * (height + gap), 0) : width, height: small ? height : top)
                .glass(small ? height / 2 : 27)
                .offset(y: small || typing ? 0 : -(height + gap))
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: typing ? top : height + (top > 0 ? top + gap : 0), alignment: .bottom)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .animation(still ? nil : .spring(duration: 0.5, bounce: 0.24), value: small)
        .animation(still ? nil : .spring(duration: 0.45, bounce: 0.2), value: top)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .padding(.horizontal, 20).frame(maxWidth: 520)
        .padding(.bottom, typing ? 6 : bottom > 0 ? -12 : 8)
        .background { ScrollWatch { down in if !player.isExpanded, compact != down { compact = down } }.frame(width: 0, height: 0) }
        .sensoryFeedback(.selection, trigger: tab)
        .onChange(of: tab) {
            compact = false
            bounces[tab, default: 0] += 1
            if tab != .search { last = tab }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in withAnimation(.smooth(duration: 0.25)) { typing = true } }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in withAnimation(.smooth(duration: 0.25)) { typing = false } }
    }

    /// Ohne Home-Balken braucht die Leiste Abstand zum Rand.
    private var bottom: CGFloat {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.safeAreaInsets.bottom ?? 0
    }

    // MARK: Tabs

    private func switcher(_ small: Bool, _ cell: CGFloat) -> some View {
        let shown = lifted ? hover : tab, inner = height - 8
        return ZStack(alignment: .leading) {
            // Jeder Tab behält seinen Platz und blendet nur aus, allein der offene wandert in den Knopf.
            ZStack(alignment: .leading) {
                if !small, let index = tabs.firstIndex(of: tab) {
                    Capsule().fill(.primary.opacity(lifted ? 0.05 : 0.14)).frame(width: cell, height: inner).offset(x: CGFloat(index) * cell)
                }
                // Licht unter dem Finger, das durch das Glas streut.
                RadialGradient(colors: [.white.opacity(0.4), .clear], center: .center, startRadius: 0, endRadius: 75)
                    .frame(width: 150, height: 150).offset(x: lens + cell / 2 - 75).opacity(grown ? 1 : 0).allowsHitTesting(false).accessibilityHidden(true)
                ForEach(Array(tabs.enumerated()), id: \.element) { index, item in
                    let visible = !small || item == last
                    VStack(spacing: 1) {
                        Image(systemName: item.symbol).font(.system(size: small ? 22 : 20, weight: .medium)).frame(height: 25)
                            .symbolEffect(.bounce, value: bounces[item, default: 0])
                        if !small { Text(item.rawValue).font(.system(size: 10.5, weight: .semibold)).fixedSize() }
                    }
                    .foregroundStyle(shown == item ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                    .frame(width: small && visible ? inner : cell, height: inner)
                    .animation(.easeOut(duration: 0.15)) { $0.opacity(visible ? 1 : 0) }
                    .offset(x: small && visible ? 0 : CGFloat(index) * cell)
                    .accessibilityElement(children: .ignore).accessibilityLabel(item.rawValue).accessibilityIdentifier("tab.\(item.rawValue)")
                    .accessibilityAddTraits(tab == item ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { choose(item) }
                    .accessibilityHidden(!visible)
                }
            }
            .frame(width: small ? inner : cell * 3, height: inner, alignment: .leading).clipShape(.capsule)
            if lifted {
                // Liegt über den Symbolen und bricht sie.
                Glass(radius: inner / 2, style: .lens).frame(width: cell, height: inner)
                    .scaleEffect(x: (grown ? 1.14 : 1) * stretch, y: (grown ? 1.24 : 1) / stretch)
                    .offset(x: lens).allowsHitTesting(false).transition(.identity)
            }
        }
        .padding(4).contentShape(.capsule)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { g in
                    guard !small, cell > 0 else { return }
                    let spot = min(max(Int((g.location.x - 4) / cell), 0), tabs.count - 1)
                    if !lifted || !grown {
                        touches += 1
                        lens = CGFloat(tabs.firstIndex(of: tab) ?? spot) * cell
                        lifted = true
                    }
                    hover = tabs[spot]
                    withAnimation(still ? nil : .interactiveSpring(response: 0.3, dampingFraction: 0.68)) {
                        grown = true
                        lens = min(max(g.location.x - 4 - cell / 2, -6), cell * 2 + 6)
                        stretch = 1 + min(abs(g.velocity.width) / 4000, 0.2)
                    }
                }
                .onEnded { _ in
                    if small { return choose(last) }
                    let target = hover, touch = touches
                    withAnimation(still ? nil : .spring(duration: 0.38, bounce: 0.35)) {
                        grown = false
                        stretch = 1
                        lens = CGFloat(tabs.firstIndex(of: target) ?? 0) * cell
                    } completion: { if touch == touches { lifted = false } }
                    choose(target)
                }
        )
        .sensoryFeedback(.selection, trigger: hover)
    }

    private func choose(_ item: AppTab) {
        if compact { compact = false }
        if item == tab { bounces[item, default: 0] += 1; again() } else { tab = item }
    }

    private var search: some View {
        Button { choose(.search) } label: {
            Image(systemName: AppTab.search.symbol).font(.system(size: 22, weight: .semibold)).symbolEffect(.bounce, value: bounces[.search, default: 0])
                .foregroundStyle(tab == .search ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                .frame(width: height, height: height).glass(height / 2).contentShape(.circle)
        }
        .buttonStyle(GlassPress(scale: 1.14)).accessibilityLabel("Suche").accessibilityIdentifier("tab.Suche")
        .accessibilityAddTraits(tab == .search ? .isSelected : [])
    }

    // MARK: Mini-Player

    private func mini(_ song: Song, _ small: Bool) -> some View {
        HStack(spacing: 2) {
            Button { player.isExpanded = true } label: {
                HStack(spacing: 11) {
                    Cover(id: song.coverArt, symbol: song.isRadio ? "antenna.radiowaves.left.and.right" : "music.note", radius: 8).frame(width: 38)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(song.title).font(.subheadline.weight(.semibold))
                        Text(song.artist ?? "").font(.caption).foregroundStyle(.secondary)
                    }
                    .lineLimit(1).id(song.id).transition(.push(from: .bottom))
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(song.title), \(song.artist ?? "")")
            .accessibilityIdentifier("miniPlayer").accessibilityHint("Öffnet den Player")
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title3).contentTransition(.symbolEffect(.replace)).frame(width: 42, height: 44).contentShape(.rect)
            }
            .accessibilityLabel(player.isPlaying ? "Pause" : "Abspielen")
            if !small {
                Button { player.skip() } label: { Image(systemName: "forward.fill").font(.title3).frame(width: 42, height: 44).contentShape(.rect) }
                    .accessibilityLabel("Nächster Titel").transition(.scale(scale: 0.5).combined(with: .opacity))
            }
        }
        .buttonStyle(GlassPress(scale: 0.85))
        .padding(.leading, 9).padding(.trailing, 8)
        .animation(still ? nil : .smooth(duration: 0.4), value: song.id)
        .clipShape(.capsule).contentShape(.capsule)
        .matchedTransitionSource(id: "player", in: space) { $0.clipShape(RoundedRectangle(cornerRadius: 27)) }
    }
}

/// Meldet, ob gerade runter- oder hochgescrollt wird. Hört am Fenster mit, damit nicht jede Seite einzeln etwas melden muss.
private struct ScrollWatch: UIViewRepresentable {
    var changed: (Bool) -> Void

    func makeUIView(context: Context) -> Watcher { Watcher() }
    func updateUIView(_ view: Watcher, context: Context) { view.changed = changed }
    static func dismantleUIView(_ view: Watcher, coordinator: ()) { view.pan.view?.removeGestureRecognizer(view.pan) }

    final class Watcher: UIView, UIGestureRecognizerDelegate {
        var changed: (Bool) -> Void = { _ in }
        let pan = UIPanGestureRecognizer()

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            pan.addTarget(self, action: #selector(moved))
            pan.cancelsTouchesInView = false
            pan.delegate = self
        }
        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            pan.view?.removeGestureRecognizer(pan)
            window?.addGestureRecognizer(pan)
        }

        @objc private func moved() {
            let y = pan.translation(in: nil).y
            guard abs(y) > 28 else { return }
            changed(y < 0)
            pan.setTranslation(.zero, in: nil)
        }

        /// Nur senkrecht scrollbare Seiten, die auch wirklich länger als der Bildschirm sind.
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var view = touch.view
            while let current = view {
                if let scroll = current as? UIScrollView, scroll.contentSize.height > scroll.bounds.height + 60 { return true }
                view = current.superview
            }
            return false
        }
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
