import AVFoundation
import SwiftUI

/// Hört Downtify-Treffer an, ohne sie zu laden. Die eigene Warteschlange bleibt dabei unberührt.
@MainActor @Observable final class Preview {
    static let shared = Preview()

    private(set) var song: DowntifySong?
    private(set) var isLoading = false
    private(set) var isPlaying = false
    /// Nur der 30-Sekunden-Ausschnitt, weil der ganze Titel nicht zu haben war.
    private(set) var isClip = false
    private(set) var position = 0.0
    private(set) var duration = 0.0
    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var ticks: Any?
    @ObservationIgnored private var end: NSObjectProtocol?
    @ObservationIgnored private var file: URL?

    func toggle(_ new: DowntifySong) {
        guard new.id == song?.id else { return start(new) }
        if isLoading { stop() } else if isPlaying { player?.pause(); isPlaying = false } else { resume() }
    }

    func seek(_ seconds: Double) {
        position = seconds
        player?.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func stop() {
        work?.cancel()
        player?.pause()
        if let ticks { player?.removeTimeObserver(ticks) }
        if let end { NotificationCenter.default.removeObserver(end) }
        if let file { try? FileManager.default.removeItem(at: file) }
        (work, player, ticks, end, file, song) = (nil, nil, nil, nil, nil, nil)
        (isLoading, isPlaying, isClip, position, duration) = (false, false, false, 0, 0)
    }

    private func start(_ new: DowntifySong) {
        stop()
        (song, isLoading, duration) = (new, true, Double(new.duration))
        work = Task {
            do {
                var source: URL
                do {
                    source = try await Downtify.shared.stream(new)
                    if Task.isCancelled { try? FileManager.default.removeItem(at: source); return }
                    file = source
                    guard try await AVURLAsset(url: source).load(.isPlayable) else { throw DowntifyError.noPreview }
                } catch {
                    // Zu lang, kein Treffer oder YouTube sperrt: dann wenigstens der Ausschnitt.
                    guard !Task.isCancelled, let clip = await Downtify.shared.clip(new), !Task.isCancelled else { throw error }
                    (source, isClip) = (clip, true)
                }
                try Task.checkCancellation()
                begin(AVPlayerItem(url: source))
            } catch {
                guard !Task.isCancelled else { return }
                stop()
                Store.shared.error = error.localizedDescription
            }
        }
    }

    private func begin(_ item: AVPlayerItem) {
        let player = AVPlayer(playerItem: item)
        self.player = player
        isLoading = false
        ticks = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 2), queue: .main) { [weak self, weak item] time in
            MainActor.assumeIsolated {
                guard let self, self.isPlaying, time.isNumeric else { return }
                self.position = time.seconds
                if let length = item?.duration.seconds, length.isFinite { self.duration = length }
            }
        }
        end = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
        resume()
    }

    private func resume() {
        Player.shared.pause()
        Player.openSession()
        player?.play()
        isPlaying = true
    }
}

/// Ersetzt den Mini-Player, solange vorgehört wird.
struct PreviewBar: View {
    var song: DowntifySong
    @State private var preview = Preview.shared
    @State private var downtify = Downtify.shared

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 8) {
                RemoteCover(url: song.cover)
                VStack(alignment: .leading) {
                    Text(song.title).font(.subheadline.weight(.semibold))
                    Text(status).font(.caption.monospacedDigit()).foregroundStyle(.secondary).accessibilityIdentifier("previewStatus")
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                DowntifyAction(song: song, job: downtify.jobs.first { $0.id == song.id })
                Button { preview.toggle(song) } label: {
                    Image(systemName: preview.isPlaying ? "pause.fill" : "play.fill").font(.title3).frame(width: 40, height: 44).contentShape(.rect)
                }
                .disabled(preview.isLoading).accessibilityLabel(preview.isPlaying ? "Vorhören anhalten" : "Weiter vorhören")
                Button { preview.stop() } label: { Image(systemName: "xmark").font(.subheadline.bold()).frame(width: 36, height: 44).contentShape(.rect) }
                    .accessibilityLabel("Vorhören beenden")
            }
            if !preview.isLoading {
                Slider(value: Binding { min(preview.position, max(preview.duration, 1)) } set: { preview.seek($0) }, in: 0...max(preview.duration, 1)) { Text("Position") }
                    .accessibilityValue(time(preview.position))
            }
        }
        .buttonStyle(.plain)
    }

    private var status: String {
        if preview.isLoading { return "Wird zum Vorhören geholt …" }
        return "\(preview.isClip ? "Ausschnitt" : "Vorhören") · \(time(preview.position)) / \(time(preview.duration))"
    }
}
