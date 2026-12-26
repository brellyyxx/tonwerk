import CoreMotion
import SwiftUI

/// Liquid Glass gibt es erst ab iOS 26. Hier entsteht es aus vier Schichten: Unschärfe, am Rand gebrochener Inhalt,
/// Lichtkante, die der Neigung des Geräts folgt, und Schatten.
struct Glass: ViewModifier {
    var radius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var opaque

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        content.background {
            ZStack {
                shape.fill(.black.opacity(0.4)).blur(radius: 14).offset(y: 8)
                ZStack {
                    if opaque { Color(.secondarySystemBackground) } else {
                        Rectangle().fill(.ultraThinMaterial)
                        // Leicht weich, damit gebrochene Schrift nicht zackig wirkt.
                        Lens(radius: radius).blur(radius: 2)
                        Color(.systemBackground).opacity(0.28)
                        LinearGradient(colors: [.white.opacity(0.16), .white.opacity(0.02), .white.opacity(0.07)], startPoint: .top, endPoint: .bottom)
                    }
                    Rim(radius: radius)
                }
                .clipShape(shape)
            }
        }
    }
}

extension View {
    func glass(_ radius: CGFloat) -> some View { modifier(Glass(radius: radius)) }
}

/// Eigene View, damit beim Kippen nur die Lichtkante neu zeichnet.
private struct Rim: View {
    var radius: CGFloat
    @State private var tilt = Tilt.shared
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        ZStack {
            shape.strokeBorder(.white.opacity(0.22), lineWidth: 5).blur(radius: 4)
            shape.strokeBorder(AngularGradient(stops: [
                .init(color: .white.opacity(0.15), location: 0), .init(color: .white.opacity(0.4), location: 0.12), .init(color: .white.opacity(0.1), location: 0.35),
                .init(color: .white.opacity(0.85), location: 0.62), .init(color: .white.opacity(0.3), location: 0.8), .init(color: .white.opacity(0.15), location: 1),
            ], center: .center, angle: .radians(tilt.angle)), lineWidth: 1)
        }
        .blendMode(.plusLighter).allowsHitTesting(false)
    }
}

/// Neigung des Geräts für die Lichtkante. Läuft nur, solange die App sichtbar ist.
@MainActor @Observable final class Tilt {
    static let shared = Tilt()
    private(set) var angle = 0.0
    @ObservationIgnored private let motion = CMMotionManager()

    func run(_ on: Bool) {
        guard motion.isDeviceMotionAvailable, on != motion.isDeviceMotionActive else { return }
        guard on else { return motion.stopDeviceMotionUpdates() }
        motion.deviceMotionUpdateInterval = 1 / 20
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let gravity = data?.gravity else { return }
            let new = gravity.x * 1.2 + (gravity.y + 0.7) * 0.5
            MainActor.assumeIsolated {
                // Zittern der Hand nicht zeichnen.
                if let self, abs(new - self.angle) > 0.03 { self.angle = new }
            }
        }
    }
}

private struct Lens: UIViewRepresentable {
    var radius: CGFloat
    func makeUIView(context: Context) -> LensView { LensView() }
    func updateUIView(_ view: LensView, context: Context) {
        view.radius = radius
        view.setNeedsLayout()
    }
}

