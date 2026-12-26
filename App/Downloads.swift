import Foundation

@MainActor @Observable
final class Downloads: NSObject, URLSessionDownloadDelegate {
    static let shared = Downloads()

    struct Record: Codable { var song: Song; var file: String }
    private struct State: Codable { var done: [String: Record] = [:]; var pending: [Song] = []; var failed: [Song] = [] }

    private var state = Folder.load(State.self, "downloads.json") ?? State()
    private(set) var progress: [String: Double] = [:]
    @ObservationIgnored private var running: Set<String> = []
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var session: URLSession!
    @ObservationIgnored var backgroundCompletion: (() -> Void)?

    var pending: [Song] { state.pending }
    var failed: [Song] { state.failed }
    var songs: [Song] {
        state.done.values.map(\.song).sorted {
            ($0.artist ?? "", $0.album ?? "", $0.discNumber ?? 1, $0.track ?? 0) < ($1.artist ?? "", $1.album ?? "", $1.discNumber ?? 1, $1.track ?? 0)
        }
    }

    private override init() {
        super.init()
        let config = URLSessionConfiguration.background(withIdentifier: "app.tonwerk.downloads")
        config.httpMaximumConnectionsPerHost = 4
        config.sessionSendsLaunchEvents = true
        session = URLSession(configuration: config, delegate: self, delegateQueue: .main)
        session.getAllTasks { tasks in
            let ids = tasks.compactMap(\.taskDescription)
            Task { @MainActor in
                self.running.formUnion(ids)
                self.ready = true
                self.fill()
            }
        }
    }

    func has(_ id: String) -> Bool { state.done[id] != nil }
    func isPending(_ id: String) -> Bool { progress[id] != nil || state.pending.contains { $0.id == id } }
    func localURL(_ id: String) -> URL? { state.done[id].map { Folder.music.appending(path: $0.file) } }

    func add(_ songs: [Song]) {
        var known = Set(state.pending.map(\.id))
        let new = songs.filter { !$0.isRadio && !has($0.id) && known.insert($0.id).inserted }
        let ids = Set(new.map(\.id))
        state.failed.removeAll { ids.contains($0.id) }
        state.pending += new
        save()
        fill()
    }

    func retryFailed() { add(state.failed) }

    func remove(_ ids: [String]) {
        for id in ids {
            if let url = localURL(id) { try? FileManager.default.removeItem(at: url) }
            state.done[id] = nil
        }
        save()
    }

    func cancelPending() {
        state.pending = []
        progress = [:]
        running = []
        save()
        session.getAllTasks { $0.forEach { $0.cancel() } }
    }

    func removeAll() {
        cancelPending()
        remove(Array(state.done.keys))
        state.failed = []
        save()
    }

    /// Hält höchstens 20 Aufträge gleichzeitig im System; sehr viele Aufträge bremsen Hintergrund-Sessions aus.
    func fill() {
        guard ready, let api = Store.shared.api, !Store.shared.offlineMode else { return }
        let quality = Quality(rawValue: UserDefaults.standard.integer(forKey: "downloadQuality")) ?? .original
        for song in state.pending where running.count < 20 && !running.contains(song.id) {
            var request = URLRequest(url: api.stream(song.id, rate: quality.transcodeRate(for: song)))
            request.allowsCellularAccess = !UserDefaults.standard.bool(forKey: "wifiOnly")
            let task = session.downloadTask(with: request)
            task.taskDescription = song.id
            running.insert(song.id)
            task.resume()
        }
    }

    // shortcut: schreibt den ganzen Index bei jeder Änderung, ab zehntausenden Songs auf SQLite umstellen
    private func save() { Folder.save(state, "downloads.json") }

    private func finish(_ id: String, file: String?) {
        running.remove(id)
        progress[id] = nil
        if let i = state.pending.firstIndex(where: { $0.id == id }) {
            let song = state.pending.remove(at: i)
            if let file { state.done[id] = Record(song: song, file: file) } else { state.failed.append(song) }
            save()
            if file != nil, let cover = song.coverArt { Task { _ = await Covers.shared.image(cover, size: 600) } }
        } else if let file {
            // Auftrag wurde inzwischen abgebrochen.
            try? FileManager.default.removeItem(at: Folder.music.appending(path: file))
        }
        fill()
    }

    // MARK: URLSession (Delegate-Queue ist main)

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        MainActor.assumeIsolated {
            guard let id = downloadTask.taskDescription, let response = downloadTask.response as? HTTPURLResponse else { return }
            let mime = response.mimeType ?? ""
            // Subsonic meldet Fehler als JSON/XML mit HTTP 200.
            guard response.statusCode == 200, !mime.contains("json"), !mime.contains("xml"), !mime.contains("html") else {
                return finish(id, file: nil)
            }
            let suffix = state.pending.first { $0.id == id }?.suffix?.lowercased() ?? "mp3"
            let ext = mime == "audio/mpeg" ? "mp3" : suffix.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
            let name = "\(fileKey(id)).\(ext)"
            let target = Folder.music.appending(path: name)
            try? FileManager.default.removeItem(at: target)
            do {
                try FileManager.default.moveItem(at: location, to: target)
                finish(id, file: name)
            } catch { finish(id, file: nil) }
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData: Int64,
                                totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        MainActor.assumeIsolated {
            guard let id = downloadTask.taskDescription, running.contains(id) else { return }
            progress[id] = totalBytesExpectedToWrite > 0 ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : 0
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        MainActor.assumeIsolated {
            guard let error, let id = task.taskDescription, (error as? URLError)?.code != .cancelled else { return }
            finish(id, file: nil)
        }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        MainActor.assumeIsolated {
            backgroundCompletion?()
            backgroundCompletion = nil
        }
    }
}
