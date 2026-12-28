import CoreHaptics
import GummyDiceEngine
import UIKit

/// Dynamic Core Haptics controller mapping `RollPlan.events` to soft elastic jelly curves with auto-recovery.
@MainActor
final class GummyHapticsController {
    private var engine: CHHapticEngine?
    private var activePlayer: CHHapticPatternPlayer?
    let supportsHaptics: Bool
    private let fallbackImpact = UIImpactFeedbackGenerator(style: .soft)

    init() {
        self.supportsHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics
    }

    func prepare() {
        guard supportsHaptics else {
            fallbackImpact.prepare()
            return
        }
        if engine == nil {
            do {
                let eng = try CHHapticEngine()
                eng.isAutoShutdownEnabled = true
                eng.stoppedHandler = { [weak self] _ in
                    Task { @MainActor in
                        self?.activePlayer = nil
                    }
                }
                eng.resetHandler = { [weak self] in
                    Task { @MainActor in
                        try? self?.engine?.start()
                    }
                }
                self.engine = eng
            } catch {
                self.engine = nil
                return
            }
        }
        try? engine?.start()
    }

    func restartAfterForeground() {
        guard supportsHaptics else { return }
        prepare()
    }

    /// Plays a single crisp haptic pulse during long-press charge, scaling intensity & sharpness with progress (Q6/Q10).
    func playChargePulse(progress: Float) {
        let p = min(max(progress, 0), 1)
        let intensity = 0.22 + p * 0.62
        let sharpness = 0.28 + p * 0.56
        guard supportsHaptics else {
            fallbackImpact.impactOccurred(intensity: CGFloat(intensity))
            return
        }
        prepare()
        guard let engine else { return }
        let ev = transient(at: 0, intensity: intensity, sharpness: sharpness)
        if let pattern = try? CHHapticPattern(events: [ev], parameters: []),
           let player = try? engine.makePlayer(with: pattern) {
            try? player.start(atTime: CHHapticTimeImmediate)
        }
    }

    func stopAll() {
        try? activePlayer?.stop(atTime: CHHapticTimeImmediate)
        activePlayer = nil
    }

    func schedule(events: [FeedbackEvent], materialKind: DiceMaterialKind = .gummy) {
        stopAll()
        guard supportsHaptics else {
            fallbackImpact.impactOccurred(intensity: 0.55)
            return
        }
        prepare()
        guard let engine else { return }

        let p = Self.profile(for: materialKind)
        var hapticEvents: [CHHapticEvent] = []
        for ev in events {
            switch ev.kind {
            case .launch:
                hapticEvents.append(transient(at: ev.time, intensity: ev.intensity, sharpness: p.launch))
            case .bounce:
                hapticEvents.append(transient(at: ev.time, intensity: ev.intensity, sharpness: p.bounce))
            case .rimHit:
                hapticEvents.append(transient(at: ev.time, intensity: min(1.0, ev.intensity * 0.92), sharpness: max(0.18, p.bounce * 0.82)))
            case .dieCollision:
                hapticEvents.append(transient(at: ev.time, intensity: min(1.0, ev.intensity * 1.05), sharpness: min(1.0, p.bounce + 0.12)))
            case .coinFlutter:
                hapticEvents.append(transient(at: ev.time, intensity: ev.intensity * 0.72, sharpness: min(1.0, p.teeter + 0.10)))
            case .teeterTick:
                hapticEvents.append(transient(at: ev.time, intensity: ev.intensity, sharpness: p.teeter))
            case .flipCrest:
                hapticEvents.append(continuous(at: ev.time, duration: p.flipDuration, intensity: ev.intensity, sharpness: p.flipSharpness))
            case .settle:
                hapticEvents.append(transient(at: ev.time, intensity: ev.intensity, sharpness: p.settleSharpness))
                if materialKind == .gummy {
                    hapticEvents.append(continuous(at: ev.time + 0.02, duration: 0.12, intensity: ev.intensity * 0.42, sharpness: 0.15))
                } else if materialKind == .metal {
                    hapticEvents.append(continuous(at: ev.time + 0.015, duration: 0.18, intensity: ev.intensity * 0.30, sharpness: 0.60))
                }
            case .easterEgg6:
                // Two light celebratory sparkle taps
                hapticEvents.append(transient(at: ev.time, intensity: 0.55, sharpness: 0.65))
                hapticEvents.append(transient(at: ev.time + 0.09, intensity: 0.48, sharpness: 0.72))
            case .easterEgg1:
                // Two tiny pouty jelly shivers
                hapticEvents.append(transient(at: ev.time, intensity: 0.28, sharpness: 0.18))
                hapticEvents.append(transient(at: ev.time + 0.11, intensity: 0.22, sharpness: 0.16))
            }
        }

        do {
            let pattern = try CHHapticPattern(events: hapticEvents, parameters: [])
            let player = try engine.makePlayer(with: pattern)
            self.activePlayer = player
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            fallbackImpact.impactOccurred(intensity: 0.5)
        }
    }

    private struct HapticProfile {
        let launch: Float
        let bounce: Float
        let teeter: Float
        let flipDuration: Double
        let flipSharpness: Float
        let settleSharpness: Float
    }

    private static func profile(for materialKind: DiceMaterialKind) -> HapticProfile {
        switch materialKind {
        case .gummy:
            return HapticProfile(launch: 0.58, bounce: 0.28, teeter: 0.22, flipDuration: 0.14, flipSharpness: 0.20, settleSharpness: 0.30)
        case .wood:
            return HapticProfile(launch: 0.76, bounce: 0.78, teeter: 0.68, flipDuration: 0.09, flipSharpness: 0.48, settleSharpness: 0.80)
        case .porcelain:
            return HapticProfile(launch: 0.82, bounce: 0.88, teeter: 0.80, flipDuration: 0.07, flipSharpness: 0.55, settleSharpness: 0.90)
        case .glass:
            return HapticProfile(launch: 0.85, bounce: 0.92, teeter: 0.86, flipDuration: 0.06, flipSharpness: 0.60, settleSharpness: 0.95)
        case .metal:
            return HapticProfile(launch: 0.72, bounce: 0.70, teeter: 0.66, flipDuration: 0.10, flipSharpness: 0.45, settleSharpness: 0.75)
        }
    }

    private func transient(at time: Double, intensity: Float, sharpness: Float) -> CHHapticEvent {
        CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: min(max(intensity, 0.05), 1.0)),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: min(max(sharpness, 0.05), 1.0)),
            ],
            relativeTime: max(0, time)
        )
    }

    private func continuous(at time: Double, duration: Double, intensity: Float, sharpness: Float) -> CHHapticEvent {
        CHHapticEvent(
            eventType: .hapticContinuous,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: min(max(intensity, 0.05), 1.0)),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: min(max(sharpness, 0.05), 1.0)),
            ],
            relativeTime: max(0, time),
            duration: duration
        )
    }
}
