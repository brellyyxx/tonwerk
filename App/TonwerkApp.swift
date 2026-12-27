import SwiftUI

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        Downloads.shared.backgroundCompletion = completionHandler
    }
}

enum Theme {
    static let accents: [(name: String, color: Color)] = [
        ("Türkis", Color(red: 0.13, green: 0.77, blue: 0.66)), ("Blau", .blue), ("Violett", .purple),
        ("Pink", .pink), ("Orange", .orange), ("Grün", .green),
    ]
    static func color(_ accent: Int, _ hex: String) -> Color { accents.indices.contains(accent) ? accents[accent].color : Color(hex: hex) }
    /// Für den Player, der seine eigene Tönung setzt.
    static var current: Color {
        let d = UserDefaults.standard
        return color(d.object(forKey: "accent") as? Int ?? 3, d.string(forKey: "accentHex") ?? "")
    }
    /// Weiß, solange es mindestens 3:1 erreicht, sonst Schwarz.
    static func label(on color: Color) -> Color {
        let c = color.resolve(in: EnvironmentValues())
        return Tone.luminance(Double(c.linearRed), Double(c.linearGreen), Double(c.linearBlue)) <= 0.3 ? .white : .black
    }
}

extension Color {
    init(hex: String) {
        let v = Int(hex.dropFirst(), radix: 16) ?? 0x22C5A8
        self.init(red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
    }
    var hex: String {
        let c = resolve(in: EnvironmentValues())
        let v = [c.red, c.green, c.blue].map { Int((min(max($0, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", v[0], v[1], v[2])
    }
}

@main
struct TonwerkApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @Environment(\.scenePhase) private var phase
    @AppStorage("accent") private var accent = 3
    @AppStorage("accentHex") private var hex = "#22C5A8"
    @AppStorage("appearance") private var appearance = 2
    @State private var store = Store.shared

    var body: some Scene {
        WindowGroup {
            Group {
                if store.api == nil { LoginView() } else { RootView() }
            }
            .tint(Theme.color(accent, hex))
            .preferredColorScheme(appearance == 0 ? nil : appearance == 1 ? .light : .dark)
        }
        .onChange(of: phase, initial: true) {
            if phase == .background { Player.shared.save() }
            Tilt.shared.run(phase == .active && !UIAccessibility.isReduceMotionEnabled)
        }
    }
}

struct ErrorAlert: ViewModifier {
    var active = true
    @State private var store = Store.shared
    func body(content: Content) -> some View {
        content.glassAlert("Das hat nicht geklappt", isPresented: Binding { active && store.error != nil } set: { if !$0 { store.error = nil } }) {
            Button("OK") {}
        } message: { Text(store.error ?? "") }
    }
}

struct LoginView: View {
    @State private var address = ""
    @State private var user = ""
    @State private var password = ""
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "waveform").font(.system(size: 52, weight: .bold)).foregroundStyle(.tint).accessibilityHidden(true)
                        Text("Tonwerk").font(.display(.largeTitle)).accessibilityAddTraits(.isHeader)
                        Text("Deine Musik von deinem Server").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity).padding(.top, 24)
                }
                .listRowBackground(Color.clear)
                Section {
                    TextField("https://musik.example.de", text: $address)
                        .keyboardType(.URL).textContentType(.URL)
                        .accessibilityIdentifier("address")
                    TextField("Benutzername", text: $user).textContentType(.username)
                    SecureField("Passwort", text: $password).textContentType(.password)
                } header: { Text("Dein Navidrome-Server") } footer: {
                    Text("Im Heimnetz ohne HTTPS gib http:// und den Port mit an, z. B. http://192.168.1.10:4533.")
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                if let message { Text(message).foregroundStyle(.red) }
                Button {
                    busy = true
                    message = nil
                    Task {
                        do { try await Store.shared.login(address: address, user: user, password: password) } catch { message = error.localizedDescription }
                        busy = false
                    }
                } label: {
                    HStack(spacing: 10) { Text("Verbinden"); if busy { ProgressView() } }
                }
                .buttonStyle(Pill()).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                .disabled(busy || address.isEmpty || user.isEmpty || password.isEmpty)
            }
        }
    }
}

struct RootView: View {
    @State private var store = Store.shared
    @State private var player = Player.shared
    @State private var tab = AppTab.home
    @State private var pops: [AppTab: Int] = [:]
    @Namespace private var space

    var body: some View {
        TabView(selection: $tab) {
            ForEach(AppTab.allCases, id: \.self) { item in
                Tab(item.rawValue, systemImage: item.symbol, value: item) {
                    Page(pops: pops[item, default: 0], active: tab == item, name: item.rawValue) {
                        switch item {
                        case .home: HomeView()
                        case .library: LibraryView()
                        case .settings: SettingsView()
                        case .search: SearchView()
                        }
                    }
                }
            }
        }
        .overlay(alignment: .bottom) {
            Color.clear.frame(height: player.barHeight + 30)
                .background(LinearGradient(colors: [.clear, Color(.systemBackground).opacity(0.35)], startPoint: .top, endPoint: .bottom), ignoresSafeAreaEdges: .bottom)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .bottom) {
            GlassBar(tab: $tab, space: space) { pops[tab, default: 0] += 1 }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { player.barHeight = $0 }
        }
        .fullScreenCover(isPresented: $player.isExpanded) { NowPlayingView().navigationTransition(.zoom(sourceID: "player", in: space)) }
        .sheet(item: Binding { player.isExpanded ? nil : store.addToPlaylist } set: { store.addToPlaylist = $0 }) { AddToPlaylistView(songs: $0.songs) }
        .modifier(ErrorAlert(active: !player.isExpanded))
    }
}

