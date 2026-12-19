import CoreConfig
import DotfilesUI
import SwiftUI

extension SettingsView {
    // MARK: - Hyperkey

    var hyperkeyTab: some View {
        let theme = model.theme
        let enabled = model.config.hyperkey.enabled

        return VStack(alignment: .leading, spacing: DotfilesDesignTokens.sectionSpacing) {
            configErrorSection

            cardSection("Caps Lock → Hyper (⌃⌥⇧⌘)") {
                Toggle(
                    "Enable Hyperkey",
                    isOn: Binding(
                        get: { model.config.hyperkey.enabled },
                        set: { model.config.hyperkey.enabled = $0; model.commit() }
                    )
                )
                .toggleStyle(.switch)

                Text("Hold Caps Lock to emit ⌃⌥⇧⌘ without triggering Caps Lock.")
                    .font(.caption)
                    .foregroundStyle(theme.fgMutedColor)

                cardDivider

                HStack(alignment: .center, spacing: 12) {
                    Text("Quick Tap Action")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(theme.fgOnBg1Color)
                    Spacer(minLength: 8)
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
                    .labelsHidden()
                    .frame(maxWidth: 280)
                    .disabled(!enabled)
                    .accessibilityLabel("Quick Tap Action")
                }

                cardDivider

                HStack(alignment: .center, spacing: 10) {
                    Text("Quick Tap Threshold")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(theme.fgOnBg1Color)
                    Spacer(minLength: 8)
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
                    .frame(minWidth: 140, maxWidth: 200)
                    .accessibilityLabel("Quick Tap Threshold")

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
                    .accessibilityLabel("Quick Tap Threshold milliseconds")

                    Text("\(model.config.hyperkey.quickTapThresholdMs) ms")
                        .font(.system(.callout, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(theme.fgMutedColor)
                        .frame(minWidth: 56, alignment: .trailing)
                }
                .disabled(!enabled)
            }

            cardSection {
                Label {
                    Text("Remaps Caps Lock so holding it acts as ⌃⌥⇧⌘ (Hyper) without triggering the Caps Lock light or delay. Normal Caps Lock behavior is automatically restored whenever Core closes.")
                        .font(.callout)
                        .foregroundStyle(theme.fgMutedColor)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "info.circle")
                        .foregroundStyle(theme.accentForegroundColor)
                }
            }
        }
    }
}
