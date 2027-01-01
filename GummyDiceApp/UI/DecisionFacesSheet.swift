import GummyDiceEngine
import SwiftUI

struct DecisionFacesSheet: View {
    @Binding var presetRaw: String
    @Binding var lotteryConfigRaw: String
    let legacyCustomFaces: String
    let remainingCount: Int
    let totalCount: Int
    let onResetDrawnHistory: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var config: DecisionLotteryConfig = .default
    @State private var newItemText: String = ""
    @State private var expandedCategory: FoodCategory? = nil

    private var selectedPreset: DecisionFacePreset {
        DecisionFacePreset(rawValue: presetRaw) ?? .food
    }

    private var activeCount: Int {
        config.activeSticks(for: selectedPreset).count
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("签筒主题", selection: $presetRaw) {
                        ForEach(DecisionFacePreset.allCases) { preset in
                            Text(preset.displayName).tag(preset.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)

                    Toggle("不重复抽签", isOn: Binding(
                        get: { config.noRepeat },
                        set: { newValue in
                            config.noRepeat = newValue
                            persist()
                        }
                    ))

                    HStack {
                        Label(
                            config.noRepeat
                                ? "签池共 \(activeCount) 支 · 本轮剩余 \(min(remainingCount, activeCount)) 支"
                                : "签池共 \(activeCount) 支 · 等概率随机",
                            systemImage: "sparkles"
                        )
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        Spacer()
                        if config.noRepeat && remainingCount < totalCount {
                            Button("重新放回") {
                                onResetDrawnHistory()
                            }
                            .font(.footnote.weight(.semibold))
                        }
                    }
                }

                addItemSection

                switch selectedPreset {
                case .food:
                    foodSections
                case .fate:
                    fateSections
                case .custom:
                    customSections
                }
            }
            .navigationTitle("抽签筒管理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if selectedPreset == .food {
                        Button("全部开启") {
                            config.enabledFoodCategories = Set(FoodCategory.allCases)
                            config.disabledFoodItems.removeAll()
                            persist()
                        }
                        .font(.subheadline)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            config = DecisionLotteryConfig.decode(lotteryConfigRaw, legacyCustomFaces: legacyCustomFaces)
        }
    }

    // MARK: - Quick Add Row

