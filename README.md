<div align="center">

<p>
  <img src="GummyDiceApp/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="108" alt="GummyDice Light App Icon" />
  &nbsp;&nbsp;&nbsp;&nbsp;
  <img src="GummyDiceApp/Assets.xcassets/AppIcon.appiconset/AppIcon-Dark.png" width="108" alt="GummyDice Dark App Icon" />
</p>

# GummyDice · 胖咪骰子

**A tactile 3D dice tray for iPhone and iPad.**<br/>
Pure Swift 6, RealityKit, 240 Hz rigid-body physics, and zero external dependencies.

<p>
  <img src="https://img.shields.io/badge/iOS_18%2B_%7C_iPadOS_18%2B-000000?style=flat-square&logo=apple&logoColor=white" alt="iOS 18+ and iPadOS 18+" />
  <img src="https://img.shields.io/badge/Swift_6-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  <img src="https://img.shields.io/badge/RealityKit_%2B_SwiftUI-0A84FF?style=flat-square" alt="RealityKit and SwiftUI" />
  <img src="https://img.shields.io/badge/Dependencies-Zero-34C759?style=flat-square" alt="Zero Dependencies" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-F5A623?style=flat-square" alt="MIT License" /></a>
</p>

<p>
  <a href="#install-on-your-iphone-or-ipad">Install</a> ·
  <a href="#overview">Overview</a> ·
  <a href="#dice-and-materials">Dice &amp; Materials</a> ·
  <a href="#interactions">Interactions</a> ·
  <a href="#physics-and-audio">Physics &amp; Audio</a> ·
  <a href="#architecture">Architecture</a> ·
  <a href="#getting-started">Getting Started</a> ·
  <a href="#buy-me-a-coffee">Sponsor</a>
</p>

<br/>

<table>
  <tr>
    <td align="center">
      <img src="docs/images/preview-1die-strawberry.png" width="230" alt="1 Die Strawberry Gummy" /><br/>
      <sub><b>1 Die · Strawberry Gummy</b></sub>
    </td>
    <td align="center">
      <img src="docs/images/preview-2dice-muscat.png" width="230" alt="2 Dice Muscat Gummy" /><br/>
      <sub><b>2 Dice · Muscat Gummy</b></sub>
    </td>
    <td align="center">
      <img src="docs/images/preview-3dice-wood.png" width="230" alt="3 Dice Maple Wood" /><br/>
      <sub><b>3 Dice · Maple Wood</b></sub>
    </td>
  </tr>
</table>

</div>

## Install on Your iPhone or iPad

