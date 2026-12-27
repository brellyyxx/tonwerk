import SwiftUI

extension EnvironmentValues {
    /// Schließt den Dialog oder das Menü, in dem eine View liegt.
    @Entry var closeGlass: () -> Void = {}
}

/// Hängt Dialoge und Menüs direkt ins Fenster, damit sie auch über Leisten, Sheets und dem Player liegen.
@MainActor @Observable final class GlassPopup {
    private static weak var showing: GlassPopup?
    /// Solange etwas offen ist, zählt das Loslassen nach langem Drücken nicht als Tippen.
    static var isOpen: Bool { showing != nil }

    private(set) var shown = false
    /// Woraus das Menü wächst, in Fensterkoordinaten.
    private(set) var source = CGRect.zero
    @ObservationIgnored private var host: UIHostingController<AnyView>?

    func show(_ content: AnyView, from anchor: UIView, dark: Bool) {
        if let host { host.rootView = content; return }
        guard let window = anchor.window else { return }
        source = anchor.convert(anchor.bounds, to: window)
        let host = UIHostingController(rootView: content)
        host.overrideUserInterfaceStyle = dark ? .dark : .light
        host.view.backgroundColor = .clear
        host.view.frame = window.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.view.accessibilityViewIsModal = true
        window.addSubview(host.view)
        host.view.layoutIfNeeded()
        self.host = host
        Self.showing = self
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        UIAccessibility.post(notification: .screenChanged, argument: host.view)
        DispatchQueue.main.async { withAnimation(.spring(duration: 0.42, bounce: 0.28)) { self.shown = true } }
    }

    func close() {
        guard let host else { return }
        self.host = nil
        if Self.showing === self { Self.showing = nil }
        host.view.isUserInteractionEnabled = false
        withAnimation(.smooth(duration: 0.22)) { shown = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            host.view.removeFromSuperview()
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
    }
}

/// Unsichtbar hinter dem Auslöser: kennt dessen Platz im Fenster und hält den Inhalt aktuell. Verschwindet er, schließt sich die Box.
private struct GlassAnchor<Box: View>: UIViewRepresentable {
    var box: (GlassPopup) -> Box

    final class Anchor: UIView {
        var sync = {}
        override func didMoveToWindow() {
            super.didMoveToWindow()
            DispatchQueue.main.async { self.sync() }
        }
    }

    func makeCoordinator() -> GlassPopup { GlassPopup() }
    func makeUIView(context: Context) -> Anchor {
        let view = Anchor()
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ view: Anchor, context: Context) {
        let popup = context.coordinator, content = AnyView(box(popup)), dark = context.environment.colorScheme == .dark
        view.sync = { [weak view] in if let view, view.window != nil { popup.show(content, from: view, dark: dark) } }
        // Erst nach dem Layout steht der Rahmen des Auslösers fest.
        DispatchQueue.main.async { view.sync() }
    }
    static func dismantleUIView(_ view: Anchor, coordinator: GlassPopup) {
        view.sync = {}
        coordinator.close()
    }
}

extension View {
    /// Wie `alert`, aber als Glasbox in der Mitte.
    func glassAlert<Actions: View, Message: View>(_ title: String, isPresented: Binding<Bool>, @ViewBuilder actions: () -> Actions,
                                                  @ViewBuilder message: () -> Message = { EmptyView() }) -> some View {
        let actions = actions(), message = message()
        return background {
            if isPresented.wrappedValue {
                GlassAnchor { AlertBox(popup: $0, title: title, actions: actions, message: message, close: { isPresented.wrappedValue = false }) }
            }
        }
    }

    /// Glasbox, die aus dieser View herauswächst.
    func glassMenu<Content: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> Content) -> some View {
        background {
            if isPresented.wrappedValue {
                GlassAnchor { MenuBox(popup: $0, content: content(), close: { isPresented.wrappedValue = false }) }
            }
        }
    }
}

// MARK: Boxen