    private var addItemSection: some View {
        Section(addSectionHeader) {
            HStack(spacing: 10) {
                TextField(addPlaceholder, text: $newItemText)
                    .submitLabel(.done)
                    .onSubmit { addNewItem() }
                Button {
                    addNewItem()
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                }
                .disabled(newItemText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private var addSectionHeader: String {
        switch selectedPreset {
        case .food: return "添加私藏美食 / 常去的店"
        case .fate: return "添加自定义命运签"
        case .custom: return "添加自定义选项（不限数量）"
        }
    }

    private var addPlaceholder: String {
        switch selectedPreset {
        case .food: return "例如：楼下牛肉面、太二酸菜鱼"
        case .fate: return "例如：问问 AI、今晚早点睡"
        case .custom: return "输入新签文，回车添加"
        }
    }

    private func addNewItem() {
        let cleaned = String(
            newItemText
                .replacingOccurrences(of: "\n", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .prefix(14)
        )
        guard !cleaned.isEmpty else { return }
        switch selectedPreset {
        case .food:
            if !config.extraFoodItems.contains(cleaned) {
                config.extraFoodItems.insert(cleaned, at: 0)
            }
            config.disabledFoodItems.remove(cleaned)
        case .fate:
            if !config.extraFateItems.contains(cleaned) {
                config.extraFateItems.insert(cleaned, at: 0)
            }
            config.disabledFateItems.remove(cleaned)
        case .custom:
            if !config.customItems.contains(cleaned) {
                config.customItems.insert(cleaned, at: 0)
            }
        }
        newItemText = ""
        persist()
    }

    // MARK: - Food Pool (6 Categories × 16 = 96 Built-in + Custom)

    @ViewBuilder
    private var foodSections: some View {
        if !config.extraFoodItems.isEmpty {
            Section("我的私藏（\(config.extraFoodItems.count)）") {
                ForEach(config.extraFoodItems, id: \.self) { item in
                    Text(item)
                }
                .onDelete { offsets in
                    config.extraFoodItems.remove(atOffsets: offsets)
                    persist()
                }
            }
        }

        Section("内置美食分类（6 大类 · 96 道）") {
            ForEach(FoodCategory.allCases) { category in
                let isCatEnabled = config.enabledFoodCategories.contains(category)
                let enabledInCat = isCatEnabled
                    ? category.items.filter { !config.disabledFoodItems.contains($0) }.count
                    : 0

                DisclosureGroup(
                    isExpanded: Binding(
                        get: { expandedCategory == category },
                        set: { expanded in
                            expandedCategory = expanded ? category : nil
                        }
                    )
                ) {
                    ForEach(category.items, id: \.self) { dish in
                        let isDishOn = isCatEnabled && !config.disabledFoodItems.contains(dish)
                        Button {
                            toggleDish(dish, in: category)
                        } label: {
                            HStack {
                                Text(dish)
                                    .foregroundStyle(isDishOn ? .primary : .secondary)
                                Spacer()
                                Image(systemName: isDishOn ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(isDishOn ? Color.accentColor : Color.secondary.opacity(0.45))
                            }
                        }
                        .buttonStyle(.plain)
                    }
                } label: {
                    HStack(spacing: 10) {
                        Toggle(isOn: Binding(
                            get: { isCatEnabled },
                            set: { on in
                                if on {
                                    config.enabledFoodCategories.insert(category)
                                } else {
                                    config.enabledFoodCategories.remove(category)
                                }
                                persist()
                            }
                        )) {
                            HStack(spacing: 8) {
                                Image(systemName: category.symbolName)
                                    .foregroundStyle(isCatEnabled ? Color.accentColor : .secondary)
                                    .frame(width: 20)
                                Text(category.displayName)
                                    .font(.body.weight(.medium))
                                Spacer()
                                Text("\(enabledInCat)/\(category.items.count)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    private func toggleDish(_ dish: String, in category: FoodCategory) {
        if !config.enabledFoodCategories.contains(category) {
            config.enabledFoodCategories.insert(category)
            for item in category.items where item != dish {
                config.disabledFoodItems.insert(item)
            }
            config.disabledFoodItems.remove(dish)
        } else if config.disabledFoodItems.contains(dish) {
            config.disabledFoodItems.remove(dish)
        } else {
            config.disabledFoodItems.insert(dish)
        }
        persist()
    }

    // MARK: - Fate Pool (18 Built-in + Custom)

    @ViewBuilder
    private var fateSections: some View {
        if !config.extraFateItems.isEmpty {
            Section("自定义命运签（\(config.extraFateItems.count)）") {
                ForEach(config.extraFateItems, id: \.self) { item in
                    Text(item)
                }
                .onDelete { offsets in
                    config.extraFateItems.remove(atOffsets: offsets)
                    persist()
                }
            }
        }

        Section("内置命运签（\(DecisionLotteryConfig.defaultFateItems.count) 支）") {
            ForEach(DecisionLotteryConfig.defaultFateItems, id: \.self) { item in
                let isOn = !config.disabledFateItems.contains(item)
                Button {
                    if isOn {
                        config.disabledFateItems.insert(item)
                    } else {
                        config.disabledFateItems.remove(item)
                    }
                    persist()
                } label: {
                    HStack {
                        Text(item)
                            .foregroundStyle(isOn ? .primary : .secondary)
                        Spacer()
                        Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(isOn ? Color.accentColor : Color.secondary.opacity(0.45))
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Custom Unlimited Pool

    @ViewBuilder
    private var customSections: some View {
        Section("已添加选项（\(config.customItems.count) 支，左滑删除）") {
            if config.customItems.isEmpty {
                Text("还没有签文，在上方输入即可添加任意数量选项")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(config.customItems, id: \.self) { item in
                    Text(item)
                }
                .onDelete { offsets in
                    config.customItems.remove(atOffsets: offsets)
                    persist()
                }
            }
        }
    }

    private func persist() {
        lotteryConfigRaw = config.encode()
    }
}
