import GummyDiceEngine
import SwiftUI
import UIKit

struct ContentView: View {
    @AppStorage("gummyDice.flavorID") private var flavorID: String = DiceFlavorTheme.strawberry.id
    @AppStorage("gummyDice.soundEnabled") private var soundEnabled: Bool = true
    @AppStorage("gummyDice.hapticsEnabled") private var hapticsEnabled: Bool = true
    @AppStorage("gummyDice.diceCount") private var diceCount: Int = 1
    @AppStorage("gummyDice.dieKind") private var dieKindRaw: String = DieKind.pips.rawValue
    @AppStorage("gummyDice.decisionPreset") private var decisionPresetRaw: String = DecisionFacePreset.food.rawValue
    @AppStorage("gummyDice.decisionCustomFaces") private var decisionCustom: String = DecisionFacePreset.encodeCustom(DecisionFacePreset.foodFaces)

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var controller = GummyDiceSceneController()
    @State private var showDecisionSheet: Bool = false

    private var activeTheme: DiceFlavorTheme {
        DiceFlavorTheme.find(id: flavorID)
    }

    private var activeKind: DieKind {
        DieKind(rawValue: dieKindRaw) ?? .pips
    }

    private var activeDecisionPreset: DecisionFacePreset {
        DecisionFacePreset(rawValue: decisionPresetRaw) ?? .food
    }

    private var isDarkMode: Bool {
        colorScheme == .dark
    }

    var body: some View {
        ZStack {
            // Adaptive Light (macaron dessert table) / Dark (midnight glowing gummy) backdrop
            backgroundGradient
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.35), value: flavorID)
                .animation(.easeInOut(duration: 0.35), value: colorScheme)

