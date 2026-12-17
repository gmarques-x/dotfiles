import AppKit
import CoreConfig
import CoreWindows
import SwiftUI

public enum SettingsTab: String, CaseIterable, Identifiable, Hashable, Sendable {
    case general
    case hyperkey
    case windows
    case launcher
    case switcher
    case permissions

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .general: return "General"
        case .hyperkey: return "Hyperkey"
        case .windows: return "Windows"
        case .launcher: return "Launcher"
        case .switcher: return "Switcher"
        case .permissions: return "Permissions"
        }
    }

    public var systemImage: String {
        switch self {
        case .general: return "gearshape"
        case .hyperkey: return "capslock.fill"
        case .windows: return "macwindow.on.rectangle"
        case .launcher: return "bolt.fill"
        case .switcher: return "rectangle.3.group"
        case .permissions: return "checkmark.shield"
        }
    }
}

@MainActor
@Observable
public final class SettingsViewModel {
    public var config: CoreConfiguration
    public var selectedTab: SettingsTab = .general
    public var showResetConfirmation: Bool = false
    public var actionSearchText: String = ""
    public var collapsedCategories: Set<WindowActionCategory> = []
    public var lastStatusMessage: String?
    public var configPath: String
    public var lastLoadError: String?
    public var missionControlHotkeys: [Int: MissionControlHotkey] = [:]
    public var macOSConflicts: [SystemShortcutConflict] = []
    public var disabledMacOSShortcuts: [DisabledMacOSShortcutRecord] = []
    public var keyboardLayoutSnapshot: KeyboardLayoutSnapshot = KeyboardLayoutResolver.shared.currentSnapshot
    public var keyboardLayoutName: String = KeyboardLayoutResolver.shared.currentLayoutName
    public var keyboardLayoutRevision: Int = KeyboardLayoutResolver.shared.currentRevision
    public var theme: DotfilesThemePalette = .everforestDark

    public let permissions: PermissionsMonitor
    @ObservationIgnored public var onConfigChanged: ((CoreConfiguration) -> Void)?
    @ObservationIgnored public var onReloadConfig: (() -> Void)?
    @ObservationIgnored public var onResetDefaults: (() -> Void)?
    @ObservationIgnored public var onToggleLaunchAtLogin: ((Bool) -> Void)?
    @ObservationIgnored public var onDisableMacOSShortcuts: ((Set<Int>) -> Void)?
    @ObservationIgnored public var onReenableMacOSShortcut: ((DisabledMacOSShortcutRecord) -> Void)?
    @ObservationIgnored public var onReenableAllMacOSShortcuts: (() -> Void)?
    @ObservationIgnored public var onEnableMissionControlSpaceShortcuts: (() -> Void)?
    @ObservationIgnored public var onShowNotice: ((String) -> Void)?

    @ObservationIgnored private var debouncedCommitTask: Task<Void, Never>?

    public init(
        config: CoreConfiguration,
        configPath: String,
        permissions: PermissionsMonitor
    ) {
        self.config = config
        self.configPath = configPath
        self.permissions = permissions
        refreshMissionControlStatus()
    }

    public var engineStatus: CoreEngineStatus {
        if lastLoadError != nil {
            return .configError
        }
        if !permissions.canRunEventTap {
            return .paused
        }
        return .active
    }

    public var conflicts: [ShortcutConflict] {
        ConfigStore.detectConflicts(in: config)
    }

    public func conflict(for shortcut: KeyShortcut?) -> ShortcutConflict? {
        guard let shortcut else { return nil }
        return conflicts.first { $0.shortcut == shortcut }
    }

    public func coreOwnerMacOSConflictDescription(owner: String, shortcut: KeyShortcut?) -> String? {
        guard let shortcut else { return nil }
        let names = macOSConflicts
            .filter { $0.shortcut == shortcut && $0.coreOwners.contains(owner) }
            .map(\.systemName)
        return names.isEmpty ? nil : names.joined(separator: ", ")
    }

