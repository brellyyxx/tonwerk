import SwiftUI

struct SettingsView: View {
    @AppStorage("wifiQuality") private var wifi = 0
    @AppStorage("cellQuality") private var cell = 192
    @AppStorage("downloadQuality") private var download = 0
    @AppStorage("wifiOnly") private var wifiOnly = true
    @AppStorage("replayGain") private var replayGain = false
    @AppStorage("accent") private var accent = 0
    @AppStorage("appearance") private var appearance = 2
    @State private var player = Player.shared
    @State private var store = Store.shared
    @State private var confirm = false
    @State private var info = "…"

    var body: some View {
        Form {
            Section("Server") {
                LabeledContent("Adresse", value: store.api?.url.absoluteString ?? "")
                LabeledContent("Benutzer", value: store.api?.user ?? "")
                LabeledContent("Status", value: info)
                Button("Abmelden", role: .destructive) { confirm = true }
            }
            Section {
                quality("Streaming im WLAN", $wifi)
                quality("Streaming mobil", $cell)
                quality("Downloads", $download)
                Toggle("Nur im WLAN herunterladen", isOn: $wifiOnly)
            } header: { Text("Qualität") } footer: {
                Text("Formate, die iOS nicht abspielt (z. B. Opus), wandelt der Server in MP3 um. Änderungen gelten ab dem nächsten Titel.")
            }
            Section("Wiedergabe") {
                NavigationLink { EqualizerView() } label: { LabeledContent("Equalizer", value: Equalizer.shared.isOn ? Equalizer.shared.preset : "Aus") }
                VStack(alignment: .leading) {
                    LabeledContent("Überblenden", value: player.crossfade == 0 ? "Aus" : "\(Int(player.crossfade)) s")
                    Slider(value: $player.crossfade, in: 0...12, step: 1) { Text("Überblenden") }
                        .accessibilityValue(player.crossfade == 0 ? "Aus" : "\(Int(player.crossfade)) Sekunden")
                }
                Toggle("AutoMix am Ende der Warteschlange", isOn: $player.autoMix)
                Toggle("Lautstärke angleichen (ReplayGain)", isOn: $replayGain)
            }
            Section("Aussehen") {
                Picker("Darstellung", selection: $appearance) { Text("System").tag(0); Text("Hell").tag(1); Text("Dunkel").tag(2) }
                Picker("Akzentfarbe", selection: $accent) { ForEach(Theme.accents.indices, id: \.self) { Text(Theme.accents[$0].name) } }
            }
            Section { LabeledContent("Tonwerk", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") }
        }
        .navigationTitle("Einstellungen")
        .task(id: store.isOffline) {
            if store.isOffline { info = "Offline"; return }
            do {
                let p = try await store.call("ping")
                info = "\(p.type ?? "Subsonic") \(p.serverVersion ?? p.version ?? "")"
            } catch { info = "Nicht erreichbar" }
        }
        .alert("Abmelden?", isPresented: $confirm) {
            Button("Abmelden", role: .destructive) { store.logout() }
            Button("Abbrechen", role: .cancel) {}
        } message: { Text("Downloads, intelligente Playlists und die Warteschlange werden von diesem Gerät gelöscht.") }
    }

    private func quality(_ title: String, _ value: Binding<Int>) -> some View {
        Picker(title, selection: value) { ForEach(Quality.allCases) { Text($0.label).tag($0.rawValue) } }
    }
}