            // Zero-permission system shake responder
            ShakeDetectorView {
                controller.triggerRoll()
            }
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)

            // 70° Overhead 3D Gummy Dice Stage with full-screen forgiving tap hitbox
            GummyDiceRealityView(
                controller: controller,
                theme: activeTheme,
                isDarkMode: isDarkMode
            )
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture {
                controller.triggerRoll()
            }
            .accessibilityLabel("Q弹果冻骰子")
            .accessibilityHint("轻点任意位置或摇一摇设备即可开始随机时长掷骰")

            // Minimalist floating chrome
            VStack {
                topRightControls
                Spacer()

                if !controller.hasEverRolled {
                    Text("轻点一下")
                        .font(.system(.subheadline, design: .rounded, weight: .medium))
                        .foregroundStyle(isDarkMode ? Color.white.opacity(0.45) : Color.black.opacity(0.32))
                        .padding(.bottom, 18)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                }

                VStack(spacing: 10) {
                    kindCapsule
                    flavorCapsule
                }
                .padding(.bottom, 22)
            }
            .padding(.horizontal, 16)
            .animation(.easeOut(duration: 0.35), value: controller.hasEverRolled)
        }
        .sheet(isPresented: $showDecisionSheet) {
            DecisionFacesSheet(presetRaw: $decisionPresetRaw, customStored: $decisionCustom)
        }
        .onAppear {
            syncPreferences()
        }
        .onChange(of: soundEnabled) { _, _ in syncPreferences() }
        .onChange(of: hapticsEnabled) { _, _ in syncPreferences() }
        .onChange(of: diceCount) { _, _ in syncPreferences() }
        .onChange(of: dieKindRaw) { _, _ in syncPreferences() }
        .onChange(of: decisionPresetRaw) { _, _ in syncPreferences() }
        .onChange(of: decisionCustom) { _, _ in syncPreferences() }
        .onChange(of: reduceMotion) { _, _ in syncPreferences() }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                controller.handleForeground()
            }
        }
    }

    private var backgroundGradient: some View {
        let top = isDarkMode ? activeTheme.darkBackgroundTop : activeTheme.lightBackgroundTop
        let bottom = isDarkMode ? activeTheme.darkBackgroundBottom : activeTheme.lightBackgroundBottom
        return LinearGradient(
            colors: [top.swiftUIColor, bottom.swiftUIColor],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var topRightControls: some View {
        HStack {
            diceCountPicker
            Spacer()
            HStack(spacing: 10) {
                toggleCircleButton(
                    systemImage: soundEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill",
                    isActive: soundEnabled,
                    label: soundEnabled ? "关闭音效" : "开启音效"
                ) {
                    soundEnabled.toggle()
                }
                if UIDevice.current.userInterfaceIdiom != .pad || controller.supportsHaptics {
                    toggleCircleButton(
                        systemImage: hapticsEnabled ? "iphone.radiowaves.left.and.right" : "iphone.slash",
                        isActive: hapticsEnabled,
                        label: hapticsEnabled ? "关闭震动" : "开启震动"
                    ) {
                        hapticsEnabled.toggle()
                    }
                }
            }
        }
        .padding(.top, 8)
    }

    private var diceCountPicker: some View {
        HStack(spacing: 4) {
            ForEach(Array(MultiDiceLayout.supportedCounts), id: \.self) { count in
                let isSelected = count == diceCount
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.74)) {
                        diceCount = count
                    }
                } label: {
                    Image(systemName: "die.face.\(count).fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(
                            isSelected
                                ? (isDarkMode ? Color.white : activeTheme.pipAccentColor.swiftUIColor)
                                : (isDarkMode ? Color.white.opacity(0.38) : Color.black.opacity(0.28))
                        )
                        .scaleEffect(isSelected ? 1.1 : 0.92)
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("一次扔 \(count) 个骰子")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 4)
        .frame(height: 40)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.white.opacity(isDarkMode ? 0.16 : 0.72), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(isDarkMode ? 0.25 : 0.06), radius: 8, y: 3)
    }

    private func toggleCircleButton(
        systemImage: String,
        isActive: Bool,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(
                    isActive
                        ? (isDarkMode ? Color.white.opacity(0.92) : activeTheme.pipAccentColor.swiftUIColor)
                        : (isDarkMode ? Color.white.opacity(0.38) : Color.black.opacity(0.32))
                )
                .frame(width: 40, height: 40)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(
                    Circle()
                        .strokeBorder(Color.white.opacity(isDarkMode ? 0.16 : 0.72), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(isDarkMode ? 0.25 : 0.06), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var kindCapsule: some View {
        HStack(spacing: 2) {
            ForEach(DieKind.allCases) { kind in
                let isSelected = kind == activeKind
                Button {
                    if kind == .decision && isSelected {
                        showDecisionSheet = true
                    } else {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.74)) {
                            dieKindRaw = kind.rawValue
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(kind.chipTitle)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .lineLimit(1)
                            .fixedSize()
                        if kind == .decision && isSelected {
                            Image(systemName: "square.and.pencil")
                                .font(.system(size: 11, weight: .semibold))
                        }
                    }
                    .foregroundStyle(
                        isSelected
                            ? Color.white
                            : (isDarkMode ? Color.white.opacity(0.68) : Color.black.opacity(0.56))
                    )
                    .padding(.horizontal, 8)
                    .frame(height: 30)
                    .background(
                        Capsule()
                            .fill(isSelected ? activeTheme.pipAccentColor.swiftUIColor.opacity(0.90) : Color.clear)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("切换骰子种类：\(kind.chipTitle)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.white.opacity(isDarkMode ? 0.16 : 0.72), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(isDarkMode ? 0.25 : 0.06), radius: 8, y: 3)
    }

    private var flavorCapsule: some View {
        HStack(spacing: 6) {
            ForEach(DiceFlavorTheme.allFlavors) { flavor in
                let isSelected = flavor.id == activeTheme.id
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.74)) {
                        flavorID = flavor.id
                    }
                } label: {
                    ZStack {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [flavor.shellColor.swiftUIColor, flavor.innerCoreColor.swiftUIColor],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .opacity(flavor.materialKind == .glass ? 0.70 : 1.0)
                            .frame(width: 26, height: 26)
                            .overlay {
                                switch flavor.materialKind {
                                case .wood:
                                    ZStack {
                                        Circle()
                                            .strokeBorder(flavor.pipPrimaryColor.swiftUIColor.opacity(0.28), lineWidth: 1.2)
                                            .frame(width: 19, height: 13)
                                            .rotationEffect(.degrees(-22))
                                        Circle()
                                            .strokeBorder(flavor.pipPrimaryColor.swiftUIColor.opacity(0.24), lineWidth: 1.0)
                                            .frame(width: 10, height: 6)
                                            .rotationEffect(.degrees(-22))
                                    }
                                    .clipShape(Circle())
                                case .porcelain:
                                    Circle()
                                        .strokeBorder(flavor.pipPrimaryColor.swiftUIColor.opacity(0.45), lineWidth: 1.4)
                                        .frame(width: 15, height: 15)
                                case .metal:
                                    Circle()
                                        .fill(
                                            AngularGradient(
                                                colors: [flavor.shellColor.swiftUIColor, .white, flavor.innerCoreColor.swiftUIColor, flavor.shellColor.swiftUIColor],
                                                center: .center
                                            )
                                        )
                                        .opacity(0.55)
                                case .gummy, .glass:
                                    Circle()
                                        .fill(Color.white.opacity(0.48))
                                        .frame(width: 7, height: 4.5)
                                        .offset(x: -4.5, y: -5.5)
                                }
                            }
                            .scaleEffect(isSelected ? 1.10 : 0.96)

                        if isSelected {
                            Circle()
                                .strokeBorder(isDarkMode ? Color.white : flavor.pipAccentColor.swiftUIColor, lineWidth: 2.2)
                                .frame(width: 32, height: 32)
                        }
                    }
                    .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("切换材质：\(flavor.displayName)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.white.opacity(isDarkMode ? 0.16 : 0.8), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(isDarkMode ? 0.30 : 0.08), radius: 14, y: 6)
    }

    private func syncPreferences() {
        controller.soundEnabled = soundEnabled
        controller.hapticsEnabled = hapticsEnabled
        controller.reduceMotion = reduceMotion
        controller.setDecisionFaces(activeDecisionPreset.faces(custom: decisionCustom))
        controller.setDieKind(activeKind)
        controller.setDiceCount(diceCount)
    }
}

private extension RGBColor {
    var swiftUIColor: Color {
        Color(red: r, green: g, blue: b)
    }
}
