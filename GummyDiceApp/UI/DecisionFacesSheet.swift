import GummyDiceEngine
import SwiftUI

struct DecisionFacesSheet: View {
    @Binding var presetRaw: String
    @Binding var customStored: String
    @Environment(\.dismiss) private var dismiss

    @State private var customDraft: [String] = Array(repeating: "", count: 6)

    private var selectedPreset: DecisionFacePreset {
        DecisionFacePreset(rawValue: presetRaw) ?? .food
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("模板", selection: $presetRaw) {
                        ForEach(DecisionFacePreset.allCases) { preset in
                            Text(preset.displayName).tag(preset.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("6 个面") {
                    if selectedPreset == .custom {
                        ForEach(0..<6, id: \.self) { index in
                            HStack(spacing: 12) {
                                Text("第 \(index + 1) 面")
                                    .foregroundStyle(.secondary)
                                    .frame(width: 56, alignment: .leading)
                                TextField("最多 6 字", text: Binding(
                                    get: { customDraft[index] },
                                    set: { newValue in
                                        let cleaned = String(newValue.replacingOccurrences(of: "\n", with: "").prefix(6))
                                        customDraft[index] = cleaned
                                        customStored = DecisionFacePreset.encodeCustom(customDraft)
                                    }
                                ))
                            }
                        }
                    } else {
                        let presetFaces = selectedPreset.faces(custom: customStored)
                        ForEach(Array(presetFaces.enumerated()), id: \.offset) { index, label in
                            HStack(spacing: 12) {
                                Text("第 \(index + 1) 面")
                                    .foregroundStyle(.secondary)
                                    .frame(width: 56, alignment: .leading)
                                Text(label)
                            }
                        }
                    }
                }
            }
            .navigationTitle("决策骰内容")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            customDraft = DecisionFacePreset.parseCustom(customStored)
        }
    }
}
