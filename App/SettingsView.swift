import SwiftUI

enum SettingsPage: String, CaseIterable {
    case server = "Server & Mediathek", audio = "Wiedergabe & Audio", look = "Darstellung", glass = "Liquid Glass"
    case lyrics = "Songtexte", scrobble = "Scrobbeln & Statistik", storage = "Downloads & Speicher", downtify = "Downtify"

    var detail: String {
        switch self {
        case .server: "Verbindung, Bibliothek und Scan"
        case .audio: "Qualität, Equalizer, Überblenden, Lautstärke"
        case .look: "Farben, Player, Startseite und Raster"
        case .glass: "Biegung, Unschärfe, Rand und Farbe"
        case .lyrics: "Schriftgröße und Online-Suche"
        case .scrobble: "Meldungen an den Server und dein Hörverlauf"
        case .storage: "Geladene Musik, Automatik und Cache"
        case .downtify: "Neue Musik auf deinen Server laden"
        }
    }
    var symbol: String {
        switch self {
        case .server: "server.rack"
        case .audio: "waveform"
        case .look: "paintbrush"
        case .glass: "drop"
        case .lyrics: "quote.bubble"
        case .scrobble: "chart.bar"
        case .storage: "arrow.down.circle"
        case .downtify: "square.and.arrow.down"
        }
    }
    @MainActor @ViewBuilder var view: some View {
        switch self {
        case .server: ServerSettings()
        case .audio: AudioSettings()
        case .look: LookSettings()
        case .glass: GlassSettings()
        case .lyrics: LyricsSettings()
        case .scrobble: ScrobbleSettings()
        case .storage: StorageSettings()
        case .downtify: DowntifySettings()
        }
    }
}

