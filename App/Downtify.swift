import SwiftUI

enum DowntifyError: LocalizedError {
    case notDowntify, tooNew, pairingOnly, noPreview, http(Int, String?)
    var errorDescription: String? {
        switch self {
        case .notDowntify: "Unter dieser Adresse antwortet kein Downtify-Server. Sehr alte Versionen werden nicht unterstützt."
        case .tooNew: "Diese Downtify-Version ist neuer, als Tonwerk sie kennt."
        case .pairingOnly: "Auf diesem Server ist die Anmeldung mit Passwort ausgeschaltet."
        case .noPreview: "Dieser Titel lässt sich nicht vorhören."
        case .http(401, _): "Downtify lehnt die Anmeldung ab. Prüfe Benutzername und Passwort in den Einstellungen."
        case .http(429, _): "Zu viele Versuche. Warte kurz und probiere es noch einmal."
        case .http(507, _): "Dein Speicherplatz auf dem Downtify-Server ist aufgebraucht."
        case .http(400, "Invalid URL"): "Diesen Link kennt Downtify nicht."
        case .http(let code, let detail): detail ?? "Downtify antwortet mit HTTP \(code)."
        }
    }
}

/// Titel, wie Downtify ihn liefert. `raw` geht beim Herunterladen unverändert zurück.
struct DowntifySong: Identifiable {
    var id, title, artist: String
    var cover: URL?
    var duration: Int
    var raw: [String: Any]

    init?(_ value: Any) {
        guard let raw = value as? [String: Any], let title = raw["name"] as? String,
              let id = [raw["song_id"], raw["url"]].compactMap({ $0 as? String }).first(where: { !$0.isEmpty }) else { return nil }
        (self.raw, self.title, self.id) = (raw, title, id)
        artist = (raw["artists"] as? [String])?.joined(separator: ", ") ?? raw["artist"] as? String ?? ""
        cover = (raw["cover_url"] as? String).flatMap(URL.init)
        duration = (raw["duration"] as? NSNumber)?.intValue ?? 0
    }

    /// YouTube-Kennung, falls der Titel eine mitbringt.
    var video: String? {
        [raw["youtube_id"], raw["song_id"]].compactMap { $0 as? String }.first { $0.wholeMatch(of: /[A-Za-z0-9_-]{11}/) != nil }
    }
}

struct DowntifyJob: Identifiable {
    var song: DowntifySong
    var status, message: String
    var progress: Double
    var id: String { song.id }
    var isActive: Bool { status == "queued" || status == "downloading" }
    var state: String {
        switch status {
        case "queued": "Wartet"
        case "downloading": "Lädt … \(Int(progress * 100)) %"
        case "done": "Fertig"
        case "error": message.isEmpty ? "Fehlgeschlagen" : message
        default: status
        }
    }

    init?(_ value: Any) {
        guard let raw = value as? [String: Any], let song = raw["song"].flatMap(DowntifySong.init) else { return nil }
        self.song = song
        status = raw["status"] as? String ?? ""
        message = raw["message"] as? String ?? ""
        progress = min(max((raw["progress"] as? NSNumber)?.doubleValue ?? 0, 0), 100) / 100
    }
}

struct DowntifyFind {
    struct Release: Identifiable { var id, name, detail: String; var cover: URL? }
    var kind = "search", name = "", link = ""
    var songs: [DowntifySong] = []
    var releases: [Release] = []
}

@MainActor @Observable final class Downtify {
    static let shared = Downtify()

    struct Account: Codable { var url: URL; var user, token: String }
    private(set) var account: Account?
    private(set) var jobs: [DowntifyJob] = []
    /// Verbundene Apps dürfen bei Downtify nichts aus der Warteschlange löschen, daher wird nur hier ausgeblendet.
    private var hidden = Set(UserDefaults.standard.stringArray(forKey: "downtifyHidden") ?? []) {
        didSet { UserDefaults.standard.set(Array(hidden), forKey: "downtifyHidden") }
    }
    var visibleJobs: [DowntifyJob] { jobs.filter { $0.isActive || !hidden.contains($0.id) } }
    /// Titel, die der Server beim Einreihen schon hatte.
    private(set) var owned: Set<String> = []
    @ObservationIgnored private var follower: Task<Void, Never>?
    private static let service = "tonwerk.downtify"

