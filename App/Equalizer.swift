import AVFoundation
import MediaToolbox
import os
import SwiftUI

/// Rechnet zehn Peaking-Filter (RBJ-Biquads, je eine Oktave) auf Float-Samples.
final class EQProcessor {
    static let frequencies: [Double] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    private struct Band { var b0, b1, b2, a1, a2: Float }
    private var bands: [Band] = []
    private var memory: [Float] = []
    private var preamp: Float = 1
    private var sampleRate = 44100.0
    private var channels = 2
    fileprivate var version = -1
    fileprivate var isSupported = true

    func prepare(sampleRate: Double, channels: Int) {
        self.sampleRate = sampleRate
        self.channels = channels
        memory = Array(repeating: 0, count: channels * Self.frequencies.count * 2)
        version = -1
    }

    func set(gains: [Double]) {
        bands = zip(Self.frequencies, gains).map { frequency, gain in
            guard gain != 0, frequency < sampleRate * 0.45 else { return Band(b0: 1, b1: 0, b2: 0, a1: 0, a2: 0) }
            let a = pow(10, gain / 40), w = 2 * Double.pi * frequency / sampleRate, alpha = sin(w) / (2 * 1.414)
            let a0 = 1 + alpha / a
            return Band(b0: Float((1 + alpha * a) / a0), b1: Float(-2 * cos(w) / a0), b2: Float((1 - alpha * a) / a0),
                        a1: Float(-2 * cos(w) / a0), a2: Float((1 - alpha / a) / a0))
        }
        // Senkt den Gesamtpegel um die stärkste Anhebung, damit nichts übersteuert.
        preamp = Float(pow(10, -max(gains.max() ?? 0, 0) / 20))
    }

    func process(_ samples: UnsafeMutablePointer<Float>, frames: Int, stride: Int, channel: Int) {
        guard channel < channels else { return }
        memory.withUnsafeMutableBufferPointer { memory in
            bands.withUnsafeBufferPointer { bands in
                for frame in 0..<frames {
                    var x = samples[frame * stride] * preamp
                    for i in 0..<bands.count {
                        let band = bands[i], m = (channel * bands.count + i) * 2
                        let y = band.b0 * x + memory[m]
                        memory[m] = band.b1 * x - band.a1 * y + memory[m + 1]
                        memory[m + 1] = band.b2 * x - band.a2 * y
                        x = y
                    }
                    samples[frame * stride] = x
                }
            }
        }
    }
}

/// Von der Oberfläche geschrieben, vom Audio-Thread gelesen.
private struct EQState { var gains: [Double] = Array(repeating: 0, count: 10); var version = 0; var lastRun = 0.0 }
private let eqState = OSAllocatedUnfairLock(initialState: EQState())

private func makeTap() -> MTAudioProcessingTap? {
    var callbacks = MTAudioProcessingTapCallbacks(
        version: kMTAudioProcessingTapCallbacksVersion_0,
        clientInfo: Unmanaged.passRetained(EQProcessor()).toOpaque(),
        init: { _, info, storage in storage.pointee = info },
        finalize: { tap in Unmanaged<EQProcessor>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release() },
        prepare: { tap, _, format in
            let eq = Unmanaged<EQProcessor>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
            let f = format.pointee
            eq.isSupported = f.mFormatID == kAudioFormatLinearPCM && f.mFormatFlags & kAudioFormatFlagIsFloat != 0 && f.mBitsPerChannel == 32
            eq.prepare(sampleRate: f.mSampleRate, channels: Int(f.mChannelsPerFrame))
        },
        unprepare: nil,
        process: { tap, frames, _, buffers, framesOut, flagsOut in
            guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, nil, framesOut) == noErr else { return }
            let eq = Unmanaged<EQProcessor>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
            guard eq.isSupported else { return }
            // Der Audio-Thread darf nie warten: Ist die Sperre belegt, gelten kurz die alten Werte.
            let known = eq.version, now = CACurrentMediaTime()
            let change = eqState.withLockIfAvailable { state -> (Int, [Double])? in
                state.lastRun = now
                return state.version == known ? nil : (state.version, state.gains)
            }
            if let new = change ?? nil {
                eq.version = new.0
                eq.set(gains: new.1)
            }
            var channel = 0
            for buffer in UnsafeMutableAudioBufferListPointer(buffers) {
                let count = Int(buffer.mNumberChannels)
                if let data = buffer.mData?.assumingMemoryBound(to: Float.self) {
                    for i in 0..<count { eq.process(data + i, frames: Int(framesOut.pointee), stride: count, channel: channel + i) }
                }
                channel += count
            }
        })
    var tap: Unmanaged<MTAudioProcessingTap>?
    guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap) == noErr else {
        callbacks.clientInfo.map { Unmanaged<EQProcessor>.fromOpaque($0).release() }
        return nil
    }
    return tap?.takeRetainedValue()
}

