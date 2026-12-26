import SwiftUI

/// Die prägende Farbe eines Covers, so eingestellt, dass Schrift darauf immer lesbar bleibt.
struct Tone: Equatable, Sendable {
    /// Linear, nicht sRGB: Nur so lässt sich die Leuchtdichte für den Kontrast direkt rechnen.
    private(set) var red, green, blue: Double
    /// Wie stark ein Coverhintergrund abdunkeln muss, damit weiße Schrift auch auf der hellsten Stelle trägt.
    private(set) var dim: Double

    static func luminance(_ r: Double, _ g: Double, _ b: Double) -> Double { 0.2126 * r + 0.7152 * g + 0.0722 * b }

    init?(_ image: UIImage) {
        guard let source = image.cgImage else { return nil }
        let side = 16
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        self.init(pixels: stride(from: 0, to: bytes.count, by: 4).map { i in (0..<3).map { Double(bytes[i + $0]) / 255 } })
    }

    /// Mittelt die Pixel des auffälligsten Farbtons statt des ganzen Bildes, sonst käme fast immer Grau heraus.
    init(pixels: [[Double]]) {
        var buckets = [Int: (weight: Double, sum: [Double])]()
        var peak = 0.0
        for p in pixels {
            let high = p.max()!, low = p.min()!, range = high - low
            let linear = p.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            peak = max(peak, Self.luminance(linear[0], linear[1], linear[2]))
            var hue = -1
            if range > 0.12 {
                let h = high == p[0] ? (p[1] - p[2]) / range : high == p[1] ? 2 + (p[2] - p[0]) / range : 4 + (p[0] - p[1]) / range
                hue = Int(((h + 6).truncatingRemainder(dividingBy: 6)) * 2)
            }
            let weight = 0.05 + range * high
            var bucket = buckets[hue] ?? (0, [0, 0, 0])
            bucket.weight += weight
            for i in 0..<3 { bucket.sum[i] += linear[i] * weight }
            buckets[hue] = bucket
        }
        let best = buckets.max { $0.value.weight < $1.value.weight }?.value ?? (weight: 1, sum: [0, 0, 0])
        (red, green, blue) = (best.sum[0] / best.weight, best.sum[1] / best.weight, best.sum[2] / best.weight)
        dim = peak > 0.11 ? pow(0.11 / peak, 1 / 2.2) : 1
    }

    /// Dunkel: Leuchtdichte höchstens 0,04, hell mindestens 0,80. Damit hält auch graue Nebenschrift dunkel 4,5:1.
    func fitted(dark: Bool) -> (r: Double, g: Double, b: Double) {
        let l = Self.luminance(red, green, blue)
        if dark {
            if l > 0.04 { return (red * 0.04 / l, green * 0.04 / l, blue * 0.04 / l) }
            let lift = max(0.012 - l, 0)
            return (red + lift, green + lift, blue + lift)
        }
        let t = l < 0.8 ? (0.8 - l) / (1 - l) : 0
        return (red + (1 - red) * t, green + (1 - green) * t, blue + (1 - blue) * t)
    }

    var color: Color {
        Color(uiColor: UIColor { traits in
            let c = fitted(dark: traits.userInterfaceStyle != .light)
            return UIColor(Color(.sRGBLinear, red: c.r, green: c.g, blue: c.b))
        })
    }
}

/// Seitenhintergrund: Das Cover leuchtet von oben herein.
struct Ambience: View {
    var cover: String?
    /// Album- und Interpretenseiten sind ganz eingefärbt, alle anderen nur oben.
    var full = false
    @State private var tone: Tone?
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground)
            if let tone {
                LinearGradient(colors: [tone.color, tone.color.opacity(full ? 0.55 : 0)], startPoint: .top, endPoint: full ? .bottom : .center)
                    .id(cover).transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .animation(still ? nil : .easeInOut(duration: 0.6), value: tone)
        .accessibilityHidden(true)
        .task(id: cover) {
            let new = await Covers.shared.tone(cover)
            if !Task.isCancelled { tone = new }
        }
    }
}

extension Font {
    /// Breite Schnitte der Systemschrift geben Überschriften ihren Charakter. Bedienelemente bleiben normal.
    static func display(_ style: TextStyle) -> Font { .system(style, weight: .bold).width(.expanded) }
}

/// Kopf von Album- und Interpretenseite: randloses Cover, das in die Seitenfarbe ausläuft.
struct Hero<Below: View>: View {
    var cover: String?
    var symbol = "music.note"
    var title: String
    @ViewBuilder var below: Below
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        VStack(spacing: 8) {
            if width == .regular {
                Cover(id: cover, large: true, symbol: symbol, radius: 20).frame(width: 340).shadow(radius: 24, y: 12).padding(.top, 110)
            } else {
                Cover(id: cover, large: true, symbol: symbol, radius: 0)
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0.55), .init(color: .clear, location: 0.88)], startPoint: .top, endPoint: .bottom))
                    // Zurück-Knopf und Statusleiste bleiben auch auf hellen Covern lesbar.
                    .overlay(alignment: .top) {
                        LinearGradient(colors: [Color(.systemBackground).opacity(0.65), .clear], startPoint: .top, endPoint: .bottom).frame(height: 150)
                    }
                    .padding(.bottom, -44)
            }
            Text(title).font(.display(.title)).multilineTextAlignment(.center).minimumScaleFactor(0.7)
                .padding(.horizontal).accessibilityAddTraits(.isHeader)
            below
        }
        .frame(maxWidth: .infinity)
    }
}

/// Lässt eine Seite unter die Navigationsleiste laufen und färbt sie nach dem Cover.
struct HeroPage: ViewModifier {
    var cover: String?
    var title: String
    @State private var depth = 0

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Int.self) { g in
                let y = g.contentOffset.y + g.contentInsets.top
                return y > 300 ? 2 : y > 30 ? 1 : 0
            } action: { _, new in depth = new }
            .ignoresSafeArea(.container, edges: .top)
            .background(Ambience(cover: cover, full: true))
            // Der Name steht groß auf der Seite und wandert erst beim Scrollen in die Leiste.
            .navigationTitle(depth == 2 ? title : "")
            .toolbarBackgroundVisibility(depth > 0 ? .visible : .hidden, for: .navigationBar)
            .tint(.primary)
    }
}

/// Kapselknopf. Die Schrift wird je nach Akzentfarbe schwarz oder weiß, damit der Kontrast stimmt.
struct Pill: ButtonStyle {
    var filled = true
    var wide = true
    func makeBody(configuration: Configuration) -> some View { Face(style: self, configuration: configuration) }

    private struct Face: View {
        var style: Pill
        var configuration: Configuration
        @AppStorage("accent") private var accent = 4
        @AppStorage("accentHex") private var hex = "#22C5A8"
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var still

        var body: some View {
            let color = Theme.color(accent, hex)
            configuration.label
                .font(.headline).lineLimit(1).minimumScaleFactor(0.75)
                .padding(.horizontal, style.wide ? 18 : 0)
                .frame(maxWidth: style.wide ? .infinity : nil, minHeight: 50).frame(minWidth: 50)
                .foregroundStyle(style.filled ? Theme.label(on: color) : .primary)
                .background(style.filled ? AnyShapeStyle(color) : AnyShapeStyle(Color.primary.opacity(0.12)), in: .capsule)
                .contentShape(.capsule)
                .opacity(enabled ? configuration.isPressed ? 0.75 : 1 : 0.4)
                .scaleEffect(configuration.isPressed && !still ? 0.96 : 1)
                .animation(.spring(duration: 0.25), value: configuration.isPressed)
        }
    }
}