    private init() { account = Keychain.load(Self.service).flatMap { try? JSONDecoder().decode(Account.self, from: $0) } }

    func connect(address: String, user: String, password: String) async throws {
        let url = try API.address(address)
        guard let info = try? await send("GET", "api/server/info", to: Account(url: url, user: "", token: "")) as? [String: Any],
              info["product"] as? String == "Downtify" else { throw DowntifyError.notDowntify }
        guard (info["api_version"] as? Int ?? 1) <= 1 else { throw DowntifyError.tooNew }
        var new = Account(url: url, user: "", token: "")
        if info["require_sign_in"] as? Bool != false {
            guard (info["capabilities"] as? [String: Any])?["password_sign_in"] as? Bool != false else { throw DowntifyError.pairingOnly }
            let login = try await send("POST", "api/auth/token", body: ["username": user, "password": password, "device_name": "Tonwerk", "platform": "ios"], to: new) as? [String: Any]
            guard let token = login?["token"] as? String else { throw DowntifyError.notDowntify }
            (new.user, new.token) = (user, token)
        }
        // Nur das Token wird behalten, nie das Passwort.
        _ = Keychain.save(try JSONEncoder().encode(new), Self.service)
        account = new
    }

    func disconnect() {
        follower?.cancel()
        Preview.shared.stop()
        hidden = []
        (follower, account, jobs, owned) = (nil, nil, [], [])
        _ = Keychain.save(nil, Self.service)
    }

    func version() async throws -> String { try await send("GET", "api/version") as? String ?? "" }

    nonisolated static func isLink(_ text: String) -> Bool { text.lowercased().hasPrefix("https://") || text.lowercased().hasPrefix("http://") }

    func find(_ text: String) async throws -> DowntifyFind {
        guard Self.isLink(text) else {
            let rows = try await send("GET", "api/songs/search", [("query", text)], timeout: 60) as? [Any] ?? []
            return DowntifyFind(songs: rows.compactMap(DowntifySong.init))
        }
        let hit = try await send("GET", "api/url/resolve", [("url", text)], timeout: 120) as? [String: Any] ?? [:]
        return DowntifyFind(
            kind: hit["kind"] as? String ?? "", name: hit["name"] as? String ?? "", link: text,
            songs: (hit["tracks"] as? [Any] ?? []).compactMap(DowntifySong.init),
            releases: (hit["albums"] as? [[String: Any]] ?? []).compactMap { a in
                guard let url = a["url"] as? String, !url.isEmpty, let name = a["name"] as? String else { return nil }
                let detail = [a["release_type"], a["year"]].compactMap { $0 as? String }.filter { !$0.isEmpty }.joined(separator: " · ")
                return .init(id: url, name: name, detail: detail, cover: (a["cover_url"] as? String).flatMap(URL.init))
            })
    }

    /// Reiht Titel ein. Was der Server schon hat, lädt er nicht noch einmal.
    func download(_ songs: [DowntifySong], playlist: DowntifyFind? = nil) async throws {
        var body: [String: Any] = ["songs": songs.map(\.raw), "skip_if_in_library": true, "generate_m3u": playlist != nil]
        if let playlist { (body["playlist_url"], body["playlist_name"]) = (playlist.link, playlist.name) }
        let answer = try await send("POST", "api/download/batch", body: body, timeout: 60) as? [String: Any]
        for row in answer?["already_in_library"] as? [[String: Any]] ?? [] {
            if let i = row["input_index"] as? Int, songs.indices.contains(i) { owned.insert(songs[i].id) }
        }
        hidden.subtract(songs.map(\.id))
        try await refresh()
        follow()
    }

    func hide(_ ids: [String]) { hidden = hidden.intersection(jobs.map(\.id)).union(ids) }

    func refresh() async throws { jobs = (try await send("GET", "api/queue") as? [Any] ?? []).compactMap(DowntifyJob.init) }