/// Vier Ringe am Rand, die den echten Inhalt dahinter live und zur Mitte hin versetzt zeigen. So bricht auch eine dicke Glaskante.
/// Die Ringe nutzen _UIPortalView, eine private Klasse von UIKit. Fehlt sie einmal, bleibt nur die Unschärfe darunter.
private final class LensView: UIView {
    var radius: CGFloat = 0
    private var rings: [(ring: UIView, portal: UIView, shift: CGFloat)] = []
    private weak var source: UIView?
    private var tries = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        guard let type = NSClassFromString("_UIPortalView") as? UIView.Type, type.instancesRespond(to: NSSelectorFromString("setSourceView:")) else { return }
        rings = [20, 12, 6, 2].map { shift in
            let ring = UIView(), portal = type.init(frame: .zero)
            ring.addSubview(portal)
            ring.layer.mask = CAShapeLayer()
            addSubview(ring)
            return (ring, portal, shift)
        }
        // Mit der Tastatur wandert die Leiste, ohne dass sich ihre Größe ändert.
        for name in [UIResponder.keyboardDidShowNotification, UIResponder.keyboardDidHideNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(moved), name: name, object: nil)
        }
    }
    required init?(coder: NSCoder) { nil }

    @objc private func moved() { setNeedsLayout() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        tries = 0
        setNeedsLayout()
    }

    private static func tabs(_ controller: UIViewController?) -> UIView? {
        guard let controller else { return nil }
        if controller is UITabBarController { return controller.view }
        return controller.children.lazy.compactMap(tabs).first
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard window != nil, !rings.isEmpty, bounds.width > 0, bounds.height > 0 else { return }
        if source == nil {
            guard let found = Self.tabs(window?.rootViewController), !isDescendant(of: found) else {
                // Beim Start kann die Tab-Ansicht noch fehlen.
                tries += 1
                if tries < 20 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.setNeedsLayout() } }
                return
            }
            source = found
            for r in rings { r.portal.setValue(found, forKey: "sourceView") }
        }
        guard let source else { return }
        let middle = CGPoint(x: bounds.midX, y: bounds.midY), focus = convert(middle, to: source)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, r) in rings.enumerated() {
            r.ring.frame = bounds
            let outer = bounds.insetBy(dx: CGFloat(i) * 3, dy: CGFloat(i) * 3), inner = outer.insetBy(dx: 3, dy: 3)
            let path = UIBezierPath(roundedRect: outer, cornerRadius: max(min(radius, bounds.height / 2) - CGFloat(i) * 3, 0))
            path.append(UIBezierPath(roundedRect: inner, cornerRadius: max(min(radius, bounds.height / 2) - CGFloat(i + 1) * 3, 0)))
            let mask = r.ring.layer.mask as? CAShapeLayer
            mask?.frame = bounds
            mask?.fillRule = .evenOdd
            mask?.path = path.cgPath
            // Vergrößerung um die Mitte verschiebt den Inhalt am Rand genau um shift Punkte.
            let sx = 1 + r.shift / (bounds.width / 2), sy = 1 + r.shift / (bounds.height / 2)
            r.portal.transform = .identity
            r.portal.bounds = CGRect(origin: .zero, size: source.bounds.size)
            r.portal.center = CGPoint(x: middle.x + sx * (source.bounds.midX - focus.x), y: middle.y + sy * (source.bounds.midY - focus.y))
            r.portal.transform = CGAffineTransform(scaleX: sx, y: sy)
        }
        CATransaction.commit()
    }
}

/// Glas gibt beim Drücken nach und federt zurück.
struct GlassPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var still
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? 0.12 : 0)
            .scaleEffect(configuration.isPressed && !still ? 1.08 : 1)
            .animation(.bouncy(duration: 0.35, extraBounce: 0.2), value: configuration.isPressed)
    }
}

/// Runde Glasknöpfe. Kein Label, denn dessen Stil verwirft die Navigationsleiste.
struct RoundIcon: View {
    var title, symbol: String
    init(_ title: String, _ symbol: String) { (self.title, self.symbol) = (title, symbol) }
    var body: some View {
        Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).frame(width: 36, height: 36)
            .background(.ultraThinMaterial, in: .circle)
            .overlay { Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.08), .white.opacity(0.2)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8) }
            .contentShape(.circle).accessibilityLabel(title)
    }
}

/// Mit eigenem Zurück-Knopf schaltet iOS das Zurückwischen ab, hier kommt es wieder.
extension UINavigationController: UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }
    public func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool { viewControllers.count > 1 }
}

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

/// Schwebende Leiste: Mini-Player als Kapsel, darunter Tabs und der runde Suchknopf.
struct GlassBar: View {
    @Binding var tab: AppTab
    /// Nochmal auf den offenen Tab tippen führt an seinen Anfang.
    var again: () -> Void
    @State private var player = Player.shared
    @State private var preview = Preview.shared
    @State private var typing = false
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var still
    private let tabs: [AppTab] = [.home, .library, .settings]