**[Download GummyDice.ipa](https://github.com/darlingtld/GummyDice/releases/latest/download/GummyDice.ipa)** (iOS / iPadOS 18.0+) · [all releases](https://github.com/darlingtld/GummyDice/releases)

GummyDice is not on the App Store. The IPA is **unsigned**, so tapping it on your device does nothing: a sideloading tool has to sign it with your own Apple ID first. Pick one:

- [Sideloadly](https://sideloadly.io) (macOS / Windows): connect the device by cable, drag in the IPA, enter your Apple ID, press **Start**.
- [AltStore](https://altstore.io) or [SideStore](https://sidestore.io): install the store app following its guide, then add the IPA from **My Apps → +**.

After the first install:

1. Turn on **Settings → Privacy & Security → Developer Mode** and restart when asked.
2. If iOS reports an untrusted developer, trust your Apple ID under **Settings → General → VPN & Device Management**.

With a free Apple ID the signature expires after **7 days** (re-sign or refresh in the same tool) and at most 3 sideloaded apps can be active at once. A paid Apple Developer account extends this to one year.

**中文安装说明：** 下载上面的 `GummyDice.ipa`，用 Sideloadly、AltStore 或 SideStore 以你自己的 Apple ID 签名安装。安装后在「设置 → 隐私与安全性」中开启「开发者模式」；如提示不受信任的开发者，请到「设置 → 通用 → VPN 与设备管理」中信任。免费 Apple ID 的签名 7 天后过期，需要重新签名。

## Overview

GummyDice drops one, two, or three 3D dice into a shallow circular tray and lets you toss, flick, charge, or shake them across eight varieties and seven shapes. Every die mesh, wood-grain texture, 48 kHz sound buffer, and haptic curve builds itself in memory at launch. No bundled media assets. RealityKit runs on a pure virtual camera while shake detection hooks into `UIViewController.motionEnded(_:with:)`, so the app skips camera and motion permission prompts completely and compiles with Swift 6 strict concurrency.

## Dice and Materials

### 7 Die Kinds

| Kind | UI Chip | Faces | Details |
| :--- | :---: | :---: | :--- |
| **Classic Pips** | `点数` | 6 | Standard D6 with opposite faces summing to 7. Gummy and wood styles add a cat-mouth expression on `1` and a star crown on `6`. |
| **Decision Die** | `决策` | 6 | Built-in `今天吃啥` (food) and `命运裁决` (fate) presets, plus a 6-face custom text editor (up to 6 characters per face, stored in `@AppStorage`). |
| **Coin** | `硬币` | 2 | Sun-ray `正` and crescent-moon `反` disc using an anisotropic inertia tensor and Euler gyroscopic precession (`-ω × (I ω)`). |
| **D4** | `D4` | 4 | Regular tetrahedron with corner vertex numerals rotated along each triangular face. |
| **D8** | `D8` | 8 | Regular octahedron with opposite faces summing to 9. |
| **D12** | `D12` | 12 | Regular dodecahedron with pentagonal faces summing to 13 across opposite pairs. |
| **D20** | `D20` | 20 | Regular icosahedron (opposite faces sum to 21) with underline bars to separate `6` and `9`. |

### 8 Varieties Across 5 Physical Materials

| Variety | Material | Restitution | Friction | Mass | Surface & Acoustic Character |
| :--- | :--- | :---: | :---: | :---: | :--- |
| **Strawberry** (`草莓奶冻`) | Gummy | `0.50` | `0.62` | `0.82×` | Pastel pink clearcoat shell, `5.8 Hz` spring jelly wobble, soft pop & marimba chimes |
| **Muscat** (`青提汽水`) | Gummy | `0.50` | `0.62` | `0.82×` | Mint green candy shell, elastic squash-and-stretch, bouncy droplet ticks |
| **Peach** (`蜜桃苏打`) | Gummy | `0.50` | `0.62` | `0.82×` | Warm peach clearcoat shell, underdamped pudding quiver, rounded jelly thumps |
| **Taro** (`芋泥波波`) | Gummy | `0.50` | `0.62` | `0.82×` | Lavender glossy shell, elastic landing plop, subtle dark-mode inner glow |
| **Maple Wood** (`暖枫原木`) | Wood | `0.38` | `0.44` | `1.00×` | Procedural `512×512` value-noise grain, carved walnut & vermilion pips, 3-mode beechwood clacks |
| **Porcelain** (`羊脂白瓷`) | Porcelain | `0.42` | `0.32` | `1.32×` | High-gloss bone-china glaze, cobalt and crimson pips, crisp mahjong tile snaps |
| **Crystal Ice** (`冰透琉璃`) | Glass | `0.46` | `0.28` | `1.24×` | Translucent shell (`0.68` opacity) over a lit inner core, frosted etchings, high-harmonic clinks |
| **Gilded Brass** (`鎏金黄铜`) | Metal | `0.20` | `0.46` | `2.20×` | `0.85` metallic finish, gold-rimmed enamel pips, heavy low bounce, ringing brass resonance |

Each variety pairs a pastel Light mode palette with a midnight Dark mode tray and background gradient. Switching flavors updates materials, rim lighting, and face textures in place. The dice stay put.

## Interactions

| Input | Behavior |
| :--- | :--- |
| **Tap** | Launches all dice from their current resting positions, guarded by a `0.20s` mis-tap filter with mid-air re-roll support. |
| **Flick / Swipe** | Projects 2D swipe velocity onto the 3D tray plane, respecting the 8° camera azimuth. Swiping directly on one die in 2- or 3-dice mode flicks only that die so it can collide with stationary dice. |
| **Long-Press Charge** | Hold past `0.18s` to compress the die with accelerating 3D micro-jitter and rising haptic pulses, then release to throw with scaled power. Supports single-die targeting in multi-dice mode. |
| **Shake** | Tosses the full tray through iOS `motionEnded(.motionShake)`. |
| **Floating Chrome** | Top-left capsule switches between 1, 2, and 3 dice. Top-right buttons toggle audio and haptics. Bottom capsules pick die kind (tap `决策` again to edit faces) and material variety. |

Rolling the highest face on a numbered die (`6` on D6, `20` on D20) sets off confetti stars and an ascending chord, while a `1` triggers drifting blue droplets and a playful descending tone. Matching faces across multiple dice, or hitting a two-roll streak on a single die, flashes the inner core and raises audio pitch. Three in a row sends a rainbow ripple across the tray. iOS Reduce Motion swaps full tumbles for a calm `0.45s` transition. VoiceOver labels every control.

## Physics and Audio

### 240 Hz Per-Vertex PGS Rigid-Body Solver

`MultiBodyDiceSimulator` steps the shared tray at 240 Hz and records 120 Hz keyframes for RealityKit playback. Each substep runs 6 Projected Gauss-Seidel iterations over active per-vertex floor manifolds, computing exact `r × N` torque and circular Coulomb friction cones that brake both sliding velocity and flat-face yaw spin. Because the tray floor stays flat (`floorConcavity == 0`), friction alone decides where each die stops. No center pull. Coins carry an anisotropic inertia tensor with explicit gyroscopic precession (`-ω × (I ω)`), reproducing the accelerating rim flutter of a real coin settling on a hard table. Multi-die contacts resolve 3D convex overlaps with spin transfer, anti-stacking slide-off, and settled body sleep, while every wall bounce captures its exact azimuth so the tray rim lights up at the point of impact.

### Zero-Clipping Grounding Rig

Every die rides on a four-node RealityKit hierarchy (`rootXZ -> squashPivot -> liftNode -> rotNode`), keeping `squashPivot` pinned to `y = 0` while `liftNode` tracks the exact analytical support height `y_support(q)` of the rotated rounded hull. Even under heavy jelly squash or long-press compression, geometry stays above the tray floor. Zero clipping.

### Procedural 48 kHz Audio & Core Haptics

`ProceduralJellySoundProvider` synthesizes 50 mono PCM buffers at 48 kHz during startup (5 materials across 10 event types: `launch`, `bounce`, `rimHit`, `dieCollision`, `coinFlutter`, `teeterTick`, `flipCrest`, `settle`, `easterEgg6`, and `easterEgg1`). Playback routes through an 8-voice polyphonic `AVAudioEngine` pool with per-voice `AVAudioUnitTimePitch` shifting, scaling pitch and gain from real collision impulses and climbing upward during Euler coin flutter or streaks. The `.ambient` audio session sets `.mixWithOthers`, so your music keeps playing and the silent switch still works. Haptics mirror every impact. `GummyHapticsController` maps the collision timeline onto material-tuned `CHHapticPattern` curves and drops back to `UIImpactFeedbackGenerator` on devices lacking Core Haptics.

## Architecture

```mermaid
flowchart LR
    subgraph App["GummyDiceApp (iOS 18+ · SwiftUI & RealityKit)"]
        UI["ContentView & DecisionFacesSheet<br/>Capsules · Presets · ShakeDetectorView"]
        RV["GummyDiceRealityView<br/>Tap · Flick · Charge Gestures"]
        SC["GummyDiceSceneController<br/>70° Camera · Bowl Mesh · 4-Node Rig · Particles"]
        TX["KawaiiFaceTextureFactory<br/>512px Faces & Procedural Wood Grain"]
        AU["JellyAudioSynthesizer<br/>48 kHz Synth · 8-Voice Polyphony"]
        HP["GummyHapticsController<br/>Core Haptics · Fallback Impact"]
    end

    subgraph Engine["Packages/GummyDiceEngine (Pure Swift 6 SPM)"]
        SES["MultiDicePhysicsSession<br/>Position Continuity · Event Timeline"]
        SIM["MultiBodyDiceSimulator<br/>240 Hz Per-Vertex PGS · Collisions"]
        GEO["DieGeometry & RoundedCubeMath<br/>D2 · D4 · D6 · D8 · D12 · D20"]
        PRO["PhysicsProfiles & BowlGeometry<br/>5 Materials · 7 Shapes"]
        THM["DiceFlavorTheme & DecisionFacePreset<br/>8 Varieties · Custom Faces"]
    end

    UI --> SC
    RV --> SC
    SC --> TX
    SC --> AU
    SC --> HP
    SC --> SES
    SES --> SIM
    SIM --> GEO
    SIM --> PRO
    UI --> THM
    TX --> THM
```

### Project Structure

```text
GummyDice/
├── Config/
│   ├── Base.xcconfig                   # Shared build settings (includes gitignored Local.xcconfig)
│   └── Local.xcconfig.example          # Template for local Apple Development Team ID
├── GummyDiceApp/
│   ├── GummyDiceApp.swift              # Entry point + universal iPad / portrait iPhone orientation delegate
│   ├── Assets.xcassets/                # Light & iOS 18 Dark 1024×1024 App Icons
│   ├── Feedback/
│   │   ├── GummyHapticsController.swift
│   │   └── JellyAudioSynthesizer.swift
│   ├── Scene/
│   │   ├── GummyDiceRealityView.swift
│   │   ├── GummyDiceSceneController.swift
│   │   └── KawaiiFaceTextureFactory.swift
│   └── UI/
│       ├── ContentView.swift
│       ├── DecisionFacesSheet.swift
│       └── ShakeDetectorView.swift
├── Packages/
│   └── GummyDiceEngine/                # Standalone Swift 6 package (iOS 18+ & macOS 15+)
│       ├── Sources/GummyDiceEngine/
│       │   ├── MultiDicePhysicsSession.swift
│       │   ├── MultiBodyDiceSimulator.swift
│       │   ├── PhysicsProfiles.swift
│       │   ├── DieGeometry.swift
│       │   ├── RoundedCubeMath.swift
│       │   ├── MultiDiceLayout.swift
│       │   ├── RollTrajectoryEngine.swift
│       │   ├── RigidBodyDiceSimulator.swift
│       │   ├── DiceFlavorTheme.swift
│       │   └── DecisionFacePreset.swift
│       └── Tests/GummyDiceEngineTests/
│           └── RollTrajectoryEngineTests.swift
├── GummyDice.xcodeproj
├── scripts/
│   └── build-ipa.sh                    # Packages the unsigned release IPA
└── project.yml                         # XcodeGen specification
```

## Getting Started

**Requirements:** macOS 15+, Xcode 16+, iOS 18.0+ (universal iPhone and iPad).

### 1. Run on Simulator

Open `GummyDice.xcodeproj` in Xcode, pick any iPhone or iPad Simulator, and press `Cmd+R`.

### 2. Run on a Physical Device

Copy the local signing template and fill in your Apple Developer Team ID (gitignored by default), or pick your team under **Signing & Capabilities** in Xcode:

```bash
cp Config/Local.xcconfig.example Config/Local.xcconfig
# Edit Config/Local.xcconfig and set DEVELOPMENT_TEAM = YOUR_TEAM_ID
```

### 3. Run the Engine Test Suite

The physics and geometry engine compiles and runs directly on macOS via Swift Testing:

```bash
swift test --package-path Packages/GummyDiceEngine
```

### 4. Regenerate the Xcode Project (Optional)

After editing `project.yml`, regenerate `GummyDice.xcodeproj` with [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```bash
xcodegen generate
```

### 5. Build the Release IPA

```bash
./scripts/build-ipa.sh   # writes build/GummyDice.ipa (unsigned)
```

To publish it, attach the file to a GitHub release under the same name so the download link above keeps working.

## Extending & Contributing

Pull requests and issue reports are welcome. To add a new die variety, define a `DiceFlavorTheme` preset in `Packages/GummyDiceEngine/Sources/GummyDiceEngine/DiceFlavorTheme.swift` and append it to `allFlavors`. To swap procedural sound banks for recorded `.caf` samples, conform a custom type to `JellySoundProvider` in `GummyDiceApp/Feedback/JellyAudioSynthesizer.swift` and pass it into `JellyAudioSynthesizer`. Before opening a PR, run `swift test --package-path Packages/GummyDiceEngine` so geometry invariants, anti-stacking, collision rebounds, and zero-drift settling tests stay green.

## License

Released under the [MIT License](LICENSE). Copyright (c) 2026 Lingda Tang.

## Buy Me a Coffee

GummyDice is free and open source, and building it burns through a lot of AI tokens. If you enjoy rolling these dice and want to buy me a coffee, you can scan either QR code below. Thank you!

胖咪骰子完全免费开源，开发和维护消耗了不少 AI Token。如果你喜欢这款应用，欢迎请作者喝杯咖啡，非常感谢！

| WeChat Pay · 微信支付 | Alipay · 支付宝 |
| :---: | :---: |
| <img src="assets/sponsor/wechat-pay.jpg" alt="WeChat Pay QR Code" height="300"> | <img src="assets/sponsor/alipay.jpg" alt="Alipay QR Code" height="300"> |