/// So hoch wie der Inhalt, scrollt erst, wenn der Platz nicht reicht.
private struct FitScroll<Content: View>: View {
    var limit: CGFloat
    @ViewBuilder var content: Content
    @State private var height: CGFloat = 0
    var body: some View {
        ScrollView { content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 } }
            .scrollBounceBehavior(.basedOnSize).scrollIndicators(.hidden)
            .frame(height: min(height, max(limit, 0)))
            .animation(.smooth(duration: 0.25), value: height)
    }
}

private struct AlertBox<Actions: View, Message: View>: View {
    var popup: GlassPopup
    var title: String
    var actions: Actions
    var message: Message
    var close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.opacity(popup.shown ? 0.4 : 0).ignoresSafeArea().accessibilityHidden(true)
                FitScroll(limit: geo.size.height - 40) {
                    VStack(alignment: .leading, spacing: 8) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                            message.font(.subheadline)
                        }
                        .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 8).padding(.bottom, 12)
                        actions.buttonStyle(DialogAction())
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.top, 22).padding(.bottom, 16)
                }
                .frame(width: min(geo.size.width - 40, 300))
                .clipShape(.rect(cornerRadius: 34)).glass(34, .panel)
                .accessibilityElement(children: .contain).accessibilityIdentifier("glassAlert")
                // Nur Größe: Mit Deckkraft verliert das Glas beim Einblenden sein Bild dahinter.
                .scaleEffect(popup.shown || still ? 1 : 0.01)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .environment(\.closeGlass, close).tint(Theme.current)
        .accessibilityAction(.escape, close)
    }
}

private struct MenuBox<Content: View>: View {
    var popup: GlassPopup
    var content: Content
    var close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        GeometryReader { geo in
            // Unter oder über dem Auslöser, je nachdem, wo mehr Platz ist.
            let area = geo.frame(in: .global), source = popup.source
            let below = source.midY < area.midY, left = source.midX < area.midX
            let corner = Alignment(horizontal: left ? .leading : .trailing, vertical: below ? .top : .bottom)
            let side = max(left ? source.minX - area.minX : area.maxX - source.maxX, 12)
            let gap = max(below ? source.maxY - area.minY : area.maxY - source.minY, 0) + 8
            ZStack(alignment: corner) {
                Color.black.opacity(popup.shown ? 0.35 : 0).ignoresSafeArea().onTapGesture(perform: close)
                    .accessibilityElement().accessibilityLabel("Menü schließen").accessibilityAddTraits(.isButton).accessibilityAction { close() }
                FitScroll(limit: area.height - gap - 8) {
                    VStack(alignment: .leading, spacing: 0) { content }.buttonStyle(MenuAction()).labelStyle(MenuLabel()).padding(.vertical, 10)
                }
                .frame(width: min(area.width - 2 * side, 270))
                .clipShape(.rect(cornerRadius: 28)).glass(28, .panel)
                .scaleEffect(popup.shown || still ? 1 : 0.01, anchor: UnitPoint(x: left ? 0.08 : 0.92, y: below ? 0 : 1))
                .padding(left ? .leading : .trailing, side).padding(below ? .top : .bottom, gap)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: corner)
        }
        .environment(\.closeGlass, close).tint(Theme.current)
        .accessibilityAction(.escape, close)
    }
}

// MARK: Knöpfe in den Boxen

/// Führt den Knopf aus und schließt die Box, wie bei `alert` und `Menu`.
private struct DialogAction: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Closing(configuration: configuration, style: Look()) }

    struct Look: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.font(.body.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 48)
                .background(.primary.opacity(configuration.isPressed ? 0.22 : 0.1), in: .capsule).contentShape(.capsule)
                .scaleEffect(configuration.isPressed ? 1.03 : 1).animation(.spring(duration: 0.3, bounce: 0.4), value: configuration.isPressed)
        }
    }
}

private struct MenuAction: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Closing(configuration: configuration, style: MenuRow()) }
}

private struct MenuRow: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.body.weight(.medium)).multilineTextAlignment(.leading)
            .padding(.horizontal, 18).padding(.vertical, 8).frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            .background(.primary.opacity(configuration.isPressed ? 0.12 : 0)).contentShape(.rect)
    }
}

