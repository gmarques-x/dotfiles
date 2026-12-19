import AppKit
import CoreThemes
import DotfilesUI
import SwiftUI

/// Modal sheet for previewing, naming, and tweaking a theme synthesized from a dropped wallpaper.
public struct CreateThemeSheet: View {
    @Bindable var model: ThemesViewModel
    let draft: CreateThemeDraft

    public init(model: ThemesViewModel, draft: CreateThemeDraft) {
        self.model = model
        self.draft = draft
    }

    private var activeDraft: CreateThemeDraft {
        model.createDraft ?? draft
    }

    private var entry: ThemeEntry {
        activeDraft.extracted.entry
    }

    public var body: some View {
        let theme = model.theme
        let currentDraft = activeDraft
        let _ = WallpaperThumbnailCache.shared.revision
        let previewThumb = WallpaperThumbnailCache.shared.cachedImage(
            for: currentDraft.sourceImageURL,
            maxPixelSize: 640
        )
        let trimmedName = currentDraft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let isNameEmpty = trimmedName.isEmpty
        let liveSlugID = model.previewCustomThemeID(for: currentDraft.name)

        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Create Theme from Wallpaper")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(theme.fgOnBgColor)
                    Text("Palette synthesized locally in OKLCH with WCAG contrast verification.")
                        .font(.caption)
                        .foregroundStyle(theme.fgMutedColor)
                }
                Spacer()
                if model.isUpdatingDraft {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Updating palette preview")
                }
            }

            HStack(alignment: .top, spacing: 16) {
                Color.clear
                    .frame(width: 240, height: 135)
                    .overlay {
                        if let img = previewThumb {
                            Image(nsImage: img)
                                .resizable()
                                .scaledToFill()
                                .allowsHitTesting(false)
                        } else {
                            Rectangle()
                                .fill(ThemesViewModel.color(fromHex: entry.bg))
                                .allowsHitTesting(false)
                        }
                    }
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                            .stroke(theme.cardBorderColor, lineWidth: 1)
                            .allowsHitTesting(false)
                    )
                    .task(id: currentDraft.sourceImageURL) {
                        WallpaperThumbnailCache.shared.loadImage(for: currentDraft.sourceImageURL, maxPixelSize: 640)
                    }

                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Theme Name")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(theme.fgMutedColor)
                        TextField("Theme name", text: Binding(
                            get: { model.createDraft?.name ?? draft.name },
                            set: { model.updateDraftName($0) }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Theme name")
                        .disabled(model.isSavingDraft)

                        if isNameEmpty {
                            Text("Enter a theme name to save.")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(theme.statusForegroundColor(for: .orange))
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Appearance")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(theme.fgMutedColor)
                        Picker("Appearance", selection: Binding(
                            get: { model.createDraft?.mode ?? draft.mode },
                            set: { model.updateDraftAsync(mode: $0) }
                        )) {
                            Text("Dark").tag(ThemeMode.dark)
                            Text("Light").tag(ThemeMode.light)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .accessibilityLabel("Appearance mode")
                        .disabled(model.isSavingDraft)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Primary Accent")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(theme.fgMutedColor)
                        HStack(spacing: 6) {
                            ForEach(ThemeAccent.allCases) { accent in
                                let isSelected = currentDraft.activeAccent == accent
                                let accentHex = entry.hex(for: accent)
                                let accentSRGB = SRGBColor(hex: accentHex) ?? .black
                                let checkInk = DotfilesContrast.bestInk(
                                    on: accentSRGB,
                                    preferredDarkInk: currentDraft.mode == .dark ? SRGBColor(hex: entry.bgDim) : nil
                                )

                                Button {
                                    model.updateDraftAsync(accentOverride: accent)
                                } label: {
                                    ZStack {
                                        Circle()
                                            .fill(ThemesViewModel.color(fromHex: accentHex))
                                            .frame(width: 26, height: 26)
                                        if isSelected {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 10, weight: .bold))
                                                .foregroundStyle(checkInk.swiftUIColor)
                                        }
                                    }
                                    .frame(width: 28, height: 28)
                                    .overlay(
                                        Circle()
                                            .stroke(isSelected ? theme.fgOnBgColor : theme.cardBorderColor, lineWidth: isSelected ? 2 : 1)
                                            .frame(width: 26, height: 26)
                                    )
                                }
                                .buttonStyle(AccentDotButtonStyle(theme: theme))
                                .disabled(model.isSavingDraft)
                                .help(accent.label)
                                .accessibilityLabel("\(accent.label) accent")
                                .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Live Mini Terminal + UI Preview rendered in the extracted palette
            let badgeBg = SRGBColor(hex: entry.accentHex) ?? .black
            let badgeInk = DotfilesContrast.bestInk(
                on: badgeBg,
                preferredDarkInk: currentDraft.mode == .dark ? SRGBColor(hex: entry.bgDim) : nil
            )

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Circle().fill(ThemesViewModel.color(fromHex: entry.red)).frame(width: 9, height: 9)
                    Circle().fill(ThemesViewModel.color(fromHex: entry.yellow)).frame(width: 9, height: 9)
                    Circle().fill(ThemesViewModel.color(fromHex: entry.green)).frame(width: 9, height: 9)
                    Text(trimmedName.isEmpty ? "Custom Theme" : trimmedName)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(ThemesViewModel.color(fromHex: entry.fg))
                    Spacer()
                    Text(currentDraft.mode.label.uppercased())
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(ThemesViewModel.color(fromHex: entry.accentHex))
                        .foregroundStyle(badgeInk.swiftUIColor)
                        .clipShape(Capsule())
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(ThemesViewModel.color(fromHex: entry.bgDim))

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text("❯")
                            .foregroundStyle(ThemesViewModel.color(fromHex: entry.accentHex))
                        Text("themes")
                            .foregroundStyle(ThemesViewModel.color(fromHex: entry.green))
                        Text(liveSlugID)
                            .foregroundStyle(ThemesViewModel.color(fromHex: entry.aqua))
                        Text("--apply")
                            .foregroundStyle(ThemesViewModel.color(fromHex: entry.blue))
                    }
                    .font(.system(.caption, design: .monospaced))

                    HStack(spacing: 6) {
                        ForEach(Array(entry.previewSwatches.enumerated()), id: \.offset) { _, hex in
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(ThemesViewModel.color(fromHex: hex))
                                .frame(height: 18)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .stroke(ThemesViewModel.color(fromHex: entry.bg3), lineWidth: 0.5)
                                )
                                .help(hex)
                        }
                    }
                }
                .padding(12)
                .background(ThemesViewModel.color(fromHex: entry.bg))
            }
            .clipShape(RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .stroke(ThemesViewModel.color(fromHex: entry.bg3), lineWidth: 1)
            )

            if let errorMessage = model.draftErrorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.octagon.fill")
                        .foregroundStyle(theme.statusForegroundColor(for: .red))
                        .accessibilityHidden(true)
                    Text(errorMessage)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(theme.statusForegroundColor(for: .red))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                        .fill(theme.redColor.opacity(0.14))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                        .strokeBorder(theme.redColor.opacity(0.45), lineWidth: 1)
                )
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    model.dismissCreateDraft()
                }
                .buttonStyle(SuiteButtonStyle(.secondary, size: .regular, theme: theme))
                .keyboardShortcut(.cancelAction)
                .disabled(model.isSavingDraft)

                Button {
                    model.saveDraftAndApply()
                } label: {
                    if model.isSavingDraft {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Saving…")
                        }
                    } else {
                        Text("Save & Apply")
                    }
                }
                .buttonStyle(SuiteButtonStyle(.primary, size: .regular, theme: theme))
                .keyboardShortcut(.defaultAction)
                .disabled(isNameEmpty || model.isSavingDraft || model.isUpdatingDraft)
            }
        }
        .padding(22)
        .frame(width: 560)
        .background(theme.bgColor)
        .environment(\.dotfilesTheme, theme)
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.accentColor)
    }
}

private struct AccentDotButtonStyle: ButtonStyle {
    let theme: DotfilesThemePalette

    func makeBody(configuration: Configuration) -> some View {
        AccentDotBody(configuration: configuration, theme: theme)
    }

    private struct AccentDotBody: View {
        let configuration: ButtonStyle.Configuration
        let theme: DotfilesThemePalette
        @Environment(\.isFocused) private var isFocused
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .scaleEffect(configuration.isPressed && isEnabled ? 0.92 : 1.0)
                .overlay(
                    Circle()
                        .stroke(
                            isFocused && isEnabled ? theme.accentColor : Color.clear,
                            lineWidth: DotfilesDesignTokens.focusRingWidth
                        )
                )
                .contentShape(Circle())
        }
    }
}
