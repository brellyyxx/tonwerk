import CoreMotion
import SwiftUI

/// Liquid Glass gibt es erst ab iOS 26. Hier entsteht es aus dem Live-Bild dahinter, das die GPU am Rand über ein Netz biegt,
/// dazu Tönung, Glanz, Lichtkante und Schatten.
struct Glass: UIViewRepresentable {
    enum Style { case regular, lens }
    var radius: CGFloat
    var style = Style.regular
    func makeUIView(context: Context) -> GlassView { GlassView(style) }
    func updateUIView(_ view: GlassView, context: Context) { view.radius = radius }
}

extension View {
    func glass(_ radius: CGFloat) -> some View { background { Glass(radius: radius) } }
}

final class GlassView: UIView {
    private final class Backdrop: UIView {
        override class var layerClass: AnyClass { TWBackdropClass() ?? CALayer.self }
    }

    var radius: CGFloat = 0 { didSet { if radius != oldValue { setNeedsLayout() } } }
    private let style: Glass.Style
    private let clip = UIView(), backdrop = Backdrop()
    /// Ersatz, falls iOS die private Ebene nicht mehr anbietet.
    private var fallback: UIVisualEffectView?
    private let sheen = CAGradientLayer(), rim = CAGradientLayer(), edge = CAShapeLayer()
    private var laid = CGRect.zero, laidRadius: CGFloat = 0

    init(_ style: Glass.Style) {
        self.style = style
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        clip.clipsToBounds = true
        addSubview(clip)
        // Die Linse über den Symbolen bleibt klar, die Leiste ist leicht matt.
        if TWBackdropClass() != nil, TWPrepareBackdrop(backdrop.layer, style == .lens ? 0 : 3.5, style == .lens ? 1 : 1.7, style == .lens ? 3 : 2) {
            clip.addSubview(backdrop)
        } else {
            let view = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
            clip.addSubview(view)
            fallback = view
        }
        clip.layer.addSublayer(sheen)
        rim.type = .conic
        rim.startPoint = CGPoint(x: 0.5, y: 0.5)
        edge.fillColor = nil
        edge.strokeColor = UIColor.black.cgColor
        edge.lineWidth = 1
        rim.mask = edge
        layer.addSublayer(rim)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = style == .lens ? 0.18 : 0.3
        layer.shadowRadius = style == .lens ? 6 : 14
        layer.shadowOffset = CGSize(width: 0, height: style == .lens ? 2 : 6)
        paint()
        tilt(Tilt.shared.angle)
        Tilt.shared.views.add(self)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: GlassView, _: UITraitCollection) in view.paint() }
        NotificationCenter.default.addObserver(self, selector: #selector(paint), name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
    }
    required init?(coder: NSCoder) { nil }

    @objc private func paint() {
        let dark = traitCollection.userInterfaceStyle != .light, opaque = UIAccessibility.isReduceTransparencyEnabled && style == .regular
        clip.backgroundColor = opaque ? .secondarySystemBackground : .clear
        backdrop.isHidden = opaque
        fallback?.isHidden = opaque
        func white(_ a: CGFloat) -> CGColor { UIColor(white: 1, alpha: a).cgColor }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Tönung und Glanz in einem: oben fällt mehr Licht ein, dunkel bleibt genug Kontrast für die weiße Schrift.
        if style == .lens { sheen.colors = [white(0.16), white(0.05), white(0.1)] } else if dark {
            sheen.colors = [UIColor(white: 0.2, alpha: 0.5).cgColor, UIColor(white: 0.08, alpha: 0.52).cgColor, UIColor(white: 0.13, alpha: 0.52).cgColor]
        } else { sheen.colors = [white(0.72), white(0.58), white(0.66)] }
        sheen.locations = [0, 0.5, 1]
        let strong: CGFloat = dark ? 0.8 : 1, weak: CGFloat = dark ? 0.12 : 0.4
        rim.colors = [white(strong), white(weak * 2), white(weak), white(strong * 0.6), white(weak * 2), white(weak), white(strong)]
        rim.locations = [0, 0.14, 0.34, 0.5, 0.64, 0.86, 1]
        CATransaction.commit()
    }

    func tilt(_ angle: Double) {
        // Ruhelage: Licht von oben links.
        let a = angle - .pi * 0.75
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rim.endPoint = CGPoint(x: 0.5 + cos(a) * 0.5, y: 0.5 + sin(a) * 0.5)
        CATransaction.commit()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0, bounds != laid || radius != laidRadius else { return }
        (laid, laidRadius) = (bounds, radius)
        let r = min(radius, bounds.height / 2, bounds.width / 2)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        clip.frame = bounds
        clip.layer.cornerRadius = r
        backdrop.frame = clip.bounds
        fallback?.frame = clip.bounds
        sheen.frame = clip.bounds
        rim.frame = bounds
        edge.frame = bounds
        edge.path = UIBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerRadius: max(r - 0.5, 0)).cgPath
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: r).cgPath
        if fallback == nil { TWBend(backdrop.layer, r, style == .lens ? 13 : 17, style == .lens ? 12 : 24) }
        CATransaction.commit()
    }
}

/// Neigung des Geräts für die Lichtkante. Läuft nur, solange die App sichtbar ist.
@MainActor final class Tilt {
    static let shared = Tilt()
    let views = NSHashTable<GlassView>.weakObjects()
    private(set) var angle = 0.0
    private let motion = CMMotionManager()

    func run(_ on: Bool) {
        guard motion.isDeviceMotionAvailable, on != motion.isDeviceMotionActive else { return }
        guard on else { return motion.stopDeviceMotionUpdates() }
        motion.deviceMotionUpdateInterval = 1 / 30
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let gravity = data?.gravity else { return }
            let target = gravity.x * 2.2 + (gravity.y + 0.7) * 0.8
            MainActor.assumeIsolated {
                guard let self else { return }
                // Weich nachziehen, Zittern der Hand nicht zeichnen.
                let new = self.angle + (target - self.angle) * 0.2
                guard abs(new - self.angle) > 0.003 else { return }
                self.angle = new
                for view in self.views.allObjects { view.tilt(new) }
            }
        }
    }
}

/// Gibt beim Drücken nach und federt zurück. Nur Größe, denn Deckkraft oder Helligkeit würden das Glas darunter ausschalten.
struct GlassPress: ButtonStyle {
    var scale = 1.1
    @Environment(\.accessibilityReduceMotion) private var still
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !still ? scale : 1)
            .animation(.spring(duration: 0.35, bounce: 0.45), value: configuration.isPressed)
    }
}

/// Runde Glasknöpfe. Kein Label, denn dessen Stil verwirft die Navigationsleiste.
struct RoundIcon: View {
    var title, symbol: String
    init(_ title: String, _ symbol: String) { (self.title, self.symbol) = (title, symbol) }
    var body: some View {
        Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).contentTransition(.symbolEffect(.replace)).frame(width: 38, height: 38)
            .glass(19).contentShape(.circle).accessibilityLabel(title)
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