    public var hasWindowConflicts: Bool {
        let hasInternal = config.windows.shortcuts.values.contains { shortcut in
            conflicts.contains { $0.shortcut == shortcut }
        }
        return hasInternal || !windowMacOSConflicts.isEmpty
    }

    public var needsMoveWindowSpaceConfig: Bool {
        guard config.windows.enabled else { return false }
        let prevAssigned = config.windows.shortcuts[.previousDesktop] != nil
        let nextAssigned = config.windows.shortcuts[.nextDesktop] != nil
        let prevEnabled = missionControlHotkeys[79]?.enabled == true
        let nextEnabled = missionControlHotkeys[81]?.enabled == true
        return (prevAssigned && !prevEnabled) || (nextAssigned && !nextEnabled)
    }

    public var hasLauncherConflicts: Bool {
        config.launcher.bindings.compactMap(\.shortcut).contains { shortcut in
            conflicts.contains { $0.shortcut == shortcut }
        }
    }

    public var windowMacOSConflicts: [SystemShortcutConflict] {
        macOSConflicts.filter { conflict in
            conflict.coreOwners.contains { $0.hasPrefix("Window:") }
        }
    }

    public var launcherMacOSConflicts: [SystemShortcutConflict] {
        macOSConflicts.filter { conflict in
            conflict.coreOwners.contains { $0.hasPrefix("Launcher:") }
        }
    }

    public var switcherMacOSConflicts: [SystemShortcutConflict] {
        macOSConflicts.filter { conflict in
            conflict.coreOwners.contains("Window Switcher")
        }
    }

    public var hasSwitcherConflicts: Bool {
        guard config.switcher.enabled else { return false }
        let cmdTab = KeyShortcut(keyCode: 48, modifiers: [.command])
        let cmdShiftTab = KeyShortcut(keyCode: 48, modifiers: [.command, .shift])
        return conflict(for: cmdTab) != nil || conflict(for: cmdShiftTab) != nil || !switcherMacOSConflicts.isEmpty
    }

    public func isMissionControlEnabled(for action: WindowAction) -> Bool {
        SymbolicHotkeysReader.isEnabled(for: action, in: missionControlHotkeys)
    }

    public func refreshMissionControlStatus() {
        let hotkeys = SymbolicHotkeysReader.readSystemHotkeys()
        missionControlHotkeys = hotkeys
        macOSConflicts = SystemShortcutConflictResolver.detectConflicts(in: config, systemHotkeys: hotkeys)
        disabledMacOSShortcuts = SystemShortcutConflictResolver.pruneStaleDisabledRecords(
            disabledMacOSShortcuts,
            against: hotkeys
        )
    }

    public func applyKeyboardLayout(_ snapshot: KeyboardLayoutSnapshot) {
        keyboardLayoutSnapshot = snapshot
        keyboardLayoutName = snapshot.localizedName
        keyboardLayoutRevision = snapshot.revision
    }

    public func commit() {
        debouncedCommitTask?.cancel()
        debouncedCommitTask = nil
        onConfigChanged?(config)
    }

    public func commitDebounced() {
        debouncedCommitTask?.cancel()
        debouncedCommitTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(120))
            } catch {
                return
            }
            guard let self else { return }
            self.debouncedCommitTask = nil
            self.onConfigChanged?(self.config)
        }
    }

    public static func launcherRecorderID(for id: UUID) -> String {
        "launcher.\(id.uuidString)"
    }

    public func launcherBinding(id: UUID, fallback: LauncherBinding) -> Binding<LauncherBinding> {
        Binding(
            get: { [weak self] in
                self?.config.launcher.bindings.first { $0.id == id } ?? fallback
            },
            set: { [weak self] updated in
                guard let self,
                      let index = self.config.launcher.bindings.firstIndex(where: { $0.id == id }) else {
                    return
                }
                self.config.launcher.bindings[index] = updated
                self.commit()
            }
        )
    }

    public func removeLauncherBinding(id: UUID) {
        ShortcutRecordingCoordinator.shared.cancelActiveRecording()
        let beforeCount = config.launcher.bindings.count
        config.launcher.bindings.removeAll { $0.id == id && !$0.isPersistent }
        if config.launcher.bindings.count != beforeCount {
            commit()
        }
    }
}