    var body: some View {
        VStack(spacing: 9) {
            if let song = preview.song { PreviewBar(song: song).padding(.horizontal, 12).padding(.vertical, 6).glass(27) } else if let song = player.song { mini(song) }
            if !typing {
                HStack(spacing: 9) {
                    HStack(spacing: 0) { ForEach(tabs, id: \.self) { item($0) } }
                        .padding(4).frame(height: 62).glass(31)
                        .overlay { GeometryReader { g in Color.clear.contentShape(.rect).allowsHitTesting(false).onAppear { width = g.size.width }.onChange(of: g.size.width) { width = $1 } } }
                        // Finger auflegen und zum anderen Tab ziehen geht auch.
                        .simultaneousGesture(DragGesture(minimumDistance: 10).onChanged { g in
                            select(tabs[min(max(Int(g.location.x / max(width, 1) * CGFloat(tabs.count)), 0), tabs.count - 1)])
                        })
                    Button { tab == .search ? again() : select(.search) } label: {
                        Image(systemName: AppTab.search.symbol).font(.title2.weight(.medium)).foregroundStyle(tab == .search ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                            .frame(width: 62, height: 62).glass(31).contentShape(.circle)
                    }
                    .buttonStyle(GlassPress()).accessibilityLabel("Suche").accessibilityIdentifier("tab.Suche")
                    .accessibilityAddTraits(tab == .search ? .isSelected : [])
                }
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 20).frame(maxWidth: 520)
        .padding(.bottom, typing ? 6 : bottom > 0 ? -12 : 8)
        .sensoryFeedback(.selection, trigger: tab)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in withAnimation(.smooth(duration: 0.25)) { typing = true } }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in withAnimation(.smooth(duration: 0.25)) { typing = false } }
    }

    @State private var width: CGFloat = 0
    /// Ohne Home-Balken braucht die Leiste Abstand zum Rand.
    private var bottom: CGFloat {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.safeAreaInsets.bottom ?? 0
    }

    private func select(_ new: AppTab) {
        guard new != tab else { return }
        withAnimation(still ? nil : .bouncy(duration: 0.45, extraBounce: 0.12)) { tab = new }
    }

    private func item(_ item: AppTab) -> some View {
        Button { tab == item ? again() : select(item) } label: {
            VStack(spacing: 2) {
                Image(systemName: item.symbol).font(.system(size: 20, weight: .medium)).frame(height: 25)
                Text(item.rawValue).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(tab == item ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if tab == item {
                    Capsule().fill(.primary.opacity(0.13)).overlay { Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5) }
                        .matchedGeometryEffect(id: "selection", in: space)
                }
            }
            .contentShape(.capsule)
        }
        .buttonStyle(GlassPress()).accessibilityIdentifier("tab.\(item.rawValue)")
        .accessibilityAddTraits(tab == item ? .isSelected : [])
    }

    private func mini(_ song: Song) -> some View {
        HStack(spacing: 4) {
            Button { player.isExpanded = true } label: {
                HStack(spacing: 11) {
                    Cover(id: song.coverArt, symbol: song.isRadio ? "antenna.radiowaves.left.and.right" : "music.note", radius: 8).frame(width: 38)
                    Text(song.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity).contentShape(.rect)
            }
            .accessibilityLabel("\(song.title), \(song.artist ?? "")")
            .accessibilityIdentifier("miniPlayer").accessibilityHint("Öffnet den Player")
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title3).contentTransition(.symbolEffect(.replace)).frame(width: 44, height: 44).contentShape(.rect)
            }
            .accessibilityLabel(player.isPlaying ? "Pause" : "Abspielen")
            Button { player.skip() } label: { Image(systemName: "forward.fill").font(.title3).frame(width: 44, height: 44).contentShape(.rect) }
                .accessibilityLabel("Nächster Titel")
        }
        .buttonStyle(.plain).dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.leading, 9).padding(.trailing, 8).frame(height: 54).glass(27)
    }
}
