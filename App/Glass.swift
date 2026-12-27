import CoreMotion
import SwiftUI

/// Liquid Glass gibt es erst ab iOS 26. Hier entsteht es aus dem Live-Bild dahinter, das die GPU am Rand über ein Netz biegt,
/// dazu Tönung, Glanz, Lichtkante und Schatten. Getönt ist vor allem die Mitte, damit die Schrift lesbar und der gebogene Rand klar bleibt.
struct Glass: UIViewRepresentable {
    /// panel: matt und dunkel genug für Text in Dialogen und Menüs.
    enum Style { case regular, lens, panel }
    var radius: CGFloat
    var style = Style.regular
    func makeUIView(context: Context) -> GlassView { GlassView(style) }
    func updateUIView(_ view: GlassView, context: Context) { view.radius = radius }
}

extension View {
    func glass(_ radius: CGFloat, _ style: Glass.Style = .regular) -> some View { background { Glass(radius: radius, style: style) } }
}

/// Was man am Glas in den Einstellungen verstellen kann.
enum GlassLook: String, CaseIterable {
    case bend, edge, blur, saturation, brightness, tint, rim, glow, shadow

    var title: String {
        switch self {
        case .bend: "Biegung"
        case .edge: "Breite der Biegung"
        case .blur: "Unschärfe"
        case .saturation: "Farbkraft"
        case .brightness: "Helligkeit"
        case .tint: "Tönung"
        case .rim: "Umrandung"
        case .glow: "Leuchten am Rand"
        case .shadow: "Schatten"
        }
    }
    var range: ClosedRange<Double> {
        switch self {
        case .bend: 0...2
        case .edge: 4...28
        case .blur: 0...12
        case .saturation: 0...3
        case .brightness: -0.3...0.3
        case .rim: 0...1.25
        case .tint, .glow, .shadow: 0...1
        }
    }
    var standard: Double {
        switch self {
        case .bend: 1
        case .edge: 24
        case .blur: 2
        case .saturation: 1.8
        case .brightness, .glow: 0
        case .tint: 0.36
        case .rim: 1
        case .shadow: 0.3
        }
    }
    var key: String { "glass" + rawValue.capitalized }
    var value: Double { UserDefaults.standard.object(forKey: key) as? Double ?? standard }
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
    private let tint = CALayer(), glow = CALayer(), sheen = CAGradientLayer(), rim = CAGradientLayer(), edge = CAShapeLayer()
    private var laid = CGRect.zero, laidRadius: CGFloat = 0

    init(_ style: Glass.Style) {
        self.style = style
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        clip.clipsToBounds = true
        addSubview(clip)
        if TWBackdropClass() != nil, prepare() {
            clip.addSubview(backdrop)
        } else {
            let view = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
            clip.addSubview(view)
            fallback = view
        }
        // Schatten als weich auslaufende Flächen: innen die Tönung, außen ein Lichtsaum, den die runde Form abschneidet.
        tint.shadowOffset = .zero
        tint.shadowRadius = 8
        tint.isHidden = style != .regular
        glow.shadowOffset = .zero
        glow.shadowRadius = 4
        glow.shadowColor = UIColor.white.cgColor
        for part in [tint, sheen, glow] { clip.layer.addSublayer(part) }
        rim.type = .conic
        rim.startPoint = CGPoint(x: 0.5, y: 0.5)
        edge.fillColor = nil
        edge.strokeColor = UIColor.black.cgColor
        edge.lineWidth = 1
        rim.mask = edge
        layer.addSublayer(rim)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowRadius = style == .lens ? 6 : 14
        layer.shadowOffset = CGSize(width: 0, height: style == .lens ? 2 : 6)
        paint()
        tilt(Tilt.shared.angle)
        Tilt.shared.views.add(self)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: GlassView, _: UITraitCollection) in view.paint() }
        NotificationCenter.default.addObserver(self, selector: #selector(paint), name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
    }
    required init?(coder: NSCoder) { nil }

    /// Dunkel werden helle Flächen gedämpft, hell werden dunkle angehoben. Die Linse über den Symbolen bleibt klar.
    @discardableResult private func prepare() -> Bool {
        if style == .lens { return TWPrepareBackdrop(backdrop.layer, 0, 1, 1, 0, 3) }
        let dark = traitCollection.userInterfaceStyle != .light
        if style == .panel { return TWPrepareBackdrop(backdrop.layer, GlassLook.blur.value + 4, GlassLook.saturation.value, 0.3, dark ? 0.09 : 0.68, 2) }
        let light = GlassLook.brightness.value
        return TWPrepareBackdrop(backdrop.layer, GlassLook.blur.value, GlassLook.saturation.value, dark ? 0.7 + light : 0.6, dark ? 0.03 : 0.38 + light, 2)
    }

    /// Übernimmt geänderte Einstellungen überall sofort.
    static func refresh() { for view in Tilt.shared.views.allObjects { view.paint(); view.bend() } }

    private func bend() {
        guard fallback == nil else { return }
        let r = min(radius, bounds.height / 2, bounds.width / 2), strength = CGFloat(GlassLook.bend.value), depth: CGFloat = style == .lens ? 18 : CGFloat(GlassLook.edge.value)
        TWBend(backdrop.layer, r, depth, min(style == .lens ? 22 : 30, r) * strength, style == .lens ? 1.1 : 1)
    }

    @objc private func paint() {
        if fallback == nil { prepare() }
        let dark = traitCollection.userInterfaceStyle != .light, opaque = UIAccessibility.isReduceTransparencyEnabled && style != .lens
        clip.backgroundColor = opaque ? .secondarySystemBackground : .clear
        backdrop.isHidden = opaque
        fallback?.isHidden = opaque
        func white(_ a: CGFloat) -> CGColor { UIColor(white: 1, alpha: a).cgColor }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tint.shadowColor = dark ? UIColor.black.cgColor : UIColor.white.cgColor
        tint.shadowOpacity = opaque ? 0 : Float(min(GlassLook.tint.value * (dark ? 1 : 1.25), 1))
        glow.shadowOpacity = opaque ? 0 : Float(GlassLook.glow.value)
        layer.shadowOpacity = Float(GlassLook.shadow.value) * (style == .lens ? 0.6 : 1)
        sheen.isHidden = opaque
        sheen.colors = style == .lens ? [white(0.14), white(0.02), white(0.08)] : [white(0.08), white(0.02), white(0.04)]
        sheen.locations = [0, 0.45, 1]
        let strength = CGFloat(GlassLook.rim.value), strong: CGFloat = (dark ? 0.8 : 1) * strength, weak: CGFloat = (dark ? 0.12 : 0.4) * strength
        rim.colors = [strong, weak * 2, weak, strong * 0.6, weak * 2, weak, strong].map { (a: CGFloat) -> CGColor in white(min(a, 1)) }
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
        for part in [tint, sheen, glow] { part.frame = clip.bounds }
        let inset = min(4, r * 0.2)
        tint.shadowPath = UIBezierPath(roundedRect: bounds.insetBy(dx: inset, dy: inset), cornerRadius: max(r - inset, 0)).cgPath
        let ring = UIBezierPath(rect: bounds.insetBy(dx: -20, dy: -20))
        ring.append(UIBezierPath(roundedRect: bounds, cornerRadius: r).reversing())
        glow.shadowPath = ring.cgPath
        rim.frame = bounds
        edge.frame = bounds
        edge.path = UIBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerRadius: max(r - 0.5, 0)).cgPath
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: r).cgPath
        bend()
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