/// Native macOS Settings window built with `NavigationSplitView` and grouped `Form` panes.
public struct SettingsView: View {
    @Bindable var model: SettingsViewModel

    public init(model: SettingsViewModel) {
        self.model = model
    }

    public var body: some View {
        NavigationSplitView {
            List(
                SettingsTab.allCases,
                id: \.self,
                selection: Binding<SettingsTab?>(
                    get: { model.selectedTab },
                    set: { if let tab = $0 { model.selectedTab = tab } }
                )
            ) { tab in
                HStack(spacing: 6) {
                    Label(tab.title, systemImage: sidebarIconName(for: tab))
                    Spacer(minLength: 4)
                    sidebarBadge(for: tab)
                }
                .tag(tab)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 195, max: 230)
            .scrollContentBackground(.hidden)
            .background(model.theme.bgDimColor)
            .safeAreaInset(edge: .bottom) {
                sidebarFooter
            }
        } detail: {
            detailContent
                .scrollContentBackground(.hidden)
                .background(model.theme.bgColor)
                .navigationTitle(model.selectedTab.title)
        }
        .environment(\.dotfilesTheme, model.theme)
        .preferredColorScheme(model.theme.colorScheme)
        .tint(model.theme.accentColor)
        .foregroundStyle(model.theme.fgColor)
        .frame(minWidth: 700, minHeight: 500)
        .onChange(of: model.selectedTab) { _, _ in
            ShortcutRecordingCoordinator.shared.cancelActiveRecording()
        }
        .confirmationDialog(
            "Reset Core to Defaults?",
            isPresented: $model.showResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reset Defaults", role: .destructive) {
                model.onResetDefaults?()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("All custom window shortcuts, app launcher bindings, and preferences will be overwritten with defaults. A backup of your current config will be saved to config.json.bak first.")
        }
    }

    // MARK: - Sidebar

    private var sidebarFooter: some View {
        VStack(spacing: 0) {
            Divider()
                .overlay(model.theme.bg2Color)
            HStack(spacing: 8) {
                Circle()
                    .fill(statusColor(for: model.engineStatus))
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.engineStatus.sidebarLabel)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(model.theme.fgColor)
                    Text(sidebarFooterSubtitle)
                        .font(.caption2)
                        .foregroundStyle(model.theme.grey2Color)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(model.theme.bgDimColor)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Core, \(model.engineStatus.sidebarLabel)")
        }
    }

    private func statusColor(for status: CoreEngineStatus) -> Color {
        switch status {
        case .active: return model.theme.greenColor
        case .paused: return model.theme.orangeColor
        case .configError: return model.theme.redColor
        }
    }

    private var sidebarFooterSubtitle: String {
        switch model.engineStatus {
        case .configError:
            return "Using defaults"
        case .paused:
            return "Accessibility required"
        case .active:
            let enabledCount = [
                model.config.hyperkey.enabled,
                model.config.windows.enabled,
                model.config.launcher.enabled,
                model.config.switcher.enabled
            ].filter { $0 }.count
            return "\(enabledCount) of 4 modules active"
        }
    }

    private func sidebarIconName(for tab: SettingsTab) -> String {
        if tab == .permissions {
            return model.permissions.allGranted ? "checkmark.shield.fill" : "exclamationmark.shield.fill"
        }
        return tab.systemImage
    }

