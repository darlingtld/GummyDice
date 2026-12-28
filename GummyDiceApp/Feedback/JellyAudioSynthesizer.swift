import AVFoundation
import GummyDiceEngine
import Foundation

/// Abstraction allowing seamless future swap from procedural synthesis to bundled `.caf` recordings.
protocol JellySoundProvider: Sendable {
    func makeBuffer(for kind: FeedbackEvent.Kind, materialKind: DiceMaterialKind, format: AVAudioFormat) -> AVAudioPCMBuffer?
}

/// Pure Swift 48kHz procedural synthesizer supporting both soft gummy pops and crisp beechwood/marimba clacks.
struct ProceduralJellySoundProvider: JellySoundProvider {
    func makeBuffer(for kind: FeedbackEvent.Kind, materialKind: DiceMaterialKind, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        if materialKind == .wood {
            return makeWoodBuffer(for: kind, format: format)
        }
        let sr = format.sampleRate
        switch kind {
        case .launch:
            // Playful upward elastic boing/pop (180Hz -> 440Hz)
            return renderTone(sampleRate: sr, duration: 0.14, format: format) { t, dur in
                let p = t / dur
                let freq = 190.0 + 270.0 * pow(p, 0.65)
                let env = sin(min(1.0, p / 0.12) * .pi * 0.5) * exp(-p * 5.2)
                return Float((sin(2 * .pi * freq * t) * 0.75 + sin(2 * .pi * freq * 2.0 * t) * 0.25) * env * 0.55)
            }

        case .bounce:
            // Soft plump jelly thump + muted droplet harmonic
            return renderTone(sampleRate: sr, duration: 0.11, format: format) { t, dur in
                let p = t / dur
                let freq = 260.0 * exp(-p * 2.4) + 125.0
                let env = exp(-p * 8.0)
                let body = sin(2 * .pi * freq * t)
                let drop = sin(2 * .pi * (freq * 2.6) * t) * exp(-p * 12.0) * 0.35
                return Float((body + drop) * env * 0.62)
            }

        case .teeterTick:
            // Delicate soft droplet tick for edge teeter suspense
            return renderTone(sampleRate: sr, duration: 0.065, format: format) { t, dur in
                let p = t / dur
                let freq = 520.0 + 180.0 * p
                let env = exp(-p * 11.0)
                return Float(sin(2 * .pi * freq * t) * env * 0.38)
            }

        case .flipCrest:
            // Gentle rising swoosh-pop for 90° last-second flip
            return renderTone(sampleRate: sr, duration: 0.18, format: format) { t, dur in
                let p = t / dur
                let freq = 240.0 + 260.0 * sin(p * .pi * 0.5)
                let env = sin(p * .pi) * exp(-p * 2.2)
                return Float(sin(2 * .pi * freq * t) * env * 0.45)
            }

        case .settle:
            // Warm soft marimba-jelly landing plop
            return renderTone(sampleRate: sr, duration: 0.18, format: format) { t, dur in
                let p = t / dur
                let f1 = 220.0 + 95.0 * exp(-p * 9.0)
                let f2 = 440.0
                let env = exp(-p * 6.5)
                return Float((sin(2 * .pi * f1 * t) * 0.72 + sin(2 * .pi * f2 * t) * exp(-p * 10.0) * 0.28) * env * 0.68)
            }

        case .easterEgg6:
            // Sweet sparkling C6 - E6 - G6 arpeggio bell chime
            return renderTone(sampleRate: sr, duration: 0.42, format: format) { t, _ in
                let notes: [(start: Double, freq: Double)] = [
                    (0.00, 1046.50), // C6
                    (0.07, 1318.51), // E6
                    (0.14, 1567.98), // G6
                ]
                var sample = 0.0
                for n in notes where t >= n.start {
                    let lt = t - n.start
                    let env = exp(-lt * 10.5) * min(1.0, lt / 0.006)
                    sample += (sin(2 * .pi * n.freq * lt) * 0.75 + sin(2 * .pi * n.freq * 2.0 * lt) * 0.25) * env
                }
                return Float(sample * 0.36)
            }

        case .easterEgg1:
            // Cute playful downward womp-womp glissando
            return renderTone(sampleRate: sr, duration: 0.30, format: format) { t, dur in
                let p = t / dur
                let freq = 390.0 * exp(-p * 0.68)
                let env = sin(min(1.0, p / 0.08) * .pi * 0.5) * exp(-p * 3.8)
                let vibrato = 1.0 + 0.018 * sin(2 * .pi * 16.0 * t)
                return Float(sin(2 * .pi * freq * vibrato * t) * env * 0.48)
            }
        }
    }

