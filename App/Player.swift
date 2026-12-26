import AVFoundation
import MediaPlayer
import SwiftUI

@MainActor @Observable
final class Player {
    static let shared = Player()

    struct Entry: Identifiable, Codable, Equatable { var id = UUID(); var song: Song }
    enum Repeat: String, Codable { case off, all, one }
    private struct Saved: Codable { var queue, original: [Entry]; var index: Int; var position: Double; var shuffled: Bool; var mode: Repeat }

    private(set) var queue: [Entry] = []
    private(set) var index = 0
    private(set) var isPlaying = false
    private(set) var isShuffled = false
    private(set) var repeatMode = Repeat.off
    private(set) var position = 0.0
    var sleepDate: Date?
    var sleepAtEnd = false
    var isExpanded = false
    /// Höhe des Mini-Players, damit Listen darunter weiterscrollen können.
    var barHeight = 0.0
    var autoMix = UserDefaults.standard.bool(forKey: "autoMix") {
        didSet { UserDefaults.standard.set(autoMix, forKey: "autoMix"); extendIfNeeded() }
    }

    /// Überblendung in Sekunden, 0 = aus (nahtloser Übergang).
    var crossfade = UserDefaults.standard.double(forKey: "crossfade") {
        didSet { UserDefaults.standard.set(crossfade, forKey: "crossfade"); prepareNext() }
    }

    /// Aufeinanderfolgende Albumtitel trotz Überblendung nahtlos spielen.
    var gaplessAlbums = UserDefaults.standard.bool(forKey: "gaplessAlbums") {
        didSet { UserDefaults.standard.set(gaplessAlbums, forKey: "gaplessAlbums"); prepareNext() }
    }

    var song: Song? { queue.indices.contains(index) ? queue[index].song : nil }
    var duration: Double {
        if let known = song?.duration, known > 0 { return Double(known) }
        let length = current?.duration.seconds ?? 0
        return length.isFinite ? length : 0
    }

    @ObservationIgnored private var av = AVQueuePlayer()
    /// Zweiter Player: hält beim Überblenden den nächsten, danach den ausklingenden Titel.
    @ObservationIgnored private var idle = AVQueuePlayer()
    @ObservationIgnored private var fade: Task<Void, Never>?
    @ObservationIgnored private var original: [Entry] = []
    @ObservationIgnored private var current: AVPlayerItem?
    @ObservationIgnored private var next: (item: AVPlayerItem, entry: Entry, transcoded: Bool, deck: AVQueuePlayer)?
    @ObservationIgnored private var isTranscoded = false
    @ObservationIgnored private var base = 0.0
    @ObservationIgnored private var scrobbled = false
    @ObservationIgnored private var forceTranscode: Set<String> = []
    @ObservationIgnored private var observers: [Any] = []