struct SettingsView: View {
    @AppStorage("accent") private var choice = 3
    @AppStorage("accentHex") private var hex = "#22C5A8"
    var body: some View {
        let accent = Theme.color(choice, hex)
        List {
            Section {
                ForEach(SettingsPage.allCases, id: \.self) { page in
                    NavigationLink(value: Route.settings(page)) {
                        HStack(spacing: 16) {
                            Image(systemName: page.symbol).font(.body.weight(.semibold)).foregroundStyle(Theme.label(on: accent))
                                .frame(width: 38, height: 38).background(accent, in: .rect(cornerRadius: 10)).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(page.rawValue).font(.headline)
                                Text(page.detail).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 7)
                    }
                }
            }
            Section { LabeledContent("Tonwerk", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") }
        }
        .navigationTitle("Einstellungen")
    }
}

private struct ServerSettings: View {
    @State private var store = Store.shared
    @State private var status = "…"
    @State private var folders: [MusicFolder] = []
    @State private var scan: String?
    @State private var confirm = false

    var body: some View {
        Form {
            Section("Verbindung") {
                LabeledContent("Adresse", value: store.api?.url.absoluteString ?? "")
                LabeledContent("Benutzer", value: store.api?.user ?? "")
                LabeledContent("Status", value: status)
                Toggle("Offline-Modus", isOn: $store.offlineMode)
            }
            Section {
                if folders.count > 1 {
                    Picker("Bibliothek", selection: $store.library) {
                        Text("Alle").tag(0)
                        ForEach(folders) { Text($0.name).tag($0.id) }
                    }
                }
                Button(scan ?? "Mediathek neu einlesen") { startScan() }.disabled(scan != nil || store.isOffline)
            } header: { Text("Mediathek") } footer: { Text("Sucht auf dem Server nach neuer Musik. Dafür braucht dein Benutzer Adminrechte.") }
            Section { Button("Abmelden", role: .destructive) { confirm = true } }
        }
        .task(id: store.isOffline) {
            guard !store.isOffline else { status = "Offline"; return }
            do {
                let start = ContinuousClock.now
                let p = try await store.call("ping")
                let ms = Int((ContinuousClock.now - start) / .milliseconds(1))
                status = "\((p.type ?? "Subsonic").capitalized) \(p.serverVersion?.split(separator: " ").first ?? "") · \(ms) ms"
            } catch { status = "Nicht erreichbar" }
            folders = (try? await store.call("getMusicFolders"))?.musicFolders?.musicFolder ?? []
        }
        .glassAlert("Abmelden?", isPresented: $confirm) {
            Button("Abmelden", role: .destructive) { store.logout() }
            Button("Abbrechen", role: .cancel) {}
        } message: { Text("Downloads, intelligente Playlists, Hörverlauf und Warteschlange werden von diesem Gerät gelöscht.") }
    }

    private func startScan() {
        scan = "Wird eingelesen …"
        store.perform {
            defer { scan = nil }
            var state = try await store.call("startScan").scanStatus
            while state?.scanning == true {
                scan = "Wird eingelesen … \(state?.count ?? 0) Titel"
                try await Task.sleep(for: .seconds(1))
                state = try await store.call("getScanStatus").scanStatus
            }
        }
    }
}

private struct QualityPicker: View {
    var title: String
    @AppStorage private var value: Int
    init(_ title: String, key: String, standard: Int = 0) {
        self.title = title
        _value = AppStorage(wrappedValue: standard, key)
    }
    var body: some View {
        Picker(title, selection: $value) { ForEach(Quality.allCases) { Text($0.label).tag($0.rawValue) } }
    }
}

private struct AudioSettings: View {
    @AppStorage("gainMode") private var gainMode = 0
    @AppStorage("resumeAfterCall") private var resume = true
    @AppStorage("skipButtons") private var skipButtons = false
    @State private var player = Player.shared
    @State private var eq = Equalizer.shared

    var body: some View {
        Form {
            Section {
                QualityPicker("Im WLAN", key: "wifiQuality")
                QualityPicker("Mobil", key: "cellQuality", standard: 192)
            } header: { Text("Streaming-Qualität") } footer: { Text("Gilt ab dem nächsten Titel. Formate, die iOS nicht abspielt (z. B. Opus), wandelt der Server in MP3 um.") }
            Section("Klang") {
                NavigationLink(value: Route.equalizer) { LabeledContent("Equalizer", value: eq.isOn ? eq.preset : "Aus") }
                Picker("Lautstärke angleichen", selection: $gainMode) { Text("Aus").tag(0); Text("Pro Titel").tag(1); Text("Pro Album").tag(2) }
                    .onChange(of: gainMode) { player.refreshVolume() }
            }
            Section {
                VStack(alignment: .leading) {
                    LabeledContent("Überblenden", value: player.crossfade == 0 ? "Aus" : "\(Int(player.crossfade)) s")
                    Slider(value: $player.crossfade, in: 0...12, step: 1) { Text("Überblenden") }
                        .accessibilityValue(player.crossfade == 0 ? "Aus" : "\(Int(player.crossfade)) Sekunden")
                }
                Toggle("Alben nicht überblenden", isOn: $player.gaplessAlbums).disabled(player.crossfade == 0)
            } header: { Text("Übergänge") } footer: { Text("Aufeinanderfolgende Titel eines Albums schließen dann direkt aneinander an.") }
            Section {
                Toggle(isOn: $player.autoMix) { Text("AutoMix"); Text("Spielt am Ende der Warteschlange ähnliche Titel weiter") }
                Toggle("Nach Anrufen fortsetzen", isOn: $resume)
                Picker("Tasten auf dem Sperrbildschirm", selection: $skipButtons) { Text("Titel wechseln").tag(false); Text("15 s springen").tag(true) }
                    .onChange(of: skipButtons) { player.configureRemote() }
            } header: { Text("Verhalten") }
        }
    }
}

private struct LookSettings: View {
    @AppStorage("appearance") private var appearance = 2
    @AppStorage("accent") private var accent = 3
    @AppStorage("accentHex") private var hex = "#22C5A8"
    @AppStorage("filledCover") private var filled = false
    @AppStorage("showStars") private var showStars = false
    @AppStorage("showBadge") private var showBadge = true
    @AppStorage("keepAwake") private var keepAwake = false
    @AppStorage("compactGrid") private var compact = false

    var body: some View {
        Form {
            Section("Design") {
                Picker("Darstellung", selection: $appearance) { Text("System").tag(0); Text("Hell").tag(1); Text("Dunkel").tag(2) }.pickerStyle(.segmented)
                HStack {
                    ForEach(Theme.accents.indices, id: \.self) { i in
                        Button { accent = i } label: {
                            Circle().fill(Theme.accents[i].color).frame(width: 30, height: 30)
                                .overlay { if accent == i { Image(systemName: "checkmark").font(.footnote.bold()).foregroundStyle(Theme.label(on: Theme.accents[i].color)) } }
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .accessibilityLabel(Theme.accents[i].name).accessibilityAddTraits(accent == i ? .isSelected : [])
                    }
                }
                .buttonStyle(.plain)
                ColorPicker("Eigene Akzentfarbe", selection: Binding { Color(hex: hex) } set: { hex = $0.hex; accent = -1 }, supportsOpacity: false)
            }
            Section("Player") {
                Picker("Cover", selection: $filled) { Text("Karte").tag(false); Text("Randlos").tag(true) }.pickerStyle(.segmented)
                Toggle("Sterne anzeigen", isOn: $showStars)
                Toggle("Audioformat anzeigen", isOn: $showBadge)
                Toggle("Bildschirm anlassen", isOn: $keepAwake)
            }
            Section("Mediathek") {
                Toggle("Kompaktes Albumraster", isOn: $compact)
                NavigationLink("Startseite anpassen", value: Route.homeEditor)
                NavigationLink("Mediathek anpassen", value: Route.libraryEditor)
            }
        }
    }
}

private struct GlassSettings: View {
    var body: some View {
        Form {
            Section("Glas") { ForEach([GlassLook.bend, .edge, .blur], id: \.self) { GlassRow(look: $0) } }
            Section("Farbe") { ForEach([GlassLook.saturation, .brightness, .tint], id: \.self) { GlassRow(look: $0) } }
            Section("Rand") { ForEach([GlassLook.rim, .glow, .shadow], id: \.self) { GlassRow(look: $0) } }
            Section {
                Button("Auf Standard zurücksetzen") {
                    for look in GlassLook.allCases { UserDefaults.standard.removeObject(forKey: look.key) }
                    GlassView.refresh()
                }
            } footer: { Text("Gilt sofort für alle Glasflächen. Wenig Tönung macht das Glas klarer, aber die Schrift schlechter lesbar.") }
        }
        .safeAreaInset(edge: .top, spacing: 0) { preview }
    }

    /// Bleibt oben stehen. Die Farben darunter lassen sich verschieben.
    private var preview: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                ForEach(0..<12, id: \.self) { i in
                    let color = Theme.accents[i % Theme.accents.count].color
                    RoundedRectangle(cornerRadius: 12).fill(color.gradient).frame(width: 116, height: 116)
                        .overlay { Circle().strokeBorder(.white, lineWidth: 9).padding(20) }
                        .overlay(alignment: .bottomLeading) { Text("Album \(i + 1)").font(.headline).foregroundStyle(.white).padding(8) }
                }
            }
            .padding(.horizontal, 20)
        }
        .scrollIndicators(.hidden).accessibilityHidden(true)
        .overlay {
            HStack(spacing: 8) {
                Label("Vorschau", systemImage: "music.note").font(.headline).frame(maxWidth: .infinity).frame(height: 58).glass(29)
                Image(systemName: "magnifyingglass").font(.title3.weight(.semibold)).frame(width: 58, height: 58).glass(29)
            }
            .padding(.horizontal, 36).allowsHitTesting(false).accessibilityHidden(true)
        }
        .padding(.vertical, 14).background(Color(.systemBackground))
    }
}