    private func makeWoodBuffer(for kind: FeedbackEvent.Kind, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let sr = format.sampleRate
        switch kind {
        case .launch:
            // Crisp wooden finger-flick tap (warm hollow 580Hz + 920Hz modal knock)
            return renderTone(sampleRate: sr, duration: 0.085, format: format) { t, _ in
                let click = exp(-t * 240.0) * sin(2 * .pi * 1650.0 * t) * 0.35
                let m1 = exp(-t * 48.0) * sin(2 * .pi * 560.0 * t) * 0.65
                let m2 = exp(-t * 68.0) * sin(2 * .pi * 910.0 * t) * 0.32
                return Float((click + m1 + m2) * 0.62)
            }

        case .bounce:
            // Authentic solid beechwood die clack (3-mode wooden block resonance + transient impact click)
            return renderTone(sampleRate: sr, duration: 0.075, format: format) { t, _ in
                let click = exp(-t * 320.0) * sin(2 * .pi * 2100.0 * t) * 0.42
                let m1 = exp(-t * 58.0) * sin(2 * .pi * 640.0 * t) * 0.68
                let m2 = exp(-t * 82.0) * sin(2 * .pi * 1030.0 * t) * 0.36
                let m3 = exp(-t * 115.0) * sin(2 * .pi * 1510.0 * t) * 0.18
                return Float((click + m1 + m2 + m3) * 0.68)
            }

        case .teeterTick:
            // Delicate light wood edge tick
            return renderTone(sampleRate: sr, duration: 0.050, format: format) { t, _ in
                let m1 = exp(-t * 95.0) * sin(2 * .pi * 880.0 * t)
                let m2 = exp(-t * 140.0) * sin(2 * .pi * 1420.0 * t) * 0.45
                return Float((m1 + m2) * 0.44)
            }

        case .flipCrest:
            // Soft wooden roll-over brush & tok
            return renderTone(sampleRate: sr, duration: 0.11, format: format) { t, dur in
                let p = t / dur
                let freq = 420.0 + 180.0 * p
                let env = sin(p * .pi) * exp(-p * 3.5)
                return Float(sin(2 * .pi * freq * t) * env * 0.46)
            }

        case .settle:
            // Rich warm wooden tray flat clack
            return renderTone(sampleRate: sr, duration: 0.11, format: format) { t, _ in
                let click = exp(-t * 260.0) * sin(2 * .pi * 1750.0 * t) * 0.38
                let body1 = exp(-t * 44.0) * sin(2 * .pi * 490.0 * t) * 0.75
                let body2 = exp(-t * 65.0) * sin(2 * .pi * 790.0 * t) * 0.35
                return Float((click + body1 + body2) * 0.72)
            }

        case .easterEgg6:
            // Warm rosewood marimba C5 - E5 - G5 - C6 celebratory chord
            return renderTone(sampleRate: sr, duration: 0.44, format: format) { t, _ in
                let notes: [(start: Double, freq: Double)] = [
                    (0.00, 523.25),  // C5
                    (0.06, 659.25),  // E5
                    (0.12, 783.99),  // G5
                    (0.18, 1046.50), // C6
                ]
                var sample = 0.0
                for n in notes where t >= n.start {
                    let lt = t - n.start
                    let env = exp(-lt * 13.0) * min(1.0, lt / 0.004)
                    // Marimba fundamental + 4th harmonic overtone
                    sample += (sin(2 * .pi * n.freq * lt) * 0.82 + sin(2 * .pi * n.freq * 3.98 * lt) * exp(-lt * 35.0) * 0.22) * env
                }
                return Float(sample * 0.40)
            }

        case .easterEgg1:
            // Cute hollow wood-block double tok-tok (descending minor third)
            return renderTone(sampleRate: sr, duration: 0.24, format: format) { t, _ in
                var s = exp(-t * 52.0) * sin(2 * .pi * 440.0 * t) * 0.65
                if t >= 0.10 {
                    let lt = t - 0.10
                    s += exp(-lt * 46.0) * sin(2 * .pi * 369.99 * lt) * 0.65
                }
                return Float(s * 0.52)
            }
        }
    }

