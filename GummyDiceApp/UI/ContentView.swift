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
    @AppStorage("gummyDice.lotteryConfig") private var lotteryConfigRaw: String = ""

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

    private var activeLotteryConfig: DecisionLotteryConfig {
        DecisionLotteryConfig.decode(lotteryConfigRaw, legacyCustomFaces: decisionCustom)
    }

    private var isDarkMode: Bool {
        colorScheme == .dark
    }

    private enum DuoLayoutMode: Equatable {
        case fullscreen(singleRowBottom: Bool)
        case tabletopHorizontalSplit(stageHeight: CGFloat, foldMaxY: CGFloat)
        case bookVerticalSplit(stageWidth: CGFloat, foldMaxX: CGFloat)

        var framingMode: GummyDiceSceneController.StageFramingMode {
            switch self {
            case .fullscreen(let singleRow):
                return singleRow ? .singleRowBottomHUD : .stackedBottomHUD
            case .tabletopHorizontalSplit, .bookVerticalSplit:
                return .dedicatedSplitStage
            }
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let safeSize = proxy.size
            let layoutMode = resolveLayoutMode(proxy: proxy)
            let stageRect = resolveStageRect(safeSize: safeSize, layoutMode: layoutMode)
            let isFullscreen: Bool = {
                if case .fullscreen = layoutMode { return true }
                return false
            }()

            ZStack(alignment: .topLeading) {
                // Zero-permission system shake responder
                ShakeDetectorView {
                    controller.triggerRoll()
                }
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)

                // Persistent 3D Gummy Dice Stage — resizes smoothly across fold/unfold/tabletop without rebuilding RealityView
                GummyDiceRealityView(
                    controller: controller,
                    theme: activeTheme,
                    isDarkMode: isDarkMode
                )
                .ignoresSafeArea(edges: isFullscreen ? .all : [])
                .frame(width: max(1, stageRect.width), height: max(1, stageRect.height))
                .position(x: stageRect.midX, y: stageRect.midY)
                .accessibilityLabel("胖咪骰子")
                .accessibilityHint("轻点、滑甩、长按蓄力或摇一摇设备即可掷骰")

                // Adaptive chrome: fullscreen floating HUD vs fold-aware Tabletop / Book control deck
                switch layoutMode {
                case .fullscreen(let singleRowBottom):
                    fullscreenChrome(singleRowBottom: singleRowBottom)
                        .frame(width: safeSize.width, height: safeSize.height)

                case .tabletopHorizontalSplit(_, let foldMaxY):
                    let deckHeight = max(0, safeSize.height - foldMaxY)
                    tabletopControlDeck(width: safeSize.width)
                        .frame(width: safeSize.width, height: deckHeight)
                        .position(x: safeSize.width * 0.5, y: foldMaxY + deckHeight * 0.5)

                case .bookVerticalSplit(_, let foldMaxX):
                    let deckWidth = max(0, safeSize.width - foldMaxX)
                    bookControlDeck(width: deckWidth)
                        .frame(width: deckWidth, height: safeSize.height)
                        .position(x: foldMaxX + deckWidth * 0.5, y: safeSize.height * 0.5)
                }
            }
            .animation(.spring(response: 0.34, dampingFraction: 0.84), value: layoutMode)
            .animation(.easeOut(duration: 0.35), value: controller.hasEverRolled)
            .onAppear {
                controller.setFramingMode(layoutMode.framingMode)
            }
            .onChange(of: layoutMode) { _, newMode in
                controller.setFramingMode(newMode.framingMode)
            }
        }
        .background {
            // Adaptive Light (macaron dessert table) / Dark (midnight glowing gummy) edge-to-edge backdrop
            backgroundGradient
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.35), value: flavorID)
                .animation(.easeInOut(duration: 0.35), value: colorScheme)
        }
        .modifier(DuoHingeObserverModifier(controller: controller))
        .sheet(isPresented: $showDecisionSheet) {
            DecisionFacesSheet(
                presetRaw: $decisionPresetRaw,
                lotteryConfigRaw: $lotteryConfigRaw,
                legacyCustomFaces: decisionCustom,
                remainingCount: controller.lotteryRemainingCount,
                totalCount: controller.lotteryTotalCount,
                onResetDrawnHistory: {
                    controller.resetLotteryDrawnHistory()
                }
            )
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
        .onChange(of: lotteryConfigRaw) { _, _ in syncPreferences() }
        .onChange(of: reduceMotion) { _, _ in syncPreferences() }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                controller.handleForeground()
            }
        }
    }

    private func resolveLayoutMode(proxy: GeometryProxy) -> DuoLayoutMode {
        let size = proxy.size
        if #available(iOS 27.1, *) {
            if let fold = proxy.reservedRegions(kind: .division).first(where: \.isActive)?.frame,
               fold.width > 0 || fold.height > 0 {
                if fold.width >= fold.height {
                    let topH = fold.minY
                    let bottomH = size.height - fold.maxY
                    if topH >= 180 && bottomH >= 180 {
                        return .tabletopHorizontalSplit(stageHeight: topH, foldMaxY: fold.maxY)
                    }
                } else {
                    let leftW = fold.minX
                    let rightW = size.width - fold.maxX
                    if leftW >= 220 && rightW >= 220 {
                        return .bookVerticalSplit(stageWidth: leftW, foldMaxX: fold.maxX)
                    }
                }
            }
        }
        // Unfolded iPhone Duo landscape (951×669 pt) & wide iPad landscape place kind + flavor capsules side-by-side
        let singleRowBottom = (size.width >= 640 && size.width > size.height)
        return .fullscreen(singleRowBottom: singleRowBottom)
    }

    private func resolveStageRect(safeSize: CGSize, layoutMode: DuoLayoutMode) -> CGRect {
        switch layoutMode {
        case .fullscreen:
            return CGRect(origin: .zero, size: safeSize)
        case .tabletopHorizontalSplit(let stageHeight, _):
            return CGRect(x: 0, y: 0, width: safeSize.width, height: stageHeight)
        case .bookVerticalSplit(let stageWidth, _):
            return CGRect(x: 0, y: 0, width: stageWidth, height: safeSize.height)
        }
    }

    private func fullscreenChrome(singleRowBottom: Bool) -> some View {
        VStack {
            topRightControls
            Spacer()

            if !controller.hasEverRolled {
                Text(activeKind == .decision ? "轻点或摇一摇抽签" : "轻点一下")
                    .font(.system(.subheadline, design: .rounded, weight: .medium))
                    .foregroundStyle(isDarkMode ? Color.white.opacity(0.45) : Color.black.opacity(0.32))
                    .padding(.bottom, singleRowBottom ? 8 : 12)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }

            if activeKind == .decision {
                lotteryPoolStatusPill
                    .padding(.bottom, singleRowBottom ? 8 : 10)
            }

            if singleRowBottom {
                HStack(spacing: 12) {
                    kindCapsule
                    flavorCapsule
                }
                .padding(.bottom, 16)
            } else {
                VStack(spacing: 10) {
                    kindCapsule
                    flavorCapsule
                }
                .padding(.bottom, 22)
            }
        }
        .padding(.horizontal, 16)
    }

    /// Flat bottom control deck when iPhone Duo is half-folded in Tabletop (laptop) posture.
    private func tabletopControlDeck(width: CGFloat) -> some View {
        VStack(spacing: 12) {
            topRightControls
            Spacer(minLength: 4)
            tabletopRollButton
            if activeKind == .decision {
                lotteryPoolStatusPill
            }
            if width >= 620 {
                HStack(spacing: 12) {
                    kindCapsule
                    flavorCapsule
                }
            } else {
                VStack(spacing: 10) {
                    kindCapsule
                    flavorCapsule
                }
            }
            Spacer(minLength: 4)
        }
        .padding(.top, 12)
        .padding(.bottom, 14)
        .padding(.horizontal, 20)
    }

    /// Side control panel when iPhone Duo is half-folded in Book (vertical crease) posture.
    private func bookControlDeck(width: CGFloat) -> some View {
        VStack(spacing: 14) {
            topRightControls
            Spacer(minLength: 8)
            tabletopRollButton
            if activeKind == .decision {
                lotteryPoolStatusPill
            }
            VStack(spacing: 12) {
                if width < 365 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        kindCapsule
                    }
                    .scrollClipDisabled()
                } else {
                    kindCapsule
                }
                flavorCapsule
            }
            Spacer(minLength: 8)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
    }

    private var tabletopRollButton: some View {
        Button {
            controller.triggerRoll()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: controller.isRolling ? "sparkles" : (activeKind == .decision ? "wand.and.stars" : "dice.fill"))
                    .font(.system(size: 18, weight: .bold))
                Text(
                    activeKind == .decision
                        ? (controller.isRolling ? "摇签中…" : "摇签")
                        : (controller.isRolling ? "滚动中…" : "掷骰")
                )
                    .font(.system(size: 18, weight: .bold, design: .rounded))
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 36)
            .frame(height: 50)
            .background(
                Capsule()
                    .fill(activeTheme.pipAccentColor.swiftUIColor.opacity(controller.isRolling ? 0.72 : 0.94))
            )
            .overlay(
                Capsule()
                    .strokeBorder(Color.white.opacity(isDarkMode ? 0.24 : 0.65), lineWidth: 1)
            )
            .shadow(color: activeTheme.pipAccentColor.swiftUIColor.opacity(0.28), radius: 12, y: 5)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("掷骰")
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

    private var lotteryPoolStatusPill: some View {
        Button {
            showDecisionSheet = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal.decrease.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                let countText = activeLotteryConfig.noRepeat
                    ? "\(activeDecisionPreset.displayName) · 剩 \(controller.lotteryRemainingCount)/\(controller.lotteryTotalCount) 签"
                    : "\(activeDecisionPreset.displayName) · \(controller.lotteryTotalCount) 签池"
                Text(countText)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .opacity(0.65)
            }
            .foregroundStyle(isDarkMode ? Color.white.opacity(0.88) : activeTheme.pipAccentColor.swiftUIColor)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(Color.white.opacity(isDarkMode ? 0.16 : 0.72), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("管理抽签池")
    }

    private func syncPreferences() {
        controller.soundEnabled = soundEnabled
        controller.hapticsEnabled = hapticsEnabled
        controller.reduceMotion = reduceMotion
        controller.setDecisionFaces(activeDecisionPreset.faces(custom: decisionCustom))
        controller.setLotteryConfiguration(preset: activeDecisionPreset, config: activeLotteryConfig)
        controller.setDieKind(activeKind)
        controller.setDiceCount(diceCount)
    }
}

private struct DuoHingeObserverModifier: ViewModifier {
    let controller: GummyDiceSceneController

    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content.onHingeChange { _, newContext in
                if let hinge = newContext.hinge, hinge.status == .partiallyOpen {
                    controller.setHingeAngleDegrees(hinge.angle.degrees)
                } else {
                    controller.setHingeAngleDegrees(nil)
                }
            }
        } else {
            content
        }
    }
}

private extension RGBColor {
    var swiftUIColor: Color {
        Color(red: r, green: g, blue: b)
    }
}
