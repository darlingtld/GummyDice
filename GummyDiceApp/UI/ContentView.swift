import GummyDiceEngine
import SwiftUI

struct ContentView: View {
    @AppStorage("gummyDice.flavorID") private var flavorID: String = DiceFlavorTheme.strawberry.id
    @AppStorage("gummyDice.soundEnabled") private var soundEnabled: Bool = true
    @AppStorage("gummyDice.hapticsEnabled") private var hapticsEnabled: Bool = true

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var controller = GummyDiceSceneController()

    private var activeTheme: DiceFlavorTheme {
        DiceFlavorTheme.find(id: flavorID)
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
            .accessibilityHint("轻点任意位置或摇一摇手机即可开始随机时长掷骰")

            // Minimalist floating chrome
            VStack {
                topRightControls
                Spacer()

                if let streak = controller.activeStreakBadge {
                    streakPill(streak)
                        .transition(.scale(scale: 0.75).combined(with: .opacity))
                        .padding(.bottom, 10)
                }

                if !controller.hasEverRolled {
                    Text("轻点一下")
                        .font(.system(.subheadline, design: .rounded, weight: .medium))
                        .foregroundStyle(isDarkMode ? Color.white.opacity(0.45) : Color.black.opacity(0.32))
                        .padding(.bottom, 18)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                }

                flavorCapsule
                    .padding(.bottom, 22)
            }
            .padding(.horizontal, 20)
            .animation(.spring(response: 0.32, dampingFraction: 0.78), value: controller.activeStreakBadge)
            .animation(.easeOut(duration: 0.35), value: controller.hasEverRolled)
        }
        .onAppear {
            syncPreferences()
        }
        .onChange(of: soundEnabled) { _, _ in syncPreferences() }
        .onChange(of: hapticsEnabled) { _, _ in syncPreferences() }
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
            Spacer()
            HStack(spacing: 10) {
                toggleCircleButton(
                    systemImage: soundEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill",
                    isActive: soundEnabled,
                    label: soundEnabled ? "关闭音效" : "开启音效"
                ) {
                    soundEnabled.toggle()
                }
                toggleCircleButton(
                    systemImage: hapticsEnabled ? "iphone.radiowaves.left.and.right" : "iphone.slash",
                    isActive: hapticsEnabled,
                    label: hapticsEnabled ? "关闭震动" : "开启震动"
                ) {
                    hapticsEnabled.toggle()
                }
            }
        }
        .padding(.top, 8)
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

    private func streakPill(_ count: Int) -> some View {
        Text("×\(count)")
            .font(.system(size: 20, weight: .heavy, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            .background(
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: count >= 3
                                ? [Color(red: 1.0, green: 0.42, blue: 0.68), Color(red: 1.0, green: 0.75, blue: 0.22), Color(red: 0.42, green: 0.85, blue: 1.0)]
                                : [activeTheme.shellColor.swiftUIColor, activeTheme.innerCoreColor.swiftUIColor],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
            )
            .shadow(color: activeTheme.innerCoreColor.swiftUIColor.opacity(0.38), radius: 12, y: 4)
            .allowsHitTesting(false)
    }

    private var flavorCapsule: some View {
        HStack(spacing: 14) {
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
                            .frame(width: 28, height: 28)
                            .overlay(
                                Circle()
                                    .fill(Color.white.opacity(0.45))
                                    .frame(width: 8, height: 5)
                                    .offset(x: -5, y: -6)
                            )
                            .scaleEffect(isSelected ? 1.12 : 0.96)

                        if isSelected {
                            Circle()
                                .strokeBorder(isDarkMode ? Color.white : flavor.pipAccentColor.swiftUIColor, lineWidth: 2.5)
                                .frame(width: 36, height: 36)
                        }
                    }
                    .frame(width: 38, height: 38)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("切换口味：\(flavor.displayName)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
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
    }
}

private extension RGBColor {
    var swiftUIColor: Color {
        Color(red: r, green: g, blue: b)
    }
}
