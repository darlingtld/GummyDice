import AVFoundation
import GummyDiceEngine
import Foundation

/// Abstraction allowing seamless future swap from procedural synthesis to bundled `.caf` recordings.
protocol JellySoundProvider: Sendable {
    func makeBuffer(for kind: FeedbackEvent.Kind, materialKind: DiceMaterialKind, format: AVAudioFormat) -> AVAudioPCMBuffer?
}

/// Pure Swift 48kHz procedural synthesizer supporting gummy, wood, porcelain, glass, and metal banks.
struct ProceduralJellySoundProvider: JellySoundProvider {
    func makeBuffer(for kind: FeedbackEvent.Kind, materialKind: DiceMaterialKind, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        switch materialKind {
        case .wood:
            return makeWoodBuffer(for: kind, format: format)
        case .porcelain:
            return makePorcelainBuffer(for: kind, format: format)
        case .glass:
            return makeGlassBuffer(for: kind, format: format)
        case .metal:
            return makeMetalBuffer(for: kind, format: format)
        case .gummy:
            break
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

        case .rimHit:
            // Deeper cushioned tray-rim thump
            return renderTone(sampleRate: sr, duration: 0.105, format: format) { t, _ in
                let freq = 118.0 + 68.0 * (1.0 - exp(-t * 26.0))
                let env = exp(-t * 28.0) * min(1.0, t / 0.003)
                let body = sin(2 * .pi * freq * t) * 0.82 + sin(2 * .pi * 290.0 * t) * 0.18
                return Float(body * env * 0.64)
            }

        case .dieCollision:
            // Bouncy double-jelly squishy pop when two gummy dice collide
            return renderTone(sampleRate: sr, duration: 0.095, format: format) { t, _ in
                let freq = 265.0 + 205.0 * (1.0 - exp(-t * 48.0))
                let env = exp(-t * 34.0) * min(1.0, t / 0.002)
                return Float((sin(2 * .pi * freq * t) * 0.72 + sin(2 * .pi * freq * 1.5 * t) * 0.28) * env * 0.64)
            }

        case .coinFlutter:
            // Soft rapid gummy rim flutter tick
            return renderTone(sampleRate: sr, duration: 0.045, format: format) { t, _ in
                let env = exp(-t * 88.0) * min(1.0, t / 0.002)
                return Float(sin(2 * .pi * 460.0 * t) * env * 0.45)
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

        case .rimHit:
            // Deeper wooden tray-rim knock
            return renderTone(sampleRate: sr, duration: 0.088, format: format) { t, _ in
                let click = exp(-t * 280.0) * sin(2 * .pi * 1420.0 * t) * 0.28
                let m1 = exp(-t * 54.0) * sin(2 * .pi * 430.0 * t) * 0.72
                let m2 = exp(-t * 86.0) * sin(2 * .pi * 880.0 * t) * 0.32
                return Float((click + m1 + m2) * 0.62)
            }

        case .dieCollision:
            // Bright hardwood-on-hardwood clack
            return renderTone(sampleRate: sr, duration: 0.075, format: format) { t, _ in
                let click = exp(-t * 400.0) * sin(2 * .pi * 2450.0 * t) * 0.42
                let m1 = exp(-t * 78.0) * sin(2 * .pi * 890.0 * t) * 0.58
                let m2 = exp(-t * 112.0) * sin(2 * .pi * 1640.0 * t) * 0.34
                return Float((click + m1 + m2) * 0.62)
            }

        case .coinFlutter:
            return renderTone(sampleRate: sr, duration: 0.04, format: format) { t, _ in
                let m1 = exp(-t * 135.0) * sin(2 * .pi * 1240.0 * t) * 0.62
                let m2 = exp(-t * 190.0) * sin(2 * .pi * 2180.0 * t) * 0.28
                return Float((m1 + m2) * 0.48)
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

    private func makePorcelainBuffer(for kind: FeedbackEvent.Kind, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let sr = format.sampleRate
        switch kind {
        case .bounce:
            return renderTone(sampleRate: sr, duration: 0.09, format: format) { t, _ in
                let click = exp(-t * 380.0) * sin(2 * .pi * 3200.0 * t) * 0.35
                let m1 = exp(-t * 70.0) * sin(2 * .pi * 1850.0 * t) * 0.55
                let m2 = exp(-t * 95.0) * sin(2 * .pi * 2900.0 * t) * 0.30
                let m3 = exp(-t * 130.0) * sin(2 * .pi * 4400.0 * t) * 0.15
                return Float((click + m1 + m2 + m3) * 0.60)
            }
        case .rimHit:
            return renderTone(sampleRate: sr, duration: 0.09, format: format) { t, _ in
                let click = exp(-t * 340.0) * sin(2 * .pi * 2500.0 * t) * 0.30
                let m1 = exp(-t * 62.0) * sin(2 * .pi * 1320.0 * t) * 0.62
                let m2 = exp(-t * 95.0) * sin(2 * .pi * 2260.0 * t) * 0.28
                return Float((click + m1 + m2) * 0.60)
            }
        case .dieCollision:
            // Crisp mahjong tile-on-tile bone-china snap
            return renderTone(sampleRate: sr, duration: 0.085, format: format) { t, _ in
                let click = exp(-t * 460.0) * sin(2 * .pi * 4200.0 * t) * 0.42
                let m1 = exp(-t * 76.0) * sin(2 * .pi * 2380.0 * t) * 0.56
                let m2 = exp(-t * 105.0) * sin(2 * .pi * 3720.0 * t) * 0.32
                return Float((click + m1 + m2) * 0.64)
            }
        case .coinFlutter:
            return renderTone(sampleRate: sr, duration: 0.04, format: format) { t, _ in
                let m1 = exp(-t * 150.0) * sin(2 * .pi * 2750.0 * t) * 0.58
                let m2 = exp(-t * 210.0) * sin(2 * .pi * 4120.0 * t) * 0.30
                return Float((m1 + m2) * 0.46)
            }
        case .launch:
            return renderTone(sampleRate: sr, duration: 0.08, format: format) { t, _ in
                let m1 = exp(-t * 60.0) * sin(2 * .pi * 1600.0 * t) * 0.60
                let m2 = exp(-t * 90.0) * sin(2 * .pi * 2500.0 * t) * 0.30
                return Float((m1 + m2) * 0.60)
            }
        case .teeterTick:
            return renderTone(sampleRate: sr, duration: 0.05, format: format) { t, _ in
                Float(exp(-t * 160.0) * sin(2 * .pi * 2600.0 * t) * 0.45 * 0.60)
            }
        case .flipCrest:
            return renderTone(sampleRate: sr, duration: 0.12, format: format) { t, dur in
                let p = t / dur
                let freq = 900.0 + 500.0 * p
                return Float(sin(2 * .pi * freq * t) * sin(p * .pi) * 0.60)
            }
        case .settle:
            return renderTone(sampleRate: sr, duration: 0.14, format: format) { t, _ in
                let click = exp(-t * 380.0) * sin(2 * .pi * 3200.0 * t) * 0.35
                let m1 = exp(-t * 40.0) * sin(2 * .pi * 1500.0 * t) * 0.70
                let m2 = exp(-t * 60.0) * sin(2 * .pi * 2350.0 * t) * 0.35
                return Float((click + m1 + m2) * 0.60)
            }
        case .easterEgg6:
            return renderTone(sampleRate: sr, duration: 0.50, format: format) { t, _ in
                let notes: [(Double, Double)] = [(0.00, 783.99), (0.07, 880.00), (0.14, 1046.50), (0.21, 1174.66)]
                var s = 0.0
                for (start, freq) in notes where t >= start {
                    let lt = t - start
                    let env = exp(-lt * 9.0) * min(1.0, lt / 0.004)
                    s += (sin(2 * .pi * freq * lt) * 0.78 + sin(2 * .pi * freq * 2.76 * lt) * 0.22) * env
                }
                return Float(s * 0.60 * 0.55)
            }
        case .easterEgg1:
            return renderTone(sampleRate: sr, duration: 0.26, format: format) { t, _ in
                var s = exp(-t * 40.0) * sin(2 * .pi * 1318.5 * t) * 0.70
                if t >= 0.11 {
                    let lt = t - 0.11
                    s += exp(-lt * 40.0) * sin(2 * .pi * 1046.5 * lt) * 0.70
                }
                return Float(s * 0.60)
            }
        }
    }

    private func makeGlassBuffer(for kind: FeedbackEvent.Kind, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let sr = format.sampleRate
        switch kind {
        case .bounce:
            return renderTone(sampleRate: sr, duration: 0.16, format: format) { t, _ in
                let click = exp(-t * 500.0) * sin(2 * .pi * 7000.0 * t) * 0.20
                let m1 = exp(-t * 30.0) * sin(2 * .pi * 2800.0 * t) * 0.50
                let m2 = exp(-t * 45.0) * sin(2 * .pi * 4200.0 * t) * 0.30
                let m3 = exp(-t * 70.0) * sin(2 * .pi * 6100.0 * t) * 0.15
                return Float((click + m1 + m2 + m3) * 0.60)
            }
        case .rimHit:
            return renderTone(sampleRate: sr, duration: 0.14, format: format) { t, _ in
                let m1 = exp(-t * 36.0) * sin(2 * .pi * 2150.0 * t) * 0.58
                let m2 = exp(-t * 54.0) * sin(2 * .pi * 3420.0 * t) * 0.32
                return Float((m1 + m2) * 0.58)
            }
        case .dieCollision:
            // Sparkling high-harmonic crystal-on-crystal clink
            return renderTone(sampleRate: sr, duration: 0.18, format: format) { t, _ in
                let click = exp(-t * 560.0) * sin(2 * .pi * 7600.0 * t) * 0.28
                let m1 = exp(-t * 24.0) * sin(2 * .pi * 3360.0 * t) * 0.52
                let m2 = exp(-t * 36.0) * sin(2 * .pi * 5140.0 * t) * 0.32
                let m3 = exp(-t * 52.0) * sin(2 * .pi * 6980.0 * t) * 0.18
                return Float((click + m1 + m2 + m3) * 0.62)
            }
        case .coinFlutter:
            return renderTone(sampleRate: sr, duration: 0.05, format: format) { t, _ in
                let m1 = exp(-t * 115.0) * sin(2 * .pi * 4680.0 * t) * 0.52
                let m2 = exp(-t * 165.0) * sin(2 * .pi * 6450.0 * t) * 0.28
                return Float((m1 + m2) * 0.45)
            }
        case .launch:
            return renderTone(sampleRate: sr, duration: 0.10, format: format) { t, _ in
                let m1 = exp(-t * 40.0) * sin(2 * .pi * 2200.0 * t) * 0.60
                let m2 = exp(-t * 40.0) * sin(2 * .pi * 3300.0 * t) * 0.30
                return Float((m1 + m2) * 0.60)
            }
        case .teeterTick:
            return renderTone(sampleRate: sr, duration: 0.05, format: format) { t, _ in
                Float(exp(-t * 120.0) * sin(2 * .pi * 5200.0 * t) * 0.40 * 0.60)
            }
        case .flipCrest:
            return renderTone(sampleRate: sr, duration: 0.14, format: format) { t, dur in
                let p = t / dur
                let freq = 1800.0 + 800.0 * p
                return Float(sin(2 * .pi * freq * t) * sin(p * .pi) * 0.60)
            }
        case .settle:
            return renderTone(sampleRate: sr, duration: 0.30, format: format) { t, _ in
                let m1 = exp(-t * 14.0) * sin(2 * .pi * 2093.0 * t) * 0.60
                let m2 = exp(-t * 22.0) * sin(2 * .pi * 3136.0 * t) * 0.40
                return Float((m1 + m2) * 0.60)
            }
        case .easterEgg6:
            return renderTone(sampleRate: sr, duration: 0.60, format: format) { t, _ in
                let notes: [(Double, Double)] = [(0.00, 1046.50), (0.07, 1318.51), (0.14, 1567.98), (0.21, 2093.00)]
                var s = 0.0
                for (start, freq) in notes where t >= start {
                    let lt = t - start
                    let env = exp(-lt * 7.0) * min(1.0, lt / 0.004)
                    s += (sin(2 * .pi * freq * lt) * 0.78 + sin(2 * .pi * freq * 2.0 * lt) * 0.22) * env
                }
                return Float(s * 0.60 * 0.55)
            }
        case .easterEgg1:
            return renderTone(sampleRate: sr, duration: 0.30, format: format) { t, _ in
                var s = exp(-t * 20.0) * sin(2 * .pi * 1567.98 * t) * 0.70
                if t >= 0.12 {
                    let lt = t - 0.12
                    s += exp(-lt * 20.0) * sin(2 * .pi * 1174.66 * lt) * 0.70
                }
                return Float(s * 0.60)
            }
        }
    }

    private func makeMetalBuffer(for kind: FeedbackEvent.Kind, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let sr = format.sampleRate
        switch kind {
        case .bounce:
            return renderTone(sampleRate: sr, duration: 0.22, format: format) { t, _ in
                let click = exp(-t * 400.0) * sin(2 * .pi * 4500.0 * t) * 0.30
                let m1 = exp(-t * 18.0) * sin(2 * .pi * 1240.0 * t) * 0.50
                let m2 = exp(-t * 26.0) * sin(2 * .pi * 3410.0 * t) * 0.30
                let m3 = exp(-t * 40.0) * sin(2 * .pi * 5180.0 * t) * 0.18
                return Float((click + m1 + m2 + m3) * 0.60)
            }
        case .rimHit:
            return renderTone(sampleRate: sr, duration: 0.20, format: format) { t, _ in
                let click = exp(-t * 360.0) * sin(2 * .pi * 3400.0 * t) * 0.26
                let m1 = exp(-t * 22.0) * sin(2 * .pi * 920.0 * t) * 0.58
                let m2 = exp(-t * 34.0) * sin(2 * .pi * 2680.0 * t) * 0.30
                return Float((click + m1 + m2) * 0.62)
            }
        case .dieCollision:
            // Resonant brass-on-brass ringing clink
            return renderTone(sampleRate: sr, duration: 0.28, format: format) { t, _ in
                let click = exp(-t * 460.0) * sin(2 * .pi * 5400.0 * t) * 0.34
                let m1 = exp(-t * 14.0) * sin(2 * .pi * 1680.0 * t) * 0.52
                let m2 = exp(-t * 20.0) * sin(2 * .pi * 3920.0 * t) * 0.32
                let m3 = exp(-t * 32.0) * sin(2 * .pi * 6120.0 * t) * 0.18
                return Float((click + m1 + m2 + m3) * 0.62)
            }
        case .coinFlutter:
            // Iconic rapid metallic Euler's disk coin rim-tap
            return renderTone(sampleRate: sr, duration: 0.06, format: format) { t, _ in
                let m1 = exp(-t * 95.0) * sin(2 * .pi * 3840.0 * t) * 0.54
                let m2 = exp(-t * 140.0) * sin(2 * .pi * 6240.0 * t) * 0.30
                return Float((m1 + m2) * 0.48)
            }
        case .launch:
            return renderTone(sampleRate: sr, duration: 0.15, format: format) { t, _ in
                let m1 = exp(-t * 25.0) * sin(2 * .pi * 980.0 * t) * 0.60
                let m2 = exp(-t * 40.0) * sin(2 * .pi * 2700.0 * t) * 0.30
                return Float((m1 + m2) * 0.60)
            }
        case .teeterTick:
            return renderTone(sampleRate: sr, duration: 0.06, format: format) { t, _ in
                Float(exp(-t * 90.0) * sin(2 * .pi * 3100.0 * t) * 0.42 * 0.60)
            }
        case .flipCrest:
            return renderTone(sampleRate: sr, duration: 0.14, format: format) { t, dur in
                let p = t / dur
                let freq = 700.0 + 400.0 * p
                return Float(sin(2 * .pi * freq * t) * sin(p * .pi) * 0.60)
            }
        case .settle:
            return renderTone(sampleRate: sr, duration: 0.45, format: format) { t, _ in
                let m1 = exp(-t * 9.0) * sin(2 * .pi * 880.0 * t) * 0.60
                let m2 = exp(-t * 15.0) * sin(2 * .pi * 2420.0 * t) * 0.30
                let m3 = exp(-t * 25.0) * sin(2 * .pi * 4170.0 * t) * 0.15
                return Float((m1 + m2 + m3) * 0.60)
            }
        case .easterEgg6:
            return renderTone(sampleRate: sr, duration: 0.60, format: format) { t, _ in
                let notes: [(Double, Double)] = [(0.00, 1318.51), (0.08, 1975.53)]
                var s = 0.0
                for (start, freq) in notes where t >= start {
                    let lt = t - start
                    let env = exp(-lt * 6.0) * min(1.0, lt / 0.004)
                    s += (sin(2 * .pi * freq * lt) * 0.76 + sin(2 * .pi * freq * 2.4 * lt) * 0.24) * env
                }
                return Float(s * 0.60 * 0.65)
            }
        case .easterEgg1:
            return renderTone(sampleRate: sr, duration: 0.35, format: format) { t, _ in
                var s = exp(-t * 14.0) * sin(2 * .pi * 659.25 * t) * 0.70
                if t >= 0.12 {
                    let lt = t - 0.12
                    s += exp(-lt * 14.0) * sin(2 * .pi * 622.25 * lt) * 0.70
                }
                return Float(s * 0.60)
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
    private var buffers: [DiceMaterialKind: [FeedbackEvent.Kind: AVAudioPCMBuffer]] = [:]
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
            let allKinds: [FeedbackEvent.Kind] = [.launch, .bounce, .rimHit, .dieCollision, .coinFlutter, .teeterTick, .flipCrest, .settle, .easterEgg6, .easterEgg1]
            for material in DiceMaterialKind.allCases {
                var bank: [FeedbackEvent.Kind: AVAudioPCMBuffer] = [:]
                for kind in allKinds {
                    if let buf = provider.makeBuffer(for: kind, materialKind: material, format: format) {
                        bank[kind] = buf
                    }
                }
                buffers[material] = bank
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
        guard engine.isRunning,
              let buffer = buffers[materialKind]?[event.kind],
              !voices.isEmpty else { return }

        let voice = voices[nextVoiceIndex]
        nextVoiceIndex = (nextVoiceIndex + 1) % voices.count

        // Impulse-scaled pitch & volume variation + Euler's disk upward chirp + streak boost (Q10)
        var cents: Float = Float.random(in: -35...35)
        switch event.kind {
        case .bounce, .rimHit, .dieCollision:
            cents += (event.intensity - 0.5) * 150.0
        case .coinFlutter:
            cents += (1.0 - event.intensity) * 260.0
        default:
            break
        }
        if streakCount >= 3 && (event.kind == .settle || event.kind == .easterEgg6) {
            cents += Float(min(streakCount - 2, 4)) * 120.0
        }
        voice.pitch.pitch = cents
        voice.player.volume = max(0.20, min(1.0, 0.20 + event.intensity * 0.80))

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