@MainActor @Observable
final class Equalizer {
    static let shared = Equalizer()
    static let presets: [(name: String, gains: [Double])] = [
        ("Neutral", [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        ("Mehr Bass", [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]),
        ("Weniger Bass", [-6, -5, -4, -2, 0, 0, 0, 0, 0, 0]),
        ("Mehr Höhen", [0, 0, 0, 0, 0, 0, 2, 4, 5, 6]),
        ("Stimme", [-3, -2, -1, 1, 3, 4, 4, 2, 0, -1]),
        ("Rock", [4, 3, 2, 0, -1, -1, 1, 2, 3, 4]),
        ("Pop", [-1, 0, 2, 3, 3, 2, 0, 0, 1, 1]),
        ("Klassik", [3, 2, 1, 0, 0, 0, -1, 1, 2, 3]),
        ("Elektronisch", [5, 4, 1, 0, -2, 1, 0, 1, 4, 5]),
        ("Leise hören", [6, 4, 1, 0, 0, 0, 0, 1, 3, 4]),
    ]

    var isOn = UserDefaults.standard.bool(forKey: "eqOn") {
        didSet { UserDefaults.standard.set(isOn, forKey: "eqOn"); Player.shared.refreshEqualizer() }
    }
    var gains: [Double] { didSet { UserDefaults.standard.set(gains, forKey: "eqGains"); publish() } }
    var preset: String { Self.presets.first { $0.gains == gains }?.name ?? "Eigene" }
    /// Ob gerade wirklich Ton durch die Filter läuft.
    var isProcessing: Bool { isOn && CACurrentMediaTime() - eqState.withLock { $0.lastRun } < 1.5 }

    private init() {
        let saved = UserDefaults.standard.array(forKey: "eqGains") as? [Double] ?? []
        gains = saved.count == 10 ? saved : Self.presets[0].gains
        publish()
    }

    private func publish() {
        let gains = gains
        eqState.withLock { $0.gains = gains; $0.version += 1 }
    }

    func attach(to item: AVPlayerItem) {
        guard isOn else { item.audioMix = nil; return }
        guard item.audioMix == nil else { return }
        Task {
            guard let track = try? await item.asset.loadTracks(withMediaType: .audio).first, isOn, item.audioMix == nil, let tap = makeTap() else { return }
            let parameters = AVMutableAudioMixInputParameters(track: track)
            parameters.audioTapProcessor = tap
            let mix = AVMutableAudioMix()
            mix.inputParameters = [parameters]
            item.audioMix = mix
        }
    }
}

struct EqualizerView: View {
    @State private var eq = Equalizer.shared
    @State private var player = Player.shared

    var body: some View {
        Form {
            Section {
                Toggle("Equalizer", isOn: $eq.isOn)
                Picker("Voreinstellung", selection: Binding { eq.preset } set: { name in
                    if let p = Equalizer.presets.first(where: { $0.name == name }) { eq.gains = p.gains }
                }) {
                    ForEach(Equalizer.presets, id: \.name) { Text($0.name).tag($0.name) }
                    if eq.preset == "Eigene" { Text("Eigene").tag("Eigene") }
                }
            } footer: {
                if eq.isOn, player.isPlaying {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text(eq.isProcessing ? "Wirkt auf den laufenden Titel." : "Wirkt bei diesem Titel nicht.").accessibilityIdentifier("eqStatus")
                    }
                }
            }
            Section {
                HStack(spacing: 0) {
                    ForEach(eq.gains.indices, id: \.self) { i in Fader(hertz: Int(EQProcessor.frequencies[i]), gain: $eq.gains[i]) }
                }
                .padding(.vertical, 8)
            } footer: { Text("Bei Anhebungen sinkt die Gesamtlautstärke etwas, damit nichts verzerrt.") }
            .disabled(!eq.isOn)
        }
        .navigationTitle("Equalizer").navigationBarTitleDisplayMode(.inline)
    }
}

/// Senkrechter Regler wie am Mischpult.
private struct Fader: View {
    var hertz: Int
    @Binding var gain: Double
    @State private var start: Double?
    @Environment(\.isEnabled) private var enabled
    private let height = 220.0

    var body: some View {
        let level = gain.formatted(.number.sign(strategy: .always(includingZero: false)).precision(.fractionLength(0)))
        let name = hertz >= 1000 ? "\(hertz / 1000) kHz" : "\(hertz) Hz"
        VStack(spacing: 8) {
            Text(level).font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(gain == 0 ? .secondary : .primary)
            ZStack {
                Capsule().fill(.primary.opacity(0.12)).frame(width: 6)
                Capsule().fill(.tint).frame(width: 6, height: abs(gain) / 24 * height).offset(y: -gain / 48 * height)
                Capsule().fill(.white).frame(width: 28, height: 16).shadow(color: .black.opacity(0.4), radius: 3, y: 1).offset(y: -gain / 24 * height)
            }
            .frame(height: height + 16).frame(maxWidth: .infinity).contentShape(.rect)
            // Relativ zum Startwert: Antippen allein verstellt nichts.
            .highPriorityGesture(DragGesture(minimumDistance: 4).onChanged { g in
                let from = start ?? gain
                start = from
                gain = min(max((from - g.translation.height / height * 24).rounded(), -12), 12)
            }.onEnded { _ in start = nil })
            Text(hertz >= 1000 ? "\(hertz / 1000)k" : "\(hertz)").font(.caption2.weight(.medium)).foregroundStyle(.secondary)
        }
        .lineLimit(1).minimumScaleFactor(0.7).dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .opacity(enabled ? 1 : 0.4)
        .sensoryFeedback(.selection, trigger: gain)
        .accessibilityRepresentation { Slider(value: $gain, in: -12...12, step: 1) { Text(name) }.accessibilityValue("\(level) dB") }
    }
}
