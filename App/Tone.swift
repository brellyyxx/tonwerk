import SwiftUI

/// Die prägende Farbe eines Covers, so eingestellt, dass Schrift darauf immer lesbar bleibt.
struct Tone: Equatable, Sendable {
    /// Linear, nicht sRGB: Nur so lässt sich die Leuchtdichte für den Kontrast direkt rechnen.
    private(set) var red, green, blue: Double
    /// Neun Farben aus dem Raster des Covers für den fließenden Player, linear und so dunkel, dass weiße Schrift trägt.
    private(set) var mesh: [[Double]] = []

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
        let linears = pixels.map { $0.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) } }
        for (p, linear) in zip(pixels, linears) {
            let high = p.max()!, low = p.min()!, range = high - low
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
        let side = Int(Double(pixels.count).squareRoot())
        guard side >= 3, side * side == pixels.count else { return }
        mesh = (0..<9).map { cell in
            let rows = (cell / 3 * side / 3)..<((cell / 3 + 1) * side / 3), columns = (cell % 3 * side / 3)..<((cell % 3 + 1) * side / 3)
            let hits = rows.flatMap { y in columns.map { linears[y * side + $0] } }
            let mean = (0..<3).map { i in hits.reduce(0) { $0 + $1[i] } / Double(hits.count) }
            let gray = Self.luminance(mean[0], mean[1], mean[2])
            // Mitteln macht flau, deshalb etwas mehr Sättigung.
            let vivid = mean.map { max(gray + ($0 - gray) * 1.35, 0) }, light = Self.luminance(vivid[0], vivid[1], vivid[2])
            return vivid.map { light > 0.1 ? $0 * 0.1 / light : $0 }
        }
    }

    /// Dunkel: Leuchtdichte höchstens 0,025, hell mindestens 0,80. Damit hält auch graue Nebenschrift dunkel 4,5:1.
    func fitted(dark: Bool) -> (r: Double, g: Double, b: Double) {
        let l = Self.luminance(red, green, blue)
        if dark {
            if l > 0.025 { return (red * 0.025 / l, green * 0.025 / l, blue * 0.025 / l) }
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

/// Album- und Interpretenseiten nehmen die Farbe ihres Covers an.
struct Ambience: View {
    var cover: String?
    @State private var tone: Tone?
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack {
            Color(.systemBackground)
            if let tone {
                tone.color.transition(.opacity)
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
    static func display(_ style: TextStyle) -> Font { .system(style, weight: .bold) }
}

/// Kopf von Album- und Interpretenseite: randloses Cover, das in die Seitenfarbe ausläuft.
struct Hero<Below: View>: View {
    var cover: String?
    var symbol = "music.note"
    var title: String
    @ViewBuilder var below: Below
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        VStack(spacing: 4) {
            if width == .regular {
                Cover(id: cover, large: true, symbol: symbol, radius: 20).frame(width: 340).shadow(radius: 24, y: 12).padding(.top, 110)
            } else {
                Cover(id: cover, large: true, symbol: symbol, radius: 0)
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0.55), .init(color: .clear, location: 0.88)], startPoint: .top, endPoint: .bottom))
                    // Zurück-Knopf und Statusleiste bleiben auch auf hellen Covern lesbar.
                    .overlay(alignment: .top) {
                        LinearGradient(colors: [Color(.systemBackground).opacity(0.65), .clear], startPoint: .top, endPoint: .bottom).frame(height: 150)
                    }
                    .padding(.bottom, -58)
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
    @State private var passed = false

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 300 } action: { _, new in passed = new }
            .ignoresSafeArea(.container, edges: .top)
            .background(Ambience(cover: cover))
            // Der Name steht groß auf der Seite und wandert erst beim Scrollen in die Leiste.
            .scrollContentBackground(.hidden)
            .navigationTitle(title)
            .toolbar { ToolbarItem(placement: .principal) { Text(title).font(.headline).lineLimit(1).opacity(passed ? 1 : 0).accessibilityHidden(!passed) } }
            .tint(.primary)
    }
}

/// Überschrift der Startseiten neben einem runden Knopf, wie sie iOS selbst nicht anbietet.
struct RootHeader<Trailing: View>: View {
    var title: String
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack { Text(title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader); Spacer(); trailing }
            .padding(.horizontal, 20).padding(.top, 8)
    }
}

extension View {
    /// Ohne Navigationsleiste braucht die Uhrzeit einen weichen Schutz vor durchlaufendem Inhalt.
    func rootPage() -> some View {
        toolbar(.hidden, for: .navigationBar).overlay(alignment: .top) {
            Color.clear.frame(height: 10)
                .background(LinearGradient(colors: [Color(.systemBackground).opacity(0.9), Color(.systemBackground).opacity(0.75), .clear], startPoint: .top, endPoint: .bottom), ignoresSafeAreaEdges: .top)
                .allowsHitTesting(false)
        }
    }
}

/// Kapselknopf. Die Schrift wird je nach Akzentfarbe schwarz oder weiß, damit der Kontrast stimmt.
struct Pill: ButtonStyle {
    var filled = true
    var wide = true
    /// Auf eingefärbten Seiten in Schwarzweiß statt in der Akzentfarbe.
    var plain = false
    func makeBody(configuration: Configuration) -> some View { Face(style: self, configuration: configuration) }

    private struct Face: View {
        var style: Pill
        var configuration: Configuration
        @AppStorage("accent") private var accent = 3
        @AppStorage("accentHex") private var hex = "#22C5A8"
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var still

        var body: some View {
            let color = Theme.color(accent, hex)
            configuration.label
                .font(.headline).lineLimit(1).minimumScaleFactor(0.6)
                .padding(.horizontal, style.wide ? 14 : 0)
                .frame(maxWidth: style.wide ? .infinity : nil, minHeight: 50).frame(minWidth: 50)
                .foregroundStyle(style.filled ? style.plain ? Color(.systemBackground) : Theme.label(on: color) : .primary)
                .background(style.filled ? AnyShapeStyle(style.plain ? Color.primary : color) : AnyShapeStyle(Color.primary.opacity(0.16)), in: .capsule)
                .contentShape(.capsule)
                .opacity(enabled ? configuration.isPressed ? 0.75 : 1 : 0.4)
                .scaleEffect(configuration.isPressed && !still ? 0.96 : 1)
                .animation(.spring(duration: 0.25), value: configuration.isPressed)
        }
    }
}
