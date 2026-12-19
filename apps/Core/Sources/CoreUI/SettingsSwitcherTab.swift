import CoreConfig
import DotfilesUI
import SwiftUI

extension SettingsView {
    // MARK: - Switcher

    var switcherTab: some View {
        let theme = model.theme
        let switcherEnabled = model.config.switcher.enabled
        let switcherConflicts = model.conflicts.filter { $0.owners.contains("Window Switcher") }

        return VStack(alignment: .leading, spacing: DotfilesDesignTokens.sectionSpacing) {
            configErrorSection

            cardSection("Cmd+Tab Window Switcher") {
                Toggle(
                    "Enable Per-Window Switcher",
                    isOn: Binding(
                        get: { model.config.switcher.enabled },
                        set: { model.config.switcher.enabled = $0; model.commit() }
                    )
                )
                .toggleStyle(.switch)

                Text("Replace stock Cmd+Tab with a live per-window thumbnail switcher.")
                    .font(.caption)
                    .foregroundStyle(theme.fgMutedColor)
            }

            conflictSection(for: switcherConflicts)
            macOSConflictSection(for: model.switcherMacOSConflicts)

            cardSection("Window Scope") {
                Toggle(
                    "Include Windows on Other macOS Desktops",
                    isOn: Binding(
                        get: { model.config.switcher.includeOtherDesktops },
                        set: { model.config.switcher.includeOtherDesktops = $0; model.commit() }
                    )
                )
                .toggleStyle(.switch)

                cardDivider

                Toggle(
                    "Include Minimized Windows",
                    isOn: Binding(
                        get: { model.config.switcher.includeMinimized },
                        set: { model.config.switcher.includeMinimized = $0; model.commit() }
                    )
                )
                .toggleStyle(.switch)

                cardDivider

                Toggle(
                    "Include Hidden Apps",
                    isOn: Binding(
                        get: { model.config.switcher.includeHidden },
                        set: { model.config.switcher.includeHidden = $0; model.commit() }
                    )
                )
                .toggleStyle(.switch)

                cardDivider

                Toggle(
                    "Include Running Apps Without Open Windows",
                    isOn: Binding(
                        get: { model.config.switcher.includeWindowlessApps },
                        set: { model.config.switcher.includeWindowlessApps = $0; model.commit() }
                    )
                )
                .toggleStyle(.switch)

                cardDivider

                Toggle(
                    "Show App Icons on Cards",
                    isOn: Binding(
                        get: { model.config.switcher.showAppIcons },
                        set: { model.config.switcher.showAppIcons = $0; model.commit() }
                    )
                )
                .toggleStyle(.switch)
            }
            .disabled(!switcherEnabled)

            cardSection("Layout & Card Preview") {
                HStack(alignment: .center, spacing: 10) {
                    Text("Card Preview Width")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(theme.fgOnBg1Color)
                    Spacer(minLength: 8)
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
                    .frame(minWidth: 140, maxWidth: 200)
                    .accessibilityLabel("Card Preview Width")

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
                    .accessibilityLabel("Card Preview Width points")

                    Text("\(model.config.switcher.thumbnailWidth) pt")
                        .font(.system(.callout, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(theme.fgMutedColor)
                        .frame(minWidth: 52, alignment: .trailing)
                }

                cardDivider

                HStack(alignment: .center, spacing: 10) {
                    Text("Max Columns")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(theme.fgOnBg1Color)
                    Spacer(minLength: 8)
                    Text("\(model.config.switcher.maxColumns)")
                        .font(.system(.callout, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(theme.fgMutedColor)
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
                    .accessibilityLabel("Max Columns")
                }

                cardDivider

                switcherLivePreview
            }
            .disabled(!switcherEnabled)
        }
    }

    private var switcherLivePreview: some View {
        let theme = model.theme
        let useOpaqueFallback = reduceTransparency || DotfilesMotion.systemReduceTransparency
        let scaledCardWidth = round(CGFloat(model.config.switcher.thumbnailWidth) * 0.48)
        let previewHeight = round(scaledCardWidth * 0.60)
        let showIcons = model.config.switcher.showAppIcons

        return VStack(alignment: .leading, spacing: 8) {
            Text("Live Preview")
                .font(.caption.weight(.medium))
                .foregroundStyle(theme.fgMutedColor)

            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "macwindow.on.rectangle")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(theme.fgMutedColor)
                    Text("Window Switcher")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(theme.fgOnBgDimColor)
                    Spacer()
                    Text("2 windows")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(theme.fgMutedColor)
                        .monospacedDigit()
                }
                .padding(.horizontal, 4)

                Rectangle()
                    .fill(theme.dividerColor)
                    .frame(height: 1)

                HStack(spacing: 10) {
                    miniSwitcherCard(
                        appName: "Finder",
                        windowTitle: "Developer",
                        symbol: "folder.fill",
                        badgeText: "Space 1",
                        tint: theme.blueColor,
                        width: scaledCardWidth,
                        previewHeight: previewHeight,
                        isSelected: true,
                        showAppIcon: showIcons
                    )

                    miniSwitcherCard(
                        appName: "Terminal",
                        windowTitle: "zsh — Core",
                        symbol: "terminal.fill",
                        badgeText: nil,
                        tint: theme.greenColor,
                        width: scaledCardWidth,
                        previewHeight: previewHeight,
                        isSelected: false,
                        showAppIcon: showIcons
                    )
                }
                .frame(maxWidth: .infinity)
            }
            .padding(12)
            .background {
                if useOpaqueFallback {
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                        .fill(theme.bgDimColor)
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                            .fill(.regularMaterial)
                        RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                            .fill(theme.bgDimColor.opacity(0.72))
                    }
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .strokeBorder(theme.cardBorderColor, lineWidth: useOpaqueFallback ? 1.5 : 1)
            )
            .animation(
                DotfilesMotion.animation(.easeOut(duration: 0.14), reduceMotion: reduceMotion),
                value: model.config.switcher.thumbnailWidth
            )
            .animation(
                DotfilesMotion.animation(.easeOut(duration: 0.14), reduceMotion: reduceMotion),
                value: showIcons
            )
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Switcher card preview, width \(model.config.switcher.thumbnailWidth) points, app icons \(showIcons ? "shown" : "hidden")")
    }

    private func miniSwitcherCard(
        appName: String,
        windowTitle: String,
        symbol: String,
        badgeText: String?,
        tint: Color,
        width: CGFloat,
        previewHeight: CGFloat,
        isSelected: Bool,
        showAppIcon: Bool
    ) -> some View {
        let theme = model.theme

        return VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .topTrailing) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(theme.bgDimColor.opacity(0.75))

                    VStack(alignment: .leading, spacing: 3.5) {
                        HStack(spacing: 3) {
                            Circle().fill(theme.redColor.opacity(0.75)).frame(width: 4, height: 4)
                            Circle().fill(theme.yellowColor.opacity(0.75)).frame(width: 4, height: 4)
                            Circle().fill(theme.greenColor.opacity(0.75)).frame(width: 4, height: 4)
                            Spacer()
                        }
                        RoundedRectangle(cornerRadius: 2)
                            .fill(tint.opacity(0.55))
                            .frame(width: max(24, (width - 24) * 0.55), height: 4.5)
                        RoundedRectangle(cornerRadius: 2)
                            .fill(theme.fgMutedColor.opacity(0.35))
                            .frame(width: max(36, (width - 24) * 0.82), height: 3.5)
                        RoundedRectangle(cornerRadius: 2)
                            .fill(theme.fgSubtleColor.opacity(0.28))
                            .frame(width: max(28, (width - 24) * 0.65), height: 3.5)
                        Spacer(minLength: 0)
                    }
                    .padding(6)
                }

                if let badgeText {
                    Text(badgeText)
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(isSelected ? theme.onAccentColor : theme.fgOnBg1Color)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(isSelected ? theme.accentColor : theme.bg2Color, in: Capsule())
                        .padding(4)
                }
            }
            .frame(width: max(68, width - 10), height: max(40, previewHeight))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(theme.subtleDividerColor, lineWidth: 0.75)
            )

            HStack(spacing: 5) {
                if showAppIcon {
                    Image(systemName: symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(tint)
                        .frame(width: 14, height: 14)
                }

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        if isSelected {
                            Circle()
                                .fill(theme.accentColor)
                                .frame(width: 5, height: 5)
                        }
                        Text(appName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.secondaryButtonForegroundColor(isActive: isSelected))
                            .lineLimit(1)
                    }
                    Text(windowTitle)
                        .font(.caption2)
                        .foregroundStyle(
                            isSelected
                                ? DotfilesContrast.ensureMinContrast(
                                    theme.grey2SRGB,
                                    against: [theme.secondaryButtonFillSRGB(state: .idle, isActive: true)],
                                    blendingToward: theme.secondaryButtonForegroundSRGB(isActive: true)
                                ).swiftUIColor
                                : theme.fgMutedColor
                        )
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(5)
        .frame(width: width)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? theme.secondaryButtonFillColor(state: .idle, isActive: true) : theme.bg1Color)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    isSelected ? theme.accentColor : theme.cardBorderColor,
                    lineWidth: isSelected ? 1.75 : 1
                )
        )
    }
}
