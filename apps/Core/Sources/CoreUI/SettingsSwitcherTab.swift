import CoreConfig
import SwiftUI

extension SettingsView {
    // MARK: - Switcher

    var switcherTab: some View {
        let switcherEnabled = model.config.switcher.enabled
        let switcherConflicts = model.conflicts.filter { $0.owners.contains("Window Switcher") }

        return Form {
            configErrorSection

            Section("Cmd+Tab Window Switcher") {
                Toggle(
                    "Enable Per-Window Switcher",
                    isOn: Binding(
                        get: { model.config.switcher.enabled },
                        set: { model.config.switcher.enabled = $0; model.commit() }
                    )
                )

                Text("Replace stock Cmd+Tab with a live per-window thumbnail switcher.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            conflictSection(for: switcherConflicts)
            macOSConflictSection(for: model.switcherMacOSConflicts)

            Section("Window Scope") {
                Toggle(
                    "Include Windows on Other macOS Desktops",
                    isOn: Binding(
                        get: { model.config.switcher.includeOtherDesktops },
                        set: { model.config.switcher.includeOtherDesktops = $0; model.commit() }
                    )
                )

                Toggle(
                    "Include Minimized Windows",
                    isOn: Binding(
                        get: { model.config.switcher.includeMinimized },
                        set: { model.config.switcher.includeMinimized = $0; model.commit() }
                    )
                )

                Toggle(
                    "Include Hidden Apps",
                    isOn: Binding(
                        get: { model.config.switcher.includeHidden },
                        set: { model.config.switcher.includeHidden = $0; model.commit() }
                    )
                )

                Toggle(
                    "Include Running Apps Without Open Windows",
                    isOn: Binding(
                        get: { model.config.switcher.includeWindowlessApps },
                        set: { model.config.switcher.includeWindowlessApps = $0; model.commit() }
                    )
                )

                Toggle(
                    "Show App Icons on Cards",
                    isOn: Binding(
                        get: { model.config.switcher.showAppIcons },
                        set: { model.config.switcher.showAppIcons = $0; model.commit() }
                    )
                )
            }
            .disabled(!switcherEnabled)

            Section("Layout & Card Preview") {
                LabeledContent("Card Preview Width") {
                    HStack(spacing: 10) {
                        Slider(
                            value: Binding(
                                get: { Double(model.config.switcher.thumbnailWidth) },
                                set: { newVal in
                                    let clamped = SwitcherConfig.clampThumbnailWidth(Int(newVal.rounded()))
                                    if model.config.switcher.thumbnailWidth != clamped {
                                        model.config.switcher.thumbnailWidth = clamped
                                        model.commitDebounced()
                                    }
                                }
                            ),
                            in: 180...360,
                            step: 10
                        )
                        .frame(minWidth: 140)

                        Stepper(
                            "",
                            value: Binding(
                                get: { model.config.switcher.thumbnailWidth },
                                set: { newVal in
                                    let clamped = SwitcherConfig.clampThumbnailWidth(newVal)
                                    if model.config.switcher.thumbnailWidth != clamped {
                                        model.config.switcher.thumbnailWidth = clamped
                                        model.commit()
                                    }
                                }
                            ),
                            in: 180...360,
                            step: 10
                        )
                        .labelsHidden()

                        Text("\(model.config.switcher.thumbnailWidth) pt")
                            .font(.system(.callout, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 52, alignment: .trailing)
                    }
                }

                LabeledContent("Max Columns") {
                    HStack(spacing: 8) {
                        Text("\(model.config.switcher.maxColumns)")
                            .font(.system(.callout, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 24, alignment: .trailing)
                        Stepper(
                            "",
                            value: Binding(
                                get: { model.config.switcher.maxColumns },
                                set: { newVal in
                                    let clamped = min(max(newVal, 3), 8)
                                    if model.config.switcher.maxColumns != clamped {
                                        model.config.switcher.maxColumns = clamped
                                        model.commit()
                                    }
                                }
                            ),
                            in: 3...8,
                            step: 1
                        )
                        .labelsHidden()
                    }
                }

                switcherLivePreview
            }
            .disabled(!switcherEnabled)
        }
        .formStyle(.grouped)
    }

    private var switcherLivePreview: some View {
        let scaledCardWidth = round(CGFloat(model.config.switcher.thumbnailWidth) * 0.48)
        let previewHeight = round(scaledCardWidth * 0.60)
        let showIcons = model.config.switcher.showAppIcons

        return VStack(alignment: .leading, spacing: 8) {
            Text("Live Preview")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                miniSwitcherCard(
                    appName: "Finder",
                    windowTitle: "Developer",
                    symbol: "folder.fill",
                    tint: .blue,
                    width: scaledCardWidth,
                    previewHeight: previewHeight,
                    isSelected: true,
                    showAppIcon: showIcons
                )

                miniSwitcherCard(
                    appName: "Terminal",
                    windowTitle: "zsh — Core",
                    symbol: "terminal.fill",
                    tint: .green,
                    width: scaledCardWidth,
                    previewHeight: previewHeight,
                    isSelected: false,
                    showAppIcon: showIcons
                )
            }
            .frame(maxWidth: .infinity)
            .padding(12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            )
            .animation(.easeOut(duration: 0.14), value: model.config.switcher.thumbnailWidth)
            .animation(.easeOut(duration: 0.14), value: showIcons)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Switcher card preview, width \(model.config.switcher.thumbnailWidth) points, app icons \(showIcons ? "shown" : "hidden")")
    }

    private func miniSwitcherCard(
        appName: String,
        windowTitle: String,
        symbol: String,
        tint: Color,
        width: CGFloat,
        previewHeight: CGFloat,
        isSelected: Bool,
        showAppIcon: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))

                VStack(alignment: .leading, spacing: 3.5) {
                    HStack(spacing: 3) {
                        Circle().fill(Color.red.opacity(0.65)).frame(width: 4, height: 4)
                        Circle().fill(Color.yellow.opacity(0.65)).frame(width: 4, height: 4)
                        Circle().fill(Color.green.opacity(0.65)).frame(width: 4, height: 4)
                        Spacer()
                    }
                    RoundedRectangle(cornerRadius: 2)
                        .fill(tint.opacity(0.45))
                        .frame(width: max(24, (width - 24) * 0.55), height: 4.5)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.secondary.opacity(0.32))
                        .frame(width: max(36, (width - 24) * 0.82), height: 3.5)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.secondary.opacity(0.22))
                        .frame(width: max(28, (width - 24) * 0.65), height: 3.5)
                    Spacer(minLength: 0)
                }
                .padding(6)
            }
            .frame(width: max(68, width - 10), height: max(40, previewHeight))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
            )

            HStack(spacing: 5) {
                if showAppIcon {
                    Image(systemName: symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(tint)
                        .frame(width: 14, height: 14)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(appName)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Text(windowTitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(5)
        .frame(width: width)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? model.theme.accentColor.opacity(0.18) : Color.primary.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    isSelected ? model.theme.accentColor : Color.primary.opacity(0.12),
                    lineWidth: isSelected ? 1.75 : 1
                )
        )
    }
}