    private func renderTone(
        sampleRate: Double,
        duration: Double,
        format: AVAudioFormat,
        generator: (Double, Double) -> Float
    ) -> AVAudioPCMBuffer? {
        let frameCount = AVAudioFrameCount(max(1, Int(sampleRate * duration)))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let channel = buffer.floatChannelData?[0] else {
            return nil
        }
        buffer.frameLength = frameCount
        for i in 0..<Int(frameCount) {
            let t = Double(i) / sampleRate
            channel[i] = generator(t, duration)
        }
        return buffer
    }
}

/// Manages `.ambient` audio session and low-latency polyphonic playback with streak pitch elevation.
@MainActor
final class JellyAudioSynthesizer {
    private let provider: any JellySoundProvider
    private let engine = AVAudioEngine()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
    private var gummyBuffers: [FeedbackEvent.Kind: AVAudioPCMBuffer] = [:]
    private var woodBuffers: [FeedbackEvent.Kind: AVAudioPCMBuffer] = [:]
    private var voices: [(player: AVAudioPlayerNode, pitch: AVAudioUnitTimePitch)] = []
    private var nextVoiceIndex = 0
    private var isPrepared = false

    init(provider: any JellySoundProvider = ProceduralJellySoundProvider()) {
        self.provider = provider
    }

    func prepareIfNeeded() {
        configureAmbientSession()
        if !isPrepared {
            isPrepared = true
            let allKinds: [FeedbackEvent.Kind] = [.launch, .bounce, .teeterTick, .flipCrest, .settle, .easterEgg6, .easterEgg1]
            for kind in allKinds {
                if let gBuf = provider.makeBuffer(for: kind, materialKind: .gummy, format: format) {
                    gummyBuffers[kind] = gBuf
                }
                if let wBuf = provider.makeBuffer(for: kind, materialKind: .wood, format: format) {
                    woodBuffers[kind] = wBuf
                }
            }
            // 8-voice polyphonic pool so up to 3 dice clacking at once never cut each other off
            for _ in 0..<8 {
                let player = AVAudioPlayerNode()
                let pitch = AVAudioUnitTimePitch()
                engine.attach(player)
                engine.attach(pitch)
                engine.connect(player, to: pitch, format: format)
                engine.connect(pitch, to: engine.mainMixerNode, format: format)
                voices.append((player, pitch))
            }
        }
        if !engine.isRunning {
            try? engine.start()
        }
    }

    func play(event: FeedbackEvent, materialKind: DiceMaterialKind, streakCount: Int) {
        prepareIfNeeded()
        let bank = materialKind == .wood ? woodBuffers : gummyBuffers
        guard engine.isRunning, let buffer = bank[event.kind], !voices.isEmpty else { return }

        let voice = voices[nextVoiceIndex]
        nextVoiceIndex = (nextVoiceIndex + 1) % voices.count

        // Dynamic pitch variation: louder bounces pitch slightly higher; ×3+ streaks elevate chime pitch!
        var cents: Float = Float.random(in: -35...35)
        if event.kind == .bounce {
            cents += (event.intensity - 0.5) * 180.0
        }
        if streakCount >= 3 && (event.kind == .settle || event.kind == .easterEgg6) {
            cents += Float(min(streakCount - 2, 4)) * 120.0
        }
        voice.pitch.pitch = cents
        voice.player.volume = max(0.22, min(1.0, event.intensity))

        voice.player.stop()
        voice.player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
        voice.player.play()
    }

    private func configureAmbientSession() {
        let session = AVAudioSession.sharedInstance()
        // Respects hardware silent switch and mixes politely with background music/podcasts
        try? session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)
    }
}