private struct Closing<Style: ButtonStyle>: View {
    var configuration: PrimitiveButtonStyleConfiguration
    var style: Style
    @Environment(\.closeGlass) private var close
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button { configuration.trigger(); close() } label: { configuration.label }
            .buttonStyle(style)
            .foregroundStyle(configuration.role == .destructive ? AnyShapeStyle(.red) : AnyShapeStyle(.primary)).opacity(enabled ? 1 : 0.35)
    }
}

private struct MenuLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 14) { configuration.icon.frame(width: 26); configuration.title }
    }
}

/// Auswahl mit Haken.
struct GlassChoice: View {
    var title: String
    var on: Bool
    var action: () -> Void
    init(_ title: String, on: Bool, action: @escaping () -> Void) { (self.title, self.on, self.action) = (title, on, action) }
    var body: some View {
        Button(action: action) { Label { Text(title) } icon: { Image(systemName: "checkmark").opacity(on ? 1 : 0) } }
            .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Klappt in der Box auf, statt eine zweite zu öffnen.
struct GlassSubmenu<Content: View>: View {
    var title, symbol: String
    var content: Content
    @State private var open = false
    init(_ title: String, _ symbol: String, @ViewBuilder content: () -> Content) { (self.title, self.symbol, self.content) = (title, symbol, content()) }
    var body: some View {
        Button { withAnimation(.smooth(duration: 0.25)) { open.toggle() } } label: {
            HStack {
                Label(title, systemImage: symbol)
                Spacer()
                Image(systemName: "chevron.down").font(.footnote.bold()).foregroundStyle(.secondary).rotationEffect(.degrees(open ? 180 : 0)).accessibilityHidden(true)
            }
        }
        .buttonStyle(MenuRow()).accessibilityValue(open ? "geöffnet" : "geschlossen")
        if open { VStack(alignment: .leading, spacing: 0) { content }.padding(.leading, 40).transition(.opacity) }
    }
}

// MARK: Auslöser

/// Langes Drücken, das weder Scrollen noch den Knopf darunter blockiert.
struct Hold: UIGestureRecognizerRepresentable {
    var action: () -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let hold = UILongPressGestureRecognizer()
        hold.minimumPressDuration = 0.35
        hold.delegate = context.coordinator
        return hold
    }
    func handleUIGestureRecognizerAction(_ hold: UILongPressGestureRecognizer, context: Context) { if hold.state == .began { action() } }
}

/// Glasknopf, der sich wie Gummi ziehen lässt und zurückfedert. Wer ihn wegzieht, löst ihn nicht aus.
struct GlassButton<Label: View>: View {
    /// Aus in Listen, dort soll dieselbe Bewegung scrollen.
    var elastic: Bool
    var action: () -> Void
    var hold: (() -> Void)?
    var label: () -> Label

    @GestureState(resetTransaction: Transaction(animation: .spring(duration: 0.5, bounce: 0.5))) private var pull = CGSize.zero
    @State private var dragged = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var still

    init(elastic: Bool = true, action: @escaping () -> Void, hold: (() -> Void)? = nil, @ViewBuilder label: @escaping () -> Label) {
        (self.elastic, self.action, self.hold, self.label) = (elastic, action, hold, label)
    }

    var body: some View {
        if let hold { button.gesture(Hold(action: hold)).accessibilityAction(named: "Verlauf") { hold() } } else { button }
    }

    @ViewBuilder private var button: some View {
        let base = Button { if !GlassPopup.isOpen, !dragged { action() } } label: { label().foregroundStyle(enabled ? AnyShapeStyle(.foreground) : AnyShapeStyle(.tertiary)) }
            .buttonStyle(GlassPress(scale: elastic ? 1.14 : 1))
        if elastic {
            let x = Self.rubber(pull.width), y = Self.rubber(pull.height)
            base
                // In Zugrichtung länger, quer dazu schmaler.
                .scaleEffect(x: still ? 1 : 1 + (abs(x) - abs(y) / 2) / 110, y: still ? 1 : 1 + (abs(y) - abs(x) / 2) / 110)
                .offset(x: still ? 0 : x, y: still ? 0 : y)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .global)
                        .updating($pull) { drag, pull, _ in pull = drag.translation }
                        .onChanged { dragged = hypot($0.translation.width, $0.translation.height) > 25 }
                )
        } else { base }
    }

    /// Folgt erst direkt und wird dann immer zäher, höchstens 36 Punkte.
    private static func rubber(_ distance: CGFloat) -> CGFloat { 36 * distance / (abs(distance) + 70) }
}