    /// Verfolgt die Warteschlange, bis nichts mehr läuft, und lässt danach die Mediathek einlesen.
    func follow() {
        guard follower == nil, account != nil else { return }
        follower = Task {
            var seen: Set<String> = [], failures = 0
            while !Task.isCancelled, failures < 5 {
                do { try await refresh(); failures = 0 } catch { failures += 1 }
                let active = jobs.filter(\.isActive).map(\.id)
                seen.formUnion(active)
                if active.isEmpty, failures == 0 { break }
                try? await Task.sleep(for: .seconds(2))
            }
            guard !Task.isCancelled else { return }
            follower = nil
            if UserDefaults.standard.object(forKey: "downtifyScan") as? Bool ?? true, jobs.contains(where: { $0.status == "done" && seen.contains($0.id) }) {
                // Ohne Adminrechte lehnt Navidrome ab und findet die Titel beim nächsten eigenen Durchlauf.
                _ = try? await Store.shared.call("startScan")
            }
        }
    }

    /// YouTube-Kennung des Titels, sonst der erste Suchtreffer mit passender Länge (so macht es auch Downtifys Webplayer).
    private func video(_ song: DowntifySong) async throws -> String {
        if let id = song.video { return id }
        let hits = try await find("\(song.artist.components(separatedBy: ", ")[0]) \(song.title)").songs
        guard let id = hits.first(where: { $0.video != nil && (song.duration == 0 || $0.duration == 0 || abs($0.duration - song.duration) <= 10) })?.video
        else { throw DowntifyError.noPreview }
        return id
    }