private struct GlassRow: View {
    var look: GlassLook
    @AppStorage private var value: Double
    init(look: GlassLook) {
        self.look = look
        _value = AppStorage(wrappedValue: look.standard, look.key)
    }
    var body: some View {
        let share = (value - look.range.lowerBound) / (look.range.upperBound - look.range.lowerBound)
        let text = share.formatted(.percent.precision(.fractionLength(0)))
        VStack(alignment: .leading) {
            LabeledContent(look.title, value: text)
            Slider(value: $value, in: look.range) { Text(look.title) }.accessibilityValue(text)
        }
        .onChange(of: value) { GlassView.refresh() }
    }
}

private struct LyricsSettings: View {
    @AppStorage("lyricsSize") private var size = 30.0
    @AppStorage("onlineLyrics") private var online = false
    var body: some View {
        Form {
            Section("Schriftgröße") {
                Text("So groß erscheint der Songtext").font(.system(size: size, weight: .heavy)).foregroundStyle(.tint)
                Slider(value: $size, in: 18...40, step: 2) { Text("Schriftgröße") } minimumValueLabel: { Text("A").font(.caption) } maximumValueLabel: { Text("A").font(.title2) }
            }
            Section { Toggle("Fehlende Texte online suchen", isOn: $online) } footer: {
                Text("Hat dein Server keinen Text, fragt die App bei lrclib.net nach. Dabei werden Titel, Interpret, Album und Länge übertragen.")
            }
        }
    }
}

