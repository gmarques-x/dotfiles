import CoreConfig
import SwiftUI

extension SettingsView {
    // MARK: - Hyperkey

    var hyperkeyTab: some View {
        let enabled = model.config.hyperkey.enabled

        return Form {
            configErrorSection

            Section("Caps Lock → Hyper (⌃⌥⇧⌘)") {
                Toggle(
                    "Enable Hyperkey",
                    isOn: Binding(
                        get: { model.config.hyperkey.enabled },
                        set: { model.config.hyperkey.enabled = $0; model.commit() }
                    )
                )

                Text("Hold Caps Lock to emit ⌃⌥⇧⌘ without triggering Caps Lock.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Picker(
                    "Quick Tap Action",
                    selection: Binding(
                        get: { model.config.hyperkey.quickTapAction },
                        set: { model.config.hyperkey.quickTapAction = $0; model.commit() }
                    )
                ) {
                    ForEach(QuickTapAction.allCases, id: \.self) { action in
                        Text(action.displayName).tag(action)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(!enabled)

                LabeledContent("Quick Tap Threshold") {
                    HStack(spacing: 10) {
                        Slider(
                            value: Binding(
                                get: { Double(model.config.hyperkey.quickTapThresholdMs) },
                                set: { newVal in
                                    let clamped = HyperkeyConfig.clampQuickTapThreshold(Int(newVal.rounded()))
                                    if model.config.hyperkey.quickTapThresholdMs != clamped {
                                        model.config.hyperkey.quickTapThresholdMs = clamped
                                        model.commitDebounced()
                                    }
                                }
                            ),
                            in: 100...400,
                            step: 10
                        )
                        .frame(minWidth: 140)

                        Stepper(
                            "",
                            value: Binding(
                                get: { model.config.hyperkey.quickTapThresholdMs },
                                set: { newVal in
                                    let clamped = HyperkeyConfig.clampQuickTapThreshold(newVal)
                                    if model.config.hyperkey.quickTapThresholdMs != clamped {
                                        model.config.hyperkey.quickTapThresholdMs = clamped
                                        model.commit()
                                    }
                                }
                            ),
                            in: 100...400,
                            step: 10
                        )
                        .labelsHidden()

                        Text("\(model.config.hyperkey.quickTapThresholdMs) ms")
                            .font(.system(.callout, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 56, alignment: .trailing)
                    }
                }
                .disabled(!enabled)
            }

            Section {
                Label {
                    Text("Remaps Caps Lock so holding it acts as ⌃⌥⇧⌘ (Hyper) without triggering the Caps Lock light or delay. Normal Caps Lock behavior is automatically restored whenever Core closes.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "info.circle")
                        .foregroundStyle(model.theme.accentColor)
                }
            }
        }
        .formStyle(.grouped)
    }
}
