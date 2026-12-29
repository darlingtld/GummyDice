# GummyDice (胖咪骰子)

An iOS 18+ 3D tactile dice toy built with Swift 6, SwiftUI, RealityKit, Core Haptics, and procedural 48 kHz audio synthesis.

<p align="center">
  <img src="GummyDiceApp/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="112" alt="GummyDice Light Icon" />
  &nbsp;&nbsp;&nbsp;
  <img src="GummyDiceApp/Assets.xcassets/AppIcon.appiconset/AppIcon-Dark.png" width="112" alt="GummyDice Dark Icon" />
</p>

<p align="center">
  <img src="docs/images/preview-1die-strawberry.png" width="240" alt="1 Die Strawberry Gummy" />
  <img src="docs/images/preview-2dice-muscat.png" width="240" alt="2 Dice Muscat Gummy" />
  <img src="docs/images/preview-3dice-wood.png" width="240" alt="3 Dice Maple Wood" />
</p>

## Highlights

- **Fair-Outcome-First 120 Hz Rigid-Body Physics**: Draws a uniform `1...6` result with `SystemRandomNumberGenerator` first, then simulates 3D Newtonian corner/edge impulses, gravity tipping torque, and static stiction across 5 throw styles (`cornerDrop`, `axialBarrelRoll`, `diagonalTumble`, `gyroFingerFlick`, `slowEdgeRock`).
- **Variable Roll Tempo**: Weighted quick (`0.65-1.15s`), standard (`1.25-2.15s`), and suspense (`2.40-3.90s`) rolls with an anti-fatigue guard that prevents back-to-back long rolls.
- **1, 2, or 3 Dice**: Switch dice count from the top-left capsule. `MultiDiceLayout` spaces home positions beyond the worst-case sway + bounding-sphere radius so multiple dice never clip into each other.
- **5 Built-In Varieties**: 4 glossy pastel gummy flavors (Strawberry, Muscat, Peach, Taro) plus a procedural Maple Wood variety with carved walnut/vermilion pips.
- **Zero-Asset Procedural Audio & Core Haptics**: Synthesizes soft gummy pops, marimba chimes, and solid wood clacks in memory at startup (`AVAudioEngine`, `.ambient` session) paired with collision-synced `CHHapticPattern` curves.
- **Tap or Shake**: Tap anywhere on the stage dish or shake the iPhone (`motionEnded(.motionShake)`) to roll, with a `0.25s` mis-tap guard and mid-air re-roll support.

## Project Structure

```text
GummyDice/
├── Config/                      # Base.xcconfig + Local.xcconfig.example for device signing
├── GummyDiceApp/
│   ├── Assets.xcassets/         # Light & iOS 18 Dark 1024x1024 App Icons
│   ├── Feedback/                # Procedural 48 kHz audio synth & Core Haptics player
│   ├── Scene/                   # RealityView stage, 70° camera, PBR materials & particles
│   └── UI/                      # Minimalist SwiftUI overlays & system shake responder
├── Packages/
│   └── GummyDiceEngine/         # Pure Swift 6 physics, grounding math, layout & unit tests
├── GummyDice.xcodeproj
└── project.yml                  # XcodeGen specification
```

## Build & Run

Requirements: macOS 15+, Xcode 16+, iOS 18.0+.

1. **Run on iOS Simulator**: Open `GummyDice.xcodeproj` in Xcode, pick any iPhone Simulator, and press `Cmd+R`.
2. **Run on a Physical iPhone**: Copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig`, set `DEVELOPMENT_TEAM` to your Apple Developer Team ID (or select your team in Xcode's *Signing & Capabilities* tab), and press `Cmd+R`.
3. **Run Engine Unit Tests**:

```bash
swift test --package-path Packages/GummyDiceEngine
```

If you edit `project.yml`, regenerate the Xcode project with [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```bash
xcodegen generate
```

## License

MIT

## Buy Me a Coffee

GummyDice is free and open source, and building it burns through a lot of AI tokens. If you enjoy rolling these dice and want to buy me a coffee, you can scan either QR code below. Thank you!

胖咪骰子完全免费开源，开发和维护消耗了不少 AI Token。如果你喜欢这款应用，欢迎请作者喝杯咖啡，非常感谢！

| WeChat Pay · 微信支付 | Alipay · 支付宝 |
| :---: | :---: |
| <img src="assets/sponsor/wechat-pay.jpg" alt="WeChat Pay QR Code" height="300"> | <img src="assets/sponsor/alipay.jpg" alt="Alipay QR Code" height="300"> |
