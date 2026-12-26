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
        return color(d.object(forKey: "accent") as? Int ?? 4, d.string(forKey: "accentHex") ?? "")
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
    @AppStorage("accent") private var accent = 4
    @AppStorage("accentHex") private var hex = "#22C5A8"
    @AppStorage("appearance") private var appearance = 2
    @State private var store = Store.shared

    init() {
        let bar = UINavigationBar.appearance()
        let large = UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: .systemFont(ofSize: 30, weight: .bold, width: .expanded), maximumPointSize: 44)
        bar.largeTitleTextAttributes = [.font: large]
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if store.api == nil { LoginView() } else { RootView() }
            }
            .tint(Theme.color(accent, hex))
            .preferredColorScheme(appearance == 0 ? nil : appearance == 1 ? .light : .dark)
        }
        .onChange(of: phase) { if phase == .background { Player.shared.save() } }
    }
}

struct ErrorAlert: ViewModifier {
    var active = true
    @State private var store = Store.shared
    func body(content: Content) -> some View {
        content.alert("Das hat nicht geklappt", isPresented: Binding { active && store.error != nil } set: { if !$0 { store.error = nil } }) {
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

    var body: some View {
        TabView {
            Tab("Start", systemImage: "house.fill") { Page { HomeView() } }
            Tab("Suche", systemImage: "magnifyingglass") { Page { SearchView() } }
            Tab("Mediathek", systemImage: "music.note.list") { Page { LibraryView() } }
            Tab("Einstellungen", systemImage: "gearshape.fill") { Page { SettingsView() } }
        }
        .fullScreenCover(isPresented: $player.isExpanded) { NowPlayingView() }
        .sheet(item: Binding { player.isExpanded ? nil : store.addToPlaylist } set: { store.addToPlaylist = $0 }) { AddToPlaylistView(songs: $0.songs) }
        .modifier(ErrorAlert(active: !player.isExpanded))
    }
}

enum Route: Hashable {
    case album(String), artist(String), playlist(Playlist), smart(UUID), genre(String)
    case albumList(String, String), allAlbums, artists, songs, favorites, genres, playlists, radios, downloads
    case downtify(String), settings(SettingsPage), equalizer, homeEditor, stats
}

/// Navigation mit Mini-Player über der Tab-Leiste.
struct Page<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        NavigationStack {
            content.modifier(BarSpace()).navigationDestination(for: Route.self) { route in
                Group { switch route {
                case .album(let id): AlbumView(id: id)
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
                case .stats: StatsView()
                } }
                .modifier(BarSpace())
            }
        }
        // Leisten bleiben einfarbig, die Akzentfarbe gehört dem Inhalt. BarSpace setzt sie dort wieder.
        .tint(.primary)
        .overlay(alignment: .bottom) {
            MiniPlayer().onGeometryChange(for: CGFloat.self) { $0.size.height } action: { Player.shared.barHeight = $0 }
        }
    }
}

/// Ein safeAreaInset am NavigationStack erreicht nur die erste Seite, deshalb hält jede Seite selbst Platz frei.
private struct BarSpace: ViewModifier {
    @State private var player = Player.shared
    @AppStorage("accent") private var accent = 4
    @AppStorage("accentHex") private var hex = "#22C5A8"
    func body(content: Content) -> some View {
        content.safeAreaPadding(.bottom, player.barHeight)
            .scrollContentBackground(.hidden)
            // Was gerade läuft, beleuchtet jede Seite, die kein eigenes Cover hat.
            .background(Ambience(cover: player.song?.coverArt))
            .tint(Theme.color(accent, hex))
    }
}

struct MiniPlayer: View {
    @State private var player = Player.shared
    @State private var preview = Preview.shared
    var body: some View {
        // Der Stapel bleibt auch leer bestehen und meldet dann die Höhe 0.
        VStack(spacing: 0) {
            if let song = preview.song { bar { PreviewBar(song: song) } } else if let song = player.song { bar { main(song) } }
        }
    }

    private func bar(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .padding(8)
            .background(.regularMaterial, in: .rect(cornerRadius: 20))
            .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5) }
            .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
    }

    private func main(_ song: Song) -> some View {
        HStack(spacing: 12) {
            Button { player.isExpanded = true } label: {
                HStack(spacing: 12) {
                    Cover(id: song.coverArt, symbol: song.isRadio ? "antenna.radiowaves.left.and.right" : "music.note", radius: 12).frame(width: 46)
                    VStack(alignment: .leading) {
                        Text(song.title).font(.subheadline.weight(.semibold))
                        Text(song.artist ?? "").font(.footnote).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .accessibilityIdentifier("miniPlayer")
            .accessibilityHint("Öffnet den Player")
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title3).frame(width: 44, height: 44)
            }
            .accessibilityLabel(player.isPlaying ? "Pause" : "Abspielen")
            Button { player.skip() } label: { Image(systemName: "forward.fill").frame(width: 44, height: 44).contentShape(.rect) }
                .accessibilityLabel("Nächster Titel")
        }
        .buttonStyle(.plain)
    }
}
