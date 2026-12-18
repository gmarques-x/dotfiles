import AppKit
import CoreThemes
import SwiftUI

/// Modal sheet for previewing, naming, and tweaking a theme synthesized from a dropped wallpaper.
public struct CreateThemeSheet: View {
    @Bindable var model: ThemesViewModel
    let draft: CreateThemeDraft

    public init(model: ThemesViewModel, draft: CreateThemeDraft) {
        self.model = model
        self.draft = draft
    }

    private var entry: ThemeEntry { draft.extracted.entry }

    public var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Create Theme from Wallpaper")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(model.theme.fgColor)
                    Text("Palette synthesized locally in OKLCH with WCAG contrast verification.")
                        .font(.caption)
                        .foregroundStyle(model.theme.grey2Color)
                }
                Spacer()
            }

            HStack(alignment: .top, spacing: 16) {
                // Wallpaper preview
                Color.clear
                    .frame(width: 240, height: 135)
                    .overlay {
                        if let img = WallpaperThumbnailCache.shared.image(for: draft.sourceImageURL, maxPixelSize: 640) {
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
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(model.theme.bg3Color.opacity(0.6), lineWidth: 1)
                            .allowsHitTesting(false)
                    )

                // Name, Mode & Accent controls
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Theme Name")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(model.theme.grey2Color)
                        TextField("Theme name", text: Binding(
                            get: { model.createDraft?.name ?? draft.name },
                            set: { model.createDraft?.name = $0 }
                        ))
                        .textFieldStyle(.roundedBorder)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Appearance")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(model.theme.grey2Color)
                        Picker("Appearance", selection: Binding(
                            get: { model.createDraft?.mode ?? draft.mode },
                            set: { model.updateDraft(mode: $0) }
                        )) {
                            Text("Dark").tag(ThemeMode.dark)
                            Text("Light").tag(ThemeMode.light)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Primary Accent")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(model.theme.grey2Color)
                        HStack(spacing: 8) {
                            ForEach(ThemeAccent.allCases) { accent in
                                let isSelected = draft.activeAccent == accent
                                Button {
                                    model.updateDraft(accentOverride: accent)
                                } label: {
                                    Circle()
                                        .fill(ThemesViewModel.color(fromHex: entry.hex(for: accent)))
                                        .frame(width: 20, height: 20)
                                        .overlay(
                                            Circle()
                                                .stroke(model.theme.fgColor, lineWidth: isSelected ? 2 : 0)
                                                .padding(-2)
                                        )
                                }
                                .buttonStyle(.plain)
                                .help(accent.label)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Live Mini Terminal + UI Preview rendered in the extracted palette
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Circle().fill(ThemesViewModel.color(fromHex: entry.red)).frame(width: 9, height: 9)
                    Circle().fill(ThemesViewModel.color(fromHex: entry.yellow)).frame(width: 9, height: 9)
                    Circle().fill(ThemesViewModel.color(fromHex: entry.green)).frame(width: 9, height: 9)
                    Text(draft.name.isEmpty ? "Custom Theme" : draft.name)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(ThemesViewModel.color(fromHex: entry.grey2))
                    Spacer()
                    Text(draft.mode.label.uppercased())
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(ThemesViewModel.color(fromHex: entry.accentHex))
                        .foregroundStyle(ThemesViewModel.color(fromHex: draft.mode == .dark ? entry.bgDim : entry.bg))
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
                        Text(draft.extracted.entry.id)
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
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(ThemesViewModel.color(fromHex: entry.bg3), lineWidth: 1)
            )

            HStack {
                Spacer()
                Button("Cancel") {
                    model.createDraft = nil
                }
                .keyboardShortcut(.cancelAction)

                Button("Save & Apply") {
                    model.saveDraftAndApply()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 560)
        .background(model.theme.bgColor)
        .preferredColorScheme(model.theme.colorScheme)
        .tint(model.theme.accentColor)
    }
}