    @ViewBuilder
    private func sidebarBadge(for tab: SettingsTab) -> some View {
        switch tab {
        case .general:
            if model.lastLoadError != nil {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .help("Configuration file error")
            }

        case .hyperkey:
            moduleStatusBadge(enabled: model.config.hyperkey.enabled, hasWarning: false)

        case .windows:
            moduleStatusBadge(enabled: model.config.windows.enabled, hasWarning: model.hasWindowConflicts)

        case .launcher:
            moduleStatusBadge(
                enabled: model.config.launcher.enabled,
                hasWarning: model.hasLauncherConflicts || !model.launcherMacOSConflicts.isEmpty
            )

        case .switcher:
            moduleStatusBadge(enabled: model.config.switcher.enabled, hasWarning: model.hasSwitcherConflicts)

        case .permissions:
            if !model.permissions.canRunEventTap {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .help("Required permissions missing")
            } else if !model.permissions.screenRecordingGranted {
                Circle()
                    .fill(model.theme.orangeColor)
                    .frame(width: 7, height: 7)
                    .help("Optional Screen Recording permission not granted")
            } else {
                Circle()
                    .fill(model.theme.greenColor)
                    .frame(width: 7, height: 7)
                    .help("All permissions granted")
            }
        }
    }

    @ViewBuilder
    private func moduleStatusBadge(enabled: Bool, hasWarning: Bool) -> some View {
        if hasWarning {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(model.theme.orangeColor)
                .help("Shortcut conflict detected")
        } else if !enabled {
            Circle()
                .fill(model.theme.greyColor.opacity(0.6))
                .frame(width: 7, height: 7)
                .help("Disabled")
        } else if !model.permissions.canRunEventTap {
            Circle()
                .fill(model.theme.orangeColor)
                .frame(width: 7, height: 7)
                .help("Paused until permissions are granted")
        } else {
            Circle()
                .fill(model.theme.greenColor)
                .frame(width: 7, height: 7)
                .help("Active")
        }
    }

    // MARK: - Detail Switch

    @ViewBuilder
    private var detailContent: some View {
        switch model.selectedTab {
        case .general:
            generalTab
        case .hyperkey:
            hyperkeyTab
        case .windows:
            windowsTab
        case .launcher:
            launcherTab
        case .switcher:
            switcherTab
        case .permissions:
            permissionsTab
        }
    }

    // MARK: - Shared Form Helpers

    @ViewBuilder
    var configErrorSection: some View {
        if let err = model.lastLoadError {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "xmark.octagon.fill")
                            .foregroundStyle(.red)
                            .font(.title3)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Configuration Error — Using Defaults")
                                .font(.headline)
                            Text(err)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    HStack(spacing: 8) {
                        Button("Open Config") {
                            NSWorkspace.shared.open(URL(fileURLWithPath: model.configPath))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("Reload") {
                            model.onReloadConfig?()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Spacer(minLength: 8)

                        Button("Reset to Defaults…", role: .destructive) {
                            model.showResetConfirmation = true
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    @ViewBuilder
    func conflictSection(for conflicts: [ShortcutConflict]) -> some View {
        if !conflicts.isEmpty {
            let details = conflicts
                .map { "\($0.shortcut.displayString(using: model.keyboardLayoutSnapshot)) (\($0.owners.joined(separator: ", ")))" }
                .joined(separator: " · ")

            Section {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.title3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Shortcut Conflicts Detected")
                            .font(.headline)
                        Text(details)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    @ViewBuilder
    func macOSConflictSection(for conflicts: [SystemShortcutConflict]) -> some View {
        if !conflicts.isEmpty {
            let details = conflicts
                .map { "\($0.systemName) (\($0.shortcut.displayString(using: model.keyboardLayoutSnapshot)))" }
                .joined(separator: " · ")

            Section {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.title3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Conflicting macOS Shortcuts")
                            .font(.headline)
                        Text(details)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button("Disable in macOS") {
                        model.onDisableMacOSShortcuts?(Set(conflicts.map(\.symbolicID)))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }

    func otherConflictOwners(for conflict: ShortcutConflict, excluding currentOwner: String) -> String {
        let others = conflict.owners.filter { $0 != currentOwner }
        if others.isEmpty {
            return conflict.owners.joined(separator: ", ")
        }
        return others.joined(separator: ", ")
    }

    func prettyPath(_ path: String) -> String {
        let homePath = FileManager.default.homeDirectoryForCurrentUser.path
        if path == homePath {
            return "~"
        }
        if path.hasPrefix(homePath + "/") {
            return "~" + path.dropFirst(homePath.count)
        }
        return path
    }
}
