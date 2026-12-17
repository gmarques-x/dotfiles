import AppKit
import CoreConfig
import SwiftUI

extension SettingsView {
    // MARK: - General

    var generalTab: some View {
        Form {
            configErrorSection

            Section("Startup") {
                Toggle(
                    "Launch at Login",
                    isOn: Binding(
                        get: { model.config.general.launchAtLogin },
                        set: { model.onToggleLaunchAtLogin?($0) }
                    )
                )

                Text("Start Core automatically when you sign in to macOS.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Shortcut Conflicts") {
                Toggle(
                    "Automatically disable conflicting macOS shortcuts",
                    isOn: Binding(
                        get: { model.config.general.autoDisableConflictingMacOSShortcuts },
                        set: {
                            model.config.general.autoDisableConflictingMacOSShortcuts = $0
                            model.commit()
                        }
                    )
                )

                Text("Automatically disables macOS symbolic shortcuts that collide with Core and restores them cleanly on quit.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if !model.disabledMacOSShortcuts.isEmpty {
                    let count = model.disabledMacOSShortcuts.count
                    let names = model.disabledMacOSShortcuts.map(\.systemName).joined(separator: ", ")

                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(count) conflicting macOS \(count == 1 ? "shortcut" : "shortcuts") disabled")
                                .font(.callout.weight(.medium))
                            Text(names)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Button("Restore Disabled Shortcuts") {
                            model.onReenableAllMacOSShortcuts?()
                        }
                        .buttonStyle(.bordered)
                    }
                } else if !model.macOSConflicts.isEmpty {
                    let count = model.macOSConflicts.count
                    HStack(alignment: .center, spacing: 10) {
                        Label(
                            "\(count) macOS shortcut \(count == 1 ? "conflict" : "conflicts") detected",
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(.callout)
                        .foregroundStyle(.orange)
                        Spacer(minLength: 8)
                        Button("Disable Conflicting Shortcuts") {
                            model.onDisableMacOSShortcuts?(Set(model.macOSConflicts.map(\.symbolicID)))
                        }
                        .buttonStyle(.bordered)
                    }
                } else {
                    Text("No conflicting macOS shortcuts are currently disabled.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Modules") {
                Toggle(
                    "Hyperkey (Caps Lock → ⌃⌥⇧⌘)",
                    isOn: Binding(
                        get: { model.config.hyperkey.enabled },
                        set: { model.config.hyperkey.enabled = $0; model.commit() }
                    )
                )

                Toggle(
                    "Window Manager",
                    isOn: Binding(
                        get: { model.config.windows.enabled },
                        set: { model.config.windows.enabled = $0; model.commit() }
                    )
                )

                Toggle(
                    "App Launcher",
                    isOn: Binding(
                        get: { model.config.launcher.enabled },
                        set: { model.config.launcher.enabled = $0; model.commit() }
                    )
                )

                Toggle(
                    "Window Switcher (⌘Tab)",
                    isOn: Binding(
                        get: { model.config.switcher.enabled },
                        set: { model.config.switcher.enabled = $0; model.commit() }
                    )
                )

                if !model.permissions.canRunEventTap {
                    HStack(spacing: 10) {
                        Label(
                            "Grant Accessibility permission to activate modules.",
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(.callout)
                        .foregroundStyle(.orange)
                        Spacer()
                        Button("Permissions") {
                            model.selectedTab = .permissions
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }

            Section("Configuration") {
                LabeledContent("Config File") {
                    Text(prettyPath(model.configPath))
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .multilineTextAlignment(.trailing)
                }

                HStack(spacing: 8) {
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: model.configPath)])
                    }
                    .buttonStyle(.bordered)

                    Button("Open Config") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: model.configPath))
                    }
                    .buttonStyle(.bordered)

                    Button("Reload") {
                        model.onReloadConfig?()
                    }
                    .buttonStyle(.bordered)

                    Spacer(minLength: 8)

                    Button("Reset to Defaults…", role: .destructive) {
                        model.showResetConfirmation = true
                    }
                    .buttonStyle(.bordered)
                }
            }

            if let msg = model.lastStatusMessage {
                Section("Status") {
                    Text(msg)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .formStyle(.grouped)
    }
}
