import CoreHaptics
import GummyDiceEngine
import UIKit

/// Dynamic Core Haptics controller mapping `RollPlan.events` to soft elastic jelly curves with auto-recovery.
@MainActor
final class GummyHapticsController {
    private var engine: CHHapticEngine?
    private var activePlayer: CHHapticPatternPlayer?
    private let supportsHaptics: Bool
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

        let isWood = materialKind == .wood
        var hapticEvents: [CHHapticEvent] = []
        for ev in events {
            switch ev.kind {
            case .launch:
                hapticEvents.append(transient(at: ev.time, intensity: ev.intensity, sharpness: isWood ? 0.76 : 0.58))
            case .bounce:
                // Crisp solid wood knock vs soft low-sharpness gummy thump
                hapticEvents.append(transient(at: ev.time, intensity: ev.intensity, sharpness: isWood ? 0.78 : 0.28))
            case .teeterTick:
                hapticEvents.append(transient(at: ev.time, intensity: ev.intensity, sharpness: isWood ? 0.68 : 0.22))
            case .flipCrest:
                hapticEvents.append(continuous(at: ev.time, duration: isWood ? 0.09 : 0.14, intensity: ev.intensity, sharpness: isWood ? 0.48 : 0.20))
            case .settle:
                if isWood {
                    // Crisp solid beechwood landing clack
                    hapticEvents.append(transient(at: ev.time, intensity: ev.intensity, sharpness: 0.80))
                } else {
                    // Plump cushioned jelly landing
                    hapticEvents.append(transient(at: ev.time, intensity: ev.intensity, sharpness: 0.30))
                    hapticEvents.append(continuous(at: ev.time + 0.02, duration: 0.12, intensity: ev.intensity * 0.42, sharpness: 0.15))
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