private struct ScrobbleSettings: View {
    @AppStorage("scrobble") private var scrobble = true
    @State private var history = History.shared
    var body: some View {
        Form {
            Section {
                Toggle("Wiedergaben melden", isOn: $scrobble)
                if history.openReports > 0 { LabeledContent("Noch nicht gemeldet", value: "\(history.openReports)") }
            } footer: {
                Text("Dein Server zählt damit Wiedergaben und reicht sie an Last.fm oder ListenBrainz weiter, wenn du das in Navidrome verbunden hast. Offline gehörte Titel werden später nachgemeldet.")
            }
            Section { NavigationLink("Hörstatistik", value: Route.stats) } footer: { Text("Der Hörverlauf bleibt auf diesem Gerät.") }
        }
    }
}

private struct StorageSettings: View {
    @AppStorage("wifiOnly") private var wifiOnly = true
    @AppStorage("autoFavorites") private var autoFavorites = false
    @State private var downloads = Downloads.shared
    @State private var sizes: [Int64] = [0, 0, 0]
    @State private var confirm = false

    var body: some View {
        Form {
            Section("Herunterladen") {
                NavigationLink(value: Route.downloads) { LabeledContent("Geladene Musik", value: "\(downloads.songs.count) Titel") }
                QualityPicker("Qualität", key: "downloadQuality")
                Toggle("Nur im WLAN", isOn: $wifiOnly)
                Toggle(isOn: $autoFavorites) { Text("Favoriten automatisch laden"); Text("Lädt jeden Titel, den du als Favorit markierst") }
            }
            Section {
                LabeledContent("Musik", value: sizes[0].formatted(.byteCount(style: .file)))
                LabeledContent("Cover", value: sizes[1].formatted(.byteCount(style: .file)))
                LabeledContent("Bibliotheksdaten", value: sizes[2].formatted(.byteCount(style: .file)))
                Button("Cache leeren") {
                    Folder.empty(Folder.covers)
                    Folder.empty(Folder.responses)
                    Task { await measure() }
                }
                Button("Alle Downloads löschen", role: .destructive) { confirm = true }.disabled(downloads.songs.isEmpty)
            } header: { Text("Speicher") } footer: { Text("Der Cache enthält Cover und Listen, die auch offline angezeigt werden. Er füllt sich beim Stöbern neu.") }
        }
        .task(id: downloads.songs.count) { await measure() }
        .glassAlert("Alle Downloads löschen?", isPresented: $confirm) {
            Button("Löschen", role: .destructive) { downloads.removeAll() }
            Button("Abbrechen", role: .cancel) {}
        } message: { Text("Die Musik auf deinem Server bleibt erhalten.") }
    }

    private func measure() async {
        sizes = await Task.detached { [Folder.music, Folder.covers, Folder.responses].map(Folder.size) }.value
    }
}