    /// Holt den ganzen Titel zum Vorhören als temporäre Datei. Der Server legt ihn dafür nur in seinen Zwischenspeicher.
    func stream(_ song: DowntifySong) async throws -> URL {
        let query = [("video_id", try await video(song)), ("duration", "\(song.duration)")]
        let (file, response) = try await URLSession.shared.download(for: try request("GET", "api/stream/file", query, timeout: 120))
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            defer { try? FileManager.default.removeItem(at: file) }
            throw DowntifyError.http(code, (try? JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])?["detail"] as? String)
        }
        // AVPlayer erkennt das Format an der Endung.
        let ending = response.mimeType == "audio/mp4" ? "m4a" : response.suggestedFilename.map { ($0 as NSString).pathExtension } ?? ""
        let target = URL.temporaryDirectory.appending(path: "preview-\(UUID().uuidString).\(ending.isEmpty ? "m4a" : ending)")
        try FileManager.default.moveItem(at: file, to: target)
        return target
    }

    /// 30-Sekunden-Ausschnitt, falls es einen gibt.
    func clip(_ song: DowntifySong) async -> URL? {
        var link = song.raw["preview_url"] as? String ?? ""
        if link.isEmpty {
            let query = [("artist", song.artist.components(separatedBy: ", ")[0]), ("title", song.title), ("duration", "\(song.duration)")]
            link = (try? await send("GET", "api/preview", query) as? [String: Any])?["preview_url"] as? String ?? ""
        }
        return link.isEmpty ? nil : URL(string: link)
    }

    private func send(_ method: String, _ path: String, _ query: [(String, String)] = [], body: [String: Any]? = nil,
                      timeout: TimeInterval = 20, to other: Account? = nil) async throws -> Any {
        let (data, response) = try await URLSession.shared.data(for: try request(method, path, query, body: body, timeout: timeout, to: other))
        let json = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw DowntifyError.http(code, (json as? [String: Any])?["detail"] as? String) }
        guard let json else { throw DowntifyError.notDowntify }
        return json
    }

    private func request(_ method: String, _ path: String, _ query: [(String, String)] = [], body: [String: Any]? = nil,
                         timeout: TimeInterval = 20, to other: Account? = nil) throws -> URLRequest {
        guard let target = other ?? account else { throw APIError.offline }
        var parts = URLComponents(url: target.url.appending(path: path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            parts.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        var request = URLRequest(url: parts.url!, timeoutInterval: timeout)
        request.httpMethod = method
        if !target.token.isEmpty { request.setValue("Bearer \(target.token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }
}

struct RemoteCover: View {
    var url: URL?
    var body: some View {
        AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color(.secondarySystemFill) }
            .frame(width: 44, height: 44).clipShape(.rect(cornerRadius: 6)).accessibilityHidden(true)
    }
}

private struct DowntifyRow: View {
    var song: DowntifySong
    var job: DowntifyJob?
    /// In der Warteschlange steht der Zustand als Text dabei.
    var queued = false
    @State private var preview = Preview.shared

    var body: some View {
        let mine = preview.song?.id == song.id
        HStack(spacing: 12) {
            Button { preview.toggle(song) } label: { info(mine) }
                .buttonStyle(.plain)
                .accessibilityLabel("Vorhören: \(song.title), \(queued ? state : song.artist)")
                .accessibilityAddTraits(mine ? [.isButton, .isSelected] : .isButton)
            DowntifyAction(song: song, job: job)
        }
    }

    private func info(_ mine: Bool) -> some View {
        HStack(spacing: 12) {
            RemoteCover(url: song.cover).overlay {
                ZStack {
                    RoundedRectangle(cornerRadius: 6).fill(.black.opacity(0.35))
                    if mine, preview.isLoading { ProgressView().tint(.white) } else {
                        Image(systemName: mine && preview.isPlaying ? "pause.fill" : "play.fill").font(.footnote).foregroundStyle(.white)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title).lineLimit(1).foregroundStyle(mine ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                Text(queued ? state : song.artist).font(.caption).lineLimit(queued ? 3 : 1).foregroundStyle(job?.status == "error" ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            }
            Spacer(minLength: 4)
            if !queued, song.duration > 0 { Text(time(Double(song.duration))).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
        }
        .contentShape(.rect)
    }

    private var state: String { job?.state ?? "" }
}

/// Ladeknopf mit Zustand.
struct DowntifyAction: View {
    var song: DowntifySong
    var job: DowntifyJob?
    @State private var downtify = Downtify.shared

    var body: some View { action.frame(width: 44, height: 44) }

    @ViewBuilder private var action: some View {
        if job?.isActive == true {
            ProgressView(value: job?.progress).progressViewStyle(.circular).accessibilityLabel(job?.state ?? "")
        } else if job?.status == "done" || downtify.owned.contains(song.id) {
            Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(.tint).accessibilityLabel("Auf dem Server")
        } else {
            Button { Store.shared.perform { try await downtify.download([song]) } } label: {
                Image(systemName: job?.status == "error" ? "arrow.clockwise.circle" : "arrow.down.circle").font(.title3).frame(width: 44, height: 44)
            }
            .buttonStyle(.borderless).accessibilityLabel(job?.status == "error" ? "Erneut laden: \(song.title)" : "Laden: \(song.title)")
        }
    }
}

struct DowntifyResults: View {
    var text: String
    @State private var downtify = Downtify.shared

    var body: some View {
        Loader {
            // Erst suchen, wenn das Tippen kurz ruht.
            if !Downtify.isLink(text) { try await Task.sleep(for: .milliseconds(600)) }
            return try await downtify.find(text)
        } content: { found in
            let jobs = Dictionary(downtify.jobs.map { ($0.id, $0) }) { a, _ in a }
            List {
                if !found.name.isEmpty {
                    Section {
                        Text(found.name).font(.display(.title3))
                        if found.songs.count > 1 {
                            Button("Alle \(found.songs.count) Titel laden", systemImage: "arrow.down.circle.fill") {
                                Store.shared.perform { try await downtify.download(found.songs, playlist: found.kind == "playlist" ? found : nil) }
                            }
                        }
                    }
                }
                if !found.songs.isEmpty { Section("Titel") { ForEach(found.songs.indices, id: \.self) { DowntifyRow(song: found.songs[$0], job: jobs[found.songs[$0].id]) } } }
                if !found.releases.isEmpty {
                    Section("Alben und Singles") {
                        ForEach(found.releases) { r in
                            NavigationLink(value: Route.downtify(r.id)) {
                                HStack(spacing: 12) {
                                    RemoteCover(url: r.cover)
                                    VStack(alignment: .leading, spacing: 2) { Text(r.name); Text(r.detail).font(.caption).foregroundStyle(.secondary) }.lineLimit(1)
                                }
                            }
                        }
                    }
                }
            }
            .overlay { if found.songs.isEmpty, found.releases.isEmpty { ContentUnavailableView("Nichts gefunden", systemImage: "magnifyingglass") } }
        }
        .id(text)
        .task { downtify.follow() }
    }
}

struct DowntifySearch: View {
    var query: String
    @State private var downtify = Downtify.shared

    var body: some View {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { queue } else { DowntifyResults(text: text) }
    }

    private var queue: some View {
        List {
            if !downtify.visibleJobs.isEmpty {
                Section {
                    ForEach(downtify.visibleJobs) { job in
                        DowntifyRow(song: job.song, job: job, queued: true)
                            .swipeActions { if !job.isActive { Button("Ausblenden") { downtify.hide([job.id]) } } }
                    }
                } header: { Text("Warteschlange") }
                if downtify.visibleJobs.contains(where: { $0.status == "done" }) {
                    Button("Fertige ausblenden") { downtify.hide(downtify.jobs.filter { $0.status == "done" }.map(\.id)) }
                }
            }
        }
        .overlay {
            if downtify.visibleJobs.isEmpty {
                ContentUnavailableView("Musik laden", systemImage: "square.and.arrow.down", description: Text("Suche einen Titel oder füge einen Link von Spotify, YouTube Music, Deezer oder SoundCloud ein. Tippe zum Vorhören auf den Titel oder rechts auf den Pfeil, um ihn auf deinen Server zu laden."))
            }
        }
        .refreshable { try? await downtify.refresh(); downtify.follow() }
        .task { downtify.follow() }
    }
}

struct DowntifySettings: View {
    @State private var downtify = Downtify.shared
    @AppStorage("downtifyScan") private var scan = true
    @State private var address = ""
    @State private var user = ""
    @State private var password = ""
    @State private var busy = false
    @State private var message: String?
    @State private var status = "…"

    var body: some View {
        Form {
            if let account = downtify.account {
                Section {
                    LabeledContent("Adresse", value: account.url.absoluteString)
                    if !account.user.isEmpty { LabeledContent("Benutzer", value: account.user) }
                    LabeledContent("Status", value: status)
                } header: { Text("Verbindung") } footer: { Text("Unter „Suche“ kannst du jetzt oben auf Downtify umschalten.") }
                Section { Toggle("Danach Mediathek einlesen", isOn: $scan) } footer: {
                    Text("Navidrome sucht dann gleich nach den neuen Titeln. Dafür braucht dein Navidrome-Benutzer Adminrechte, und Downtify muss in einen Ordner laden, den Navidrome einliest. Format und Qualität stellst du in Downtify ein.")
                }
                Section { Button("Verbindung trennen", role: .destructive) { downtify.disconnect() } }
            } else {
                Section {
                    TextField("http://192.168.1.10:8000", text: $address).keyboardType(.URL).textContentType(.URL).accessibilityIdentifier("downtifyAddress")
                    TextField("Benutzername", text: $user).textContentType(.username)
                    SecureField("Passwort", text: $password).textContentType(.password)
                } header: { Text("Dein Downtify-Server") } footer: {
                    Text("Sind auf deinem Server die Konten ausgeschaltet, lass Benutzername und Passwort leer.")
                }
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                if let message { Text(message).foregroundStyle(.red) }
                Button { connect() } label: { HStack { Text("Verbinden"); if busy { Spacer(); ProgressView() } } }
                    .disabled(busy || address.isEmpty)
            }
        }
        .task(id: downtify.account?.token) {
            guard downtify.account != nil else { return }
            do {
                // Die Version ist öffentlich, die Warteschlange prüft auch die Anmeldung.
                let version = try await downtify.version()
                try await downtify.refresh()
                status = "Verbunden · \(version)"
            } catch { if !Task.isCancelled { status = error.localizedDescription } }
        }
    }

    private func connect() {
        (busy, message) = (true, nil)
        Task {
            do {
                try await downtify.connect(address: address, user: user.trimmingCharacters(in: .whitespaces), password: password)
                password = ""
            } catch { message = error.localizedDescription }
            busy = false
        }
    }
}
