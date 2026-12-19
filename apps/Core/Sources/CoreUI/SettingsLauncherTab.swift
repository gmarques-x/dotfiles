import AppKit
import CoreConfig
import DotfilesUI
import SwiftUI
import UniformTypeIdentifiers

extension SettingsView {
    // MARK: - App Launcher

    var launcherTab: some View {
        let theme = model.theme
        let launcherEnabled = model.config.launcher.enabled
        let launcherConflicts = model.conflicts.filter { conflict in
            conflict.owners.contains { $0.hasPrefix("Launcher:") }
        }

        return VStack(alignment: .leading, spacing: DotfilesDesignTokens.sectionSpacing) {
            configErrorSection

            cardSection("App Launcher") {
                Toggle(
                    "Enable App Launcher",
                    isOn: Binding(
                        get: { model.config.launcher.enabled },
                        set: { model.config.launcher.enabled = $0; model.commit() }
                    )
                )
                .toggleStyle(.switch)

                Text("Launch, focus, or hide favorite applications with a single global shortcut.")
                    .font(.caption)
                    .foregroundStyle(theme.fgMutedColor)

                cardDivider

                HStack {
                    Text("Bind any installed application to a Hyper or modifier shortcut.")
                        .font(.callout)
                        .foregroundStyle(theme.fgMutedColor)
                    Spacer()
                    Button {
                        pickApplication()
                    } label: {
                        Label("Add Application…", systemImage: "plus")
                    }
                    .buttonStyle(SuiteButtonStyle(.primary, size: .compact, theme: theme))
                    .disabled(!launcherEnabled)
                }
            }

            conflictSection(for: launcherConflicts)
            macOSConflictSection(for: model.launcherMacOSConflicts)

            cardSection("Application Shortcuts (\(model.config.launcher.bindings.count))") {
                if model.config.launcher.bindings.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "bolt.slash")
                            .font(.title2)
                            .foregroundStyle(theme.fgMutedColor)
                            .accessibilityHidden(true)
                        Text("No App Shortcuts Configured")
                            .font(.headline)
                            .foregroundStyle(theme.fgOnBg1Color)
                        Text("Click Add Application to launch, focus, or hide an app with a single shortcut.")
                            .font(.callout)
                            .foregroundStyle(theme.fgMutedColor)
                            .multilineTextAlignment(.center)
                        Button {
                            pickApplication()
                        } label: {
                            Label("Add Application…", systemImage: "plus")
                        }
                        .buttonStyle(SuiteButtonStyle(.primary, size: .compact, theme: theme))
                        .disabled(!launcherEnabled)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                } else {
                    ForEach(Array(model.config.launcher.bindings.enumerated()), id: \.element.id) { idx, item in
                        if idx > 0 { cardDivider }
                        launcherRow(
                            item: item,
                            binding: model.launcherBinding(id: item.id, fallback: item)
                        )
                        .disabled(!launcherEnabled)
                    }
                }
            }
        }
    }

    private func launcherRow(item: LauncherBinding, binding: Binding<LauncherBinding>) -> some View {
        let theme = model.theme
        let ownerLabel = "Launcher: \(item.appName)"
        let conflict = model.conflict(for: item.shortcut)
        let macOSConflict = model.coreOwnerMacOSConflictDescription(owner: ownerLabel, shortcut: item.shortcut)
        let warningColor = theme.statusForegroundColor(for: .orange)

        return HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.appPath))
                .resizable()
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.appName)
                    .font(.body)
                    .foregroundStyle(theme.fgOnBg1Color)
                    .lineLimit(1)
                    .truncationMode(.tail)

                if let conflict {
                    let others = otherConflictOwners(for: conflict, excluding: ownerLabel)
                    Label("Conflicts with \(others)", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(warningColor)
                        .lineLimit(2)
                } else if let macOSConflict {
                    Label("Conflicts with macOS: \(macOSConflict)", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(warningColor)
                        .lineLimit(2)
                } else if item.shortcut == nil {
                    Text("Click to assign a shortcut")
                        .font(.caption)
                        .foregroundStyle(theme.fgMutedColor)
                }
            }
            .frame(minWidth: 72, alignment: .leading)
            .help("\(item.appPath)\n\(item.bundleIdentifier)")

            Spacer(minLength: 6)

            Toggle("Hide", isOn: binding.toggleHide)
                .toggleStyle(.checkbox)
                .help("Pressing the shortcut while \(item.appName) is already frontmost hides it.")
                .accessibilityLabel("Toggle hide for \(item.appName)")

            ShortcutRecorderView(
                shortcut: binding.shortcut,
                placeholder: "Unassigned",
                actionLabel: item.appName,
                recorderID: SettingsViewModel.launcherRecorderID(for: item.id),
                hasConflict: conflict != nil || macOSConflict != nil,
                keyboardLayout: model.keyboardLayoutSnapshot
            )

            if item.isPersistent {
                Image(systemName: "pin.fill")
                    .font(.caption)
                    .foregroundStyle(theme.fgMutedColor)
                    .frame(
                        minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                        minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                    )
                    .help("\(item.appName) is always available in App Launcher.")
                    .accessibilityLabel("Pinned system application")
            } else {
                Button(role: .destructive) {
                    model.removeLauncherBinding(id: item.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.callout)
                        .foregroundStyle(theme.statusForegroundColor(for: .red))
                        .frame(
                            minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                            minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(SuiteButtonStyle(.ghost, size: .compact, theme: theme))
                .help("Remove \(item.appName)")
                .accessibilityLabel("Remove \(item.appName)")
            }
        }
    }

    private func pickApplication() {
        ShortcutRecordingCoordinator.shared.cancelActiveRecording()
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let bundle = Bundle(url: url)
        let bundleID = bundle?.bundleIdentifier ?? url.deletingPathExtension().lastPathComponent
        let name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent

        if model.config.launcher.bindings.contains(where: { $0.bundleIdentifier == bundleID }) {
            let msg = "\(name) is already in App Launcher."
            model.lastStatusMessage = msg
            model.onShowNotice?(msg)
            return
        }

        let suggestedShortcut = suggestUnusedHyperShortcut(forAppName: name)
        let binding = LauncherBinding(
            shortcut: suggestedShortcut,
            bundleIdentifier: bundleID,
            appPath: url.path,
            appName: name,
            toggleHide: true
        )
        model.config.launcher.bindings.append(binding)
        model.commit()
    }

    private func suggestUnusedHyperShortcut(forAppName appName: String) -> KeyShortcut? {
        var usedShortcuts = Set(model.config.windows.shortcuts.values)
        for existing in model.config.launcher.bindings {
            if let sc = existing.shortcut {
                usedShortcuts.insert(sc)
            }
        }

        guard let initial = appName.lowercased().first(where: { $0 >= "a" && $0 <= "z" }) else {
            return nil
        }

        if let candidate = KeyShortcut(string: "hyper+\(initial)"),
           !usedShortcuts.contains(candidate) {
            return candidate
        }
        return nil
    }
}
