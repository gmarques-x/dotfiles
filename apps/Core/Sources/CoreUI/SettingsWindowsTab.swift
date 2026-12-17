import AppKit
import CoreConfig
import CoreWindows
import SwiftUI

extension SettingsView {
    // MARK: - Windows

    var windowsTab: some View {
        let windowsEnabled = model.config.windows.enabled
        let query = model.actionSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let needsMoveWindowConfig = model.needsMoveWindowSpaceConfig
        let windowConflicts = model.conflicts.filter { conflict in
            conflict.owners.contains { $0.hasPrefix("Window:") }
        }

        let filteredCategories = WindowActionCategory.allCases.compactMap { category -> (WindowActionCategory, [WindowAction])? in
            let actions = category.actions.filter { action in
                query.isEmpty
                    || action.displayName.localizedCaseInsensitiveContains(query)
                    || category.displayName.localizedCaseInsensitiveContains(query)
            }
            return actions.isEmpty ? nil : (category, actions)
        }

        return Form {
            configErrorSection

            Section("Behavior") {
                Toggle(
                    "Enable Window Manager",
                    isOn: Binding(
                        get: { model.config.windows.enabled },
                        set: { model.config.windows.enabled = $0; model.commit() }
                    )
                )

                Toggle(
                    "Drag-to-Snap at Screen Edges",
                    isOn: Binding(
                        get: { model.config.windows.dragSnapEnabled },
                        set: { model.config.windows.dragSnapEnabled = $0; model.commit() }
                    )
                )
                .disabled(!windowsEnabled)

                LabeledContent("Window Gap") {
                    HStack(spacing: 8) {
                        Text("\(model.config.windows.gapPx) px")
                            .font(.system(.callout, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 46, alignment: .trailing)
                        Stepper(
                            "",
                            value: Binding(
                                get: { model.config.windows.gapPx },
                                set: { newVal in
                                    let clamped = WindowsConfig.clampGapPx(newVal)
                                    if model.config.windows.gapPx != clamped {
                                        model.config.windows.gapPx = clamped
                                        model.commit()
                                    }
                                }
                            ),
                            in: 0...64,
                            step: 2
                        )
                        .labelsHidden()
                    }
                }
                .disabled(!windowsEnabled)
            }

            Section("macOS Desktops") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: needsMoveWindowConfig ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(needsMoveWindowConfig ? .orange : .green)
                            .padding(.top, 1)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(
                                needsMoveWindowConfig
                                    ? "Move Window to Previous / Next Desktop needs macOS Space shortcuts enabled."
                                    : "Move Window to Previous / Next Desktop is ready."
                            )
                            .font(.callout.weight(.medium))

                            Text("Uses macOS Space shortcuts directly, or a background helper if Move Left / Right a Space is unassigned.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    HStack(spacing: 8) {
                        if needsMoveWindowConfig {
                            Button("Configure Automatically") {
                                model.onEnableMissionControlSpaceShortcuts?()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }

                        Button("Open Keyboard Shortcuts") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("Refresh") {
                            model.refreshMissionControlStatus()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(.vertical, 2)
            }

            conflictSection(for: windowConflicts)
            macOSConflictSection(for: model.windowMacOSConflicts)

            Section {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Filter window actions…", text: $model.actionSearchText)
                        .textFieldStyle(.plain)
                        .accessibilityLabel("Filter window actions")
                    if !model.actionSearchText.isEmpty {
                        Button {
                            model.actionSearchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Clear filter")
                    }
                }

                LabeledContent("Keyboard Layout") {
                    Text(model.keyboardLayoutName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if filteredCategories.isEmpty {
                Section {
                    ContentUnavailableView(
                        "No Matching Actions",
                        systemImage: "magnifyingglass",
                        description: Text("No window or desktop actions match \"\(query)\".")
                    )
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
            } else {
                ForEach(filteredCategories, id: \.0.id) { category, actions in
                    let isCollapsed = query.isEmpty && model.collapsedCategories.contains(category)

                    Section {
                        if !isCollapsed {
                            ForEach(actions, id: \.self) { action in
                                windowActionRow(action)
                                    .disabled(!windowsEnabled)
                            }
                        }
                    } header: {
                        HStack {
                            Button {
                                guard query.isEmpty else { return }
                                withAnimation(.easeOut(duration: 0.14)) {
                                    if model.collapsedCategories.contains(category) {
                                        model.collapsedCategories.remove(category)
                                    } else {
                                        model.collapsedCategories.insert(category)
                                    }
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    if query.isEmpty {
                                        Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(category.displayName)
                                }
                            }
                            .buttonStyle(.plain)
                            Spacer()
                            Text("\(actions.count)")
                                .font(.caption2.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func windowActionRow(_ action: WindowAction) -> some View {
        let assignedShortcut = model.config.windows.shortcuts[action]
        let ownerLabel = "Window: \(action.displayName)"
        let conflict = model.conflict(for: assignedShortcut)
        let macOSConflict = model.coreOwnerMacOSConflictDescription(owner: ownerLabel, shortcut: assignedShortcut)
        let missingMissionControl = model.config.windows.enabled
            && (action == .previousDesktop || action == .nextDesktop)
            && assignedShortcut != nil
            && !model.isMissionControlEnabled(for: action)

        return HStack(alignment: .center, spacing: 10) {
            SnapGlyphView(action: action)

            VStack(alignment: .leading, spacing: 2) {
                Text(action.displayName)
                    .font(.body)

                if let conflict {
                    let others = otherConflictOwners(for: conflict, excluding: ownerLabel)
                    Label("Conflicts with \(others)", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                if let macOSConflict {
                    Label("Conflicts with macOS: \(macOSConflict)", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                if missingMissionControl {
                    Label("Disabled in macOS Keyboard Shortcuts", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            Spacer(minLength: 8)

            ShortcutRecorderView(
                shortcut: Binding(
                    get: { model.config.windows.shortcuts[action] },
                    set: { newShortcut in
                        if let newShortcut {
                            model.config.windows.shortcuts[action] = newShortcut
                        } else {
                            model.config.windows.shortcuts.removeValue(forKey: action)
                        }
                        model.commit()
                    }
                ),
                placeholder: "Unassigned",
                actionLabel: action.displayName,
                recorderID: "window.\(action.rawValue)",
                hasConflict: conflict != nil || macOSConflict != nil,
                keyboardLayout: model.keyboardLayoutSnapshot
            )
        }
    }
}