    private init() {
        for deck in [av, idle] {
            observers += [
                deck.observe(\.timeControlStatus) { [weak self] _, _ in Task { @MainActor in self?.stateChanged() } },
                deck.observe(\.currentItem?.status) { [weak self] deck, _ in
                    guard deck.currentItem?.status == .failed else { return }
                    Task { @MainActor in self?.itemFailed() }
                },
                deck.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self, weak deck] time in
                    MainActor.assumeIsolated { if let self, self.av === deck { self.tick(time) } }
                },
            ]
        }
        observers += [
            NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
                let item = note.object as? AVPlayerItem
                MainActor.assumeIsolated { self?.itemEnded(item) }
            },
            NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                guard UserDefaults.standard.bool(forKey: "resumeAfterCall"), type == AVAudioSession.InterruptionType.ended.rawValue,
                      AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume) else { return }
                MainActor.assumeIsolated { self?.play() }
            },
        ]
        setUpRemote()
        restore()
    }

    // MARK: Steuerung

    func play(_ songs: [Song], at start: Int = 0, shuffle: Bool = false) {
        guard songs.indices.contains(start) else { return }
        original = songs.map { Entry(song: $0) }
        queue = original
        isShuffled = shuffle
        if shuffle { queue.shuffle() }
        load(shuffle ? 0 : start, play: true)
    }

    func play() {
        guard song != nil else { return }
        if current == nil { return load(index, play: true, from: position) }
        activate()
        av.play()
    }
    func pause() {
        endFade()
        av.pause()
    }
    func toggle() { isPlaying ? pause() : play() }

    func skip() {
        if index + 1 < queue.count { load(index + 1, play: true) } else if repeatMode == .all { load(0, play: true) } else { pause() }
    }
    func back() {
        if position > 4 || index == 0 { seek(0) } else { load(index - 1, play: true) }
    }
    func jump(to entry: Entry) {
        if let i = queue.firstIndex(of: entry) { load(i, play: true) }
    }

    func seek(_ seconds: Double) {
        guard let song, !song.isRadio else { return }
        let target = min(max(seconds, 0), max(duration - 1, 0))
        // Umgewandelte Streams sind nicht spulbar, der Server startet sie ab der Zielstelle neu.
        if isTranscoded { return load(index, play: isPlaying, from: target) }
        endFade()
        position = target
        av.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.updateInfo() }
        }
    }

    func playNext(_ songs: [Song]) { insert(songs, at: index + 1) }
    func enqueue(_ songs: [Song]) { insert(songs, at: queue.count) }

    private func insert(_ songs: [Song], at place: Int) {
        guard !queue.isEmpty else { return play(songs) }
        let new = songs.map { Entry(song: $0) }
        let anchor = queue[place - 1].id
        queue.insert(contentsOf: new, at: place)
        original.insert(contentsOf: new, at: (original.firstIndex { $0.id == anchor } ?? original.count - 1) + 1)
        prepareNext()
        save()
    }

    /// Offsets beziehen sich auf die Liste hinter dem aktuellen Titel.
    func removeUpcoming(_ offsets: IndexSet) {
        let ids = Set(offsets.map { queue[index + 1 + $0].id })
        queue.removeAll { ids.contains($0.id) }
        original.removeAll { ids.contains($0.id) }
        prepareNext()
        save()
    }
    func moveUpcoming(_ from: IndexSet, _ to: Int) {
        var rest = Array(queue[(index + 1)...])
        rest.move(fromOffsets: from, toOffset: to)
        queue.replaceSubrange((index + 1)..., with: rest)
        prepareNext()
        save()
    }

    func toggleShuffle() {
        guard queue.indices.contains(index) else { return }
        isShuffled.toggle()
        let now = queue[index]
        if isShuffled {
            queue.replaceSubrange((index + 1)..., with: queue[(index + 1)...].shuffled())
        } else {
            queue = original
            index = queue.firstIndex { $0.id == now.id } ?? 0
        }
        prepareNext()
        save()
    }

    func cycleRepeat() {
        repeatMode = repeatMode == .off ? .all : repeatMode == .all ? .one : .off
        prepareNext()
        save()
    }

    func clear() {
        endFade(prepare: false)
        av.pause()
        av.removeAllItems()
        idle.removeAllItems()
        (queue, original, index, current, next, position) = ([], [], 0, nil, nil, 0)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        save()
    }

    // MARK: Laden

    private func source(_ song: Song) -> (url: (Double) -> URL, transcoded: Bool)? {
        if let file = Downloads.shared.localURL(song.id) { return ({ _ in file }, false) }
        if let radio = song.streamUrl { return URL(string: radio).map { url in ({ _ in url }, false) } }
        guard let api = Store.shared.api, !Store.shared.isOffline else { return nil }
        let key = Store.shared.isCellular ? "cellQuality" : "wifiQuality"
        let quality = Quality(rawValue: UserDefaults.standard.integer(forKey: key)) ?? .original
        let rate = quality.transcodeRate(for: song) ?? (forceTranscode.contains(song.id) ? 320 : nil)
        return ({ api.stream(song.id, rate: rate, offset: Int($0)) }, rate != nil)
    }

    private func load(_ i: Int, play: Bool, from start: Double = 0) {
        guard queue.indices.contains(i) else { return }
        endFade(prepare: false)
        av.pause()
        av.removeAllItems()
        idle.removeAllItems()
        next = nil
        index = i
        position = start
        guard let source = source(queue[i].song) else {
            current = nil
            Store.shared.error = "„\(queue[i].song.title)“ ist offline nicht verfügbar."
            return
        }
        isTranscoded = source.transcoded
        // timeOffset kennt nur ganze Sekunden.
        base = source.transcoded ? start.rounded(.down) : 0
        let item = AVPlayerItem(url: source.url(start))
        Equalizer.shared.attach(to: item)
        current = item
        av.insert(item, after: nil)
        if !source.transcoded, start > 0 { av.seek(to: CMTime(seconds: start, preferredTimescale: 600)) }
        songChanged()
        if play {
            activate()
            av.play()
        }
    }

    /// Lädt den nächsten Titel vor: im selben Player für nahtlosen Anschluss, im zweiten zum Überblenden.
    private func prepareNext() {
        // Während des Überblendens ist der zweite Player belegt, endFade() holt das nach.
        guard fade == nil else { return }
        if let next { next.deck.remove(next.item) }
        next = nil
        guard let current, let song, !song.isRadio else { return }
        let i = repeatMode == .one ? index : index + 1 < queue.count ? index + 1 : repeatMode == .all ? 0 : -1
        guard queue.indices.contains(i), let source = source(queue[i].song) else { return }
        let item = AVPlayerItem(url: source.url(0))
        // Titel, die kürzer als zwei Überblendungen sind, schließen normal an.
        let deck = crossfade > 0 && duration > crossfade * 2 && !(gaplessAlbums && follows(song, queue[i].song)) ? idle : av
        let anchor = deck === av ? current : nil
        guard deck.canInsert(item, after: anchor) else { return }
        Equalizer.shared.attach(to: item)
        deck.insert(item, after: anchor)
        next = (item, queue[i], source.transcoded, deck)
    }

    private func follows(_ a: Song, _ b: Song) -> Bool {
        guard let album = a.albumId, album == b.albumId, let first = a.track, let second = b.track else { return false }
        let (discA, discB) = (a.discNumber ?? 1, b.discNumber ?? 1)
        return discA == discB ? second == first + 1 : discB == discA + 1 && second == 1
    }

    /// Macht den vorgeladenen Titel zum aktuellen. Gibt false zurück, wenn es keinen gibt.
    private func advance() -> Bool {
        guard let up = next, let i = queue.firstIndex(where: { $0.id == up.entry.id }) else { return false }
        next = nil
        if up.deck === idle { swap(&av, &idle) }
        (index, current, isTranscoded, base, position) = (i, up.item, up.transcoded, 0, 0)
        return true
    }

    private func startFade() {
        submitScrobble()
        let old = av, from = av.volume
        guard advance() else { return }
        let new = av, to = gain, length = crossfade
        new.volume = 0
        new.play()
        let start = ContinuousClock.now
        fade = Task {
            while !Task.isCancelled {
                let t = min((ContinuousClock.now - start) / .seconds(length), 1)
                old.volume = from * Float(cos(t * .pi / 2))
                new.volume = to * Float(sin(t * .pi / 2))
                if t >= 1 { return endFade() }
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
        songChanged()
        // Der Titel kann schon beim Vorladen gescheitert sein.
        itemFailed()
    }

    private func endFade(prepare: Bool = true) {
        guard let fade else { return }
        fade.cancel()
        self.fade = nil
        idle.pause()
        idle.removeAllItems()
        av.volume = gain
        if prepare { prepareNext() }
    }

    func refreshEqualizer() {
        for item in av.items() + idle.items() { Equalizer.shared.attach(to: item) }
    }

    private func itemEnded(_ item: AVPlayerItem?) {
        guard let item, item === current else { return }
        submitScrobble()
        let stop = sleepAtEnd
        sleepAtEnd = false
        if stop { av.pause() }
        guard advance() else {
            // Ende der Warteschlange, oder der nächste Titel war nicht ladbar.
            av.pause()
            av.removeAllItems()
            current = nil
            position = 0
            return updateInfo()
        }
        // Nach einem Wechsel auf den zweiten Player muss dieser erst gestartet werden.
        if !stop { av.play() }
        songChanged()
        stateChanged()
    }

    private func itemFailed() {
        guard let song, let item = current, item.status == .failed else { return }
        if !isTranscoded, !song.isRadio, Downloads.shared.localURL(song.id) == nil, !Store.shared.isOffline,
           forceTranscode.insert(song.id).inserted {
            return load(index, play: true, from: position)
        }
        let reason = item.error?.localizedDescription ?? "Unbekannter Fehler"
        av.pause()
        av.removeAllItems()
        (current, next) = (nil, nil)
        Store.shared.error = "„\(song.title)“ kann nicht abgespielt werden. \(reason)"
    }

    private func songChanged() {
        scrobbled = false
        refreshVolume()
        prepareNext()
        extendIfNeeded()
        updateInfo()
        save()
        if let song, !song.isRadio, !Store.shared.isOffline, UserDefaults.standard.bool(forKey: "scrobble") {
            Task { try? await Store.shared.call("scrobble", [("id", song.id), ("submission", "false")]) }
        }
    }

    /// ReplayGain: AVPlayer kann nur absenken, positive Werte werden auf 1 begrenzt.
    private var gain: Float {
        let mode = UserDefaults.standard.integer(forKey: "gainMode"), values = song?.replayGain
        let db = mode == 0 ? 0 : (mode == 2 ? values?.albumGain : nil) ?? values?.trackGain ?? 0
        return Float(min(pow(10, db / 20), 1))
    }

    func refreshVolume() { if fade == nil { av.volume = gain } }

    private func extendIfNeeded() {
        guard autoMix, repeatMode == .off, index == queue.count - 1, let seed = song, !seed.isRadio else { return }
        let entry = queue[index].id
        Task {
            var found = (try? await Store.shared.call("getSimilarSongs2", [("id", seed.id), ("count", "25")]))?.similarSongs2?.song ?? []
            // Ohne Last.fm-Anbindung liefert der Server keine ähnlichen Titel.
            if found.isEmpty, let genre = seed.genre {
                found = (try? await Store.shared.call("getRandomSongs", [("size", "25"), ("genre", genre)]))?.randomSongs?.song ?? []
            }
            if found.isEmpty { found = (try? await Store.shared.randomSongs(25)) ?? [] }
            guard autoMix, index == queue.count - 1, queue.indices.contains(index), queue[index].id == entry else { return }
            let known = Set(queue.map(\.song.id))
            let fresh = found.filter { !known.contains($0.id) }
            if !fresh.isEmpty { enqueue(fresh) }
        }
    }

    // MARK: Zustand

    private func tick(_ time: CMTime) {
        if let sleepDate, sleepDate <= .now {
            self.sleepDate = nil
            pause()
        }
        guard isPlaying, time.isNumeric, av.currentItem === current else { return }
        position = base + time.seconds
        if !scrobbled, duration > 0, position >= min(duration / 2, 240) { submitScrobble() }
        if fade == nil, !sleepAtEnd, let next, next.deck === idle, position >= duration - crossfade { startFade() }
    }

    private func submitScrobble() {
        guard !scrobbled, let song, !song.isRadio else { return }
        scrobbled = true
        History.shared.record(song)
    }

    private func stateChanged() {
        isPlaying = av.timeControlStatus != .paused
        updateInfo()
        if !isPlaying {
            // Auch bei Pausen von außen (Anruf, Kopfhörer ab) darf der alte Titel nicht weiterklingen.
            if av.rate == 0 { endFade() }
            save()
        }
    }

    private func activate() {
        Preview.shared.stop()
        Self.openSession()
    }

    static func openSession() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch { Store.shared.error = error.localizedDescription }
    }

    func save() {
        Folder.save(Saved(queue: queue, original: original, index: index, position: position, shuffled: isShuffled, mode: repeatMode), "queue.json")
    }
    private func restore() {
        guard let s = Folder.load(Saved.self, "queue.json"), s.queue.indices.contains(s.index) else { return }
        (queue, original, index, position, isShuffled, repeatMode) = (s.queue, s.original, s.index, s.position, s.shuffled, s.mode)
    }

    // MARK: Sperrbildschirm

    private func setUpRemote() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in self?.play(); return .success }
        c.pauseCommand.addTarget { [weak self] _ in self?.pause(); return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in self?.toggle(); return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in self?.skip(); return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in self?.back(); return .success }
        c.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.seek(event.positionTime)
            return .success
        }
        c.skipForwardCommand.preferredIntervals = [15]
        c.skipBackwardCommand.preferredIntervals = [15]
        c.skipForwardCommand.addTarget { [weak self] _ in if let self { self.seek(self.position + 15) }; return .success }
        c.skipBackwardCommand.addTarget { [weak self] _ in if let self { self.seek(self.position - 15) }; return .success }
        configureRemote()
    }

    func configureRemote() {
        let c = MPRemoteCommandCenter.shared(), jump = UserDefaults.standard.bool(forKey: "skipButtons")
        c.skipForwardCommand.isEnabled = jump
        c.skipBackwardCommand.isEnabled = jump
        c.nextTrackCommand.isEnabled = !jump
        c.previousTrackCommand.isEnabled = !jump
    }

    private func updateInfo() {
        guard let song else { return }
        let center = MPNowPlayingInfoCenter.default()
        let isSame = center.nowPlayingInfo?[MPNowPlayingInfoPropertyExternalContentIdentifier] as? String == song.id
        var info: [String: Any] = [
            MPNowPlayingInfoPropertyExternalContentIdentifier: song.id,
            MPMediaItemPropertyTitle: song.title,
            MPMediaItemPropertyArtist: song.artist ?? "",
            MPMediaItemPropertyAlbumTitle: song.album ?? "",
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyIsLiveStream: song.isRadio,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        if isSame { info[MPMediaItemPropertyArtwork] = center.nowPlayingInfo?[MPMediaItemPropertyArtwork] }
        center.nowPlayingInfo = info
        guard info[MPMediaItemPropertyArtwork] == nil, let cover = song.coverArt else { return }
        Task {
            guard let image = await Covers.shared.image(cover, size: 600), self.song?.id == song.id else { return }
            center.nowPlayingInfo?[MPMediaItemPropertyArtwork] = Self.artwork(image)
        }
    }

    /// Das System ruft den Block auf einem Hintergrund-Thread auf, daher nonisolated.
    nonisolated private static func artwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
}