enum Route: Hashable {
    case album(String, from: String = ""), artist(String), playlist(Playlist), smart(UUID), genre(String)
    case albumList(String, String), allAlbums, artists, songs, favorites, genres, playlists, radios, downloads
    case downtify(String), settings(SettingsPage), equalizer, homeEditor, libraryEditor, stats
}

extension EnvironmentValues {
    /// Namensraum für das Aufziehen von Covern, je Tab einer.
    @Entry var zoom: Namespace.ID? = nil
}

/// Markiert ein Cover als Ausgangspunkt. Der Schlüssel enthält den Bereich, weil dasselbe Album mehrfach auf einer Seite stehen kann.
struct ZoomSource: ViewModifier {
    var id: String?
    var radius: CGFloat = 10
    @Environment(\.zoom) private var zoom
    func body(content: Content) -> some View {
        if let zoom, let id { content.matchedTransitionSource(id: id, in: zoom) { $0.clipShape(RoundedRectangle(cornerRadius: radius)) } } else { content }
    }
}

struct ZoomTarget: ViewModifier {
    var id: String?
    @Environment(\.zoom) private var zoom
    func body(content: Content) -> some View {
        if let zoom, let id { content.navigationTransition(.zoom(sourceID: id, in: zoom)) } else { content }
    }
}

struct Page<Content: View>: View {
    /// Zählt hoch, wenn der Stapel an den Anfang zurück soll.
    var pops: Int
    var active: Bool
    var name: String
    @ViewBuilder var content: Content
    @State private var path: [Route] = []
    @Namespace private var zoom
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        NavigationStack(path: $path) {
            content.modifier(BarSpace()).navigationDestination(for: Route.self) { route in
                Group { switch route {
                // Das Album wächst aus dem Cover heraus, auf das getippt wurde.
                case .album(let id, let from): AlbumView(id: id).modifier(ZoomTarget(id: from.isEmpty ? nil : from + id))
                case .artist(let id): ArtistView(id: id)
                case .playlist(let p): PlaylistView(playlist: p)
                case .smart(let id): SmartPlaylistView(id: id)
                case .genre(let name): GenreView(name: name)
                case .albumList(let type, let title): AlbumListView(type: type, title: title)
                case .allAlbums: AllAlbumsView()
                case .artists: ArtistsView()
                case .songs: SongsView()
                case .favorites: FavoritesView()
                case .genres: GenresView()
                case .playlists: PlaylistsView()
                case .radios: RadiosView()
                case .downloads: DownloadsView()
                case .downtify(let link): DowntifyResults(text: link).navigationTitle("Downtify").navigationBarTitleDisplayMode(.inline)
                case .settings(let page): page.view.navigationTitle(page.rawValue).navigationBarTitleDisplayMode(.inline)
                case .equalizer: EqualizerView()
                case .homeEditor: HomeEditor().navigationTitle("Startseite").navigationBarTitleDisplayMode(.inline)
                case .libraryEditor: LibraryEditor()
                case .stats: StatsView()
                } }
                .navigationBarBackButtonHidden()
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        BackButton(path: $path, root: name).tint(.primary)
                    }
                }
                .modifier(BarSpace())
            }
        }
        // Leisten bleiben einfarbig, die Akzentfarbe gehört dem Inhalt. BarSpace setzt sie dort wieder.
        .tint(.primary)
        .environment(\.zoom, zoom)
        .onChange(of: pops) { path = [] }
        // Kurzes Aufblenden beim Tabwechsel.
        .keyframeAnimator(initialValue: 1.0, trigger: active) { view, shown in
            view.opacity(still ? 1 : 0.4 + 0.6 * shown).scaleEffect(still ? 1 : 0.97 + 0.03 * shown)
        } keyframes: { _ in
            MoveKeyframe(0.0)
            CubicKeyframe(1.0, duration: 0.28)
        }
    }
}

/// Ein safeAreaInset am NavigationStack erreicht nur die erste Seite, deshalb hält jede Seite selbst Platz frei.
private struct BarSpace: ViewModifier {
    @State private var player = Player.shared
    @AppStorage("accent") private var accent = 3
    @AppStorage("accentHex") private var hex = "#22C5A8"
    func body(content: Content) -> some View {
        content.safeAreaPadding(.bottom, player.barHeight)
            // Die eigene Glasleiste ersetzt die des Systems.
            .toolbarVisibility(.hidden, for: .tabBar)
            .tint(Theme.color(accent, hex))
    }
}