struct GlassMenu<Content: View, Label: View>: View {
    var elastic: Bool
    /// Von außen steuerbar, wenn auch langes Drücken an anderer Stelle das Menü öffnet.
    var isOpen: Binding<Bool>?
    var content: () -> Content
    var label: () -> Label
    @State private var own = false

    init(elastic: Bool = true, isOpen: Binding<Bool>? = nil, @ViewBuilder content: @escaping () -> Content, @ViewBuilder label: @escaping () -> Label) {
        (self.elastic, self.isOpen, self.content, self.label) = (elastic, isOpen, content, label)
    }

    var body: some View {
        let open = isOpen ?? $own
        GlassButton(elastic: elastic, action: { open.wrappedValue = true }, label: label).glassMenu(isPresented: open, content: content)
    }
}

/// Auswahlliste für Formulare, wie `Picker`, nur mit Glasbox.
struct GlassPicker<Value: Hashable>: View {
    var title: String
    @Binding var selection: Value
    var options: [(value: Value, name: String)]
    /// Nur den gewählten Wert zeigen, für mehrere Auswahlen in einer Zeile.
    var compact: Bool
    @State private var open = false

    init(_ title: String, selection: Binding<Value>, options: [(value: Value, name: String)], compact: Bool = false) {
        self.title = title
        _selection = selection
        self.options = options
        self.compact = compact
    }

    var body: some View {
        let current = options.first { $0.value == selection }?.name ?? ""
        Button { open = true } label: {
            HStack {
                if !compact { Text(title); Spacer(minLength: 12) }
                HStack(spacing: 5) {
                    Text(current).multilineTextAlignment(.trailing)
                    Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold))
                }
                .foregroundStyle(compact ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .glassMenu(isPresented: $open) {
                    ForEach(options, id: \.value) { option in GlassChoice(option.name, on: option.value == selection) { selection = option.value } }
                }
            }
            .frame(minHeight: compact ? 36 : nil).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel(title).accessibilityValue(current)
    }
}

/// Tippen geht eine Seite zurück, Halten zeigt alle Seiten dahinter.
struct BackButton: View {
    @Binding var path: [Route]
    /// Name der ersten Seite des Tabs.
    var root: String
    @State private var open = false
    @State private var titles: [String] = []

    var body: some View {
        GlassButton { if !path.isEmpty { path.removeLast() } } hold: {
            titles = Self.pageTitles()
            open = true
        } label: { RoundIcon("Zurück", "chevron.backward") }
            .glassMenu(isPresented: $open) {
                ForEach((0..<path.count).reversed(), id: \.self) { i in
                    let title = i == 0 ? root : titles.indices.contains(i) && !titles[i].isEmpty ? titles[i] : "Seite \(i + 1)"
                    Button(title, systemImage: i == 0 ? "house" : "chevron.backward") { path = Array(path.prefix(i)) }
                }
            }
    }

    /// Die Titel kennt nur der Navigationsstapel, eine Route enthält oft bloß eine ID.
    private static func pageTitles() -> [String] {
        func stack(_ controller: UIViewController?) -> UINavigationController? {
            if let found = controller as? UINavigationController { return found }
            if let tabs = controller as? UITabBarController { return stack(tabs.selectedViewController) }
            for child in controller?.children ?? [] { if let found = stack(child) { return found } }
            return nil
        }
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        return stack(window?.rootViewController)?.viewControllers.map { $0.navigationItem.title ?? "" } ?? []
    }
}

/// Textfeld für Dialoge, gleich bereit zum Tippen.
struct GlassField: View {
    var title: String
    @Binding var text: String
    @FocusState private var focused: Bool
    var body: some View {
        TextField(title, text: $text).focused($focused)
            .padding(.horizontal, 18).frame(minHeight: 48).background(.primary.opacity(0.1), in: .capsule)
            .onAppear { focused = true }
    }
}
