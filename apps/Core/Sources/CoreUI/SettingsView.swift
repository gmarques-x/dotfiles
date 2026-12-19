import AppKit
import CoreConfig
import CoreWindows
import DotfilesUI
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
        case .hyperkey: return "capslock"
        case .windows: return "macwindow.on.rectangle"
        case .launcher: return "bolt"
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
    @ObservationIgnored public var onOpenThemes: (() -> Void)?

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

/// Native macOS Settings window built on the unified 40pt full-bleed `DotfilesTopBar` + themed card surface shell.
public struct SettingsView: View {
    @Bindable var model: SettingsViewModel
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.accessibilityReduceTransparency) var reduceTransparency

    public init(model: SettingsViewModel) {
        self.model = model
    }

    public var body: some View {
        let theme = model.theme

        VStack(spacing: 0) {
            DotfilesTopBar(theme: theme) {
                HStack(spacing: 10) {
                    Text("Core Settings")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.fgOnBgDimColor)

                    DotfilesStatusPill(
                        model.engineStatus.shortLabel,
                        semantic: model.engineStatus.semantic,
                        systemImage: model.engineStatus.systemImage,
                        theme: theme
                    )
                    .accessibilityLabel("Engine status: \(model.engineStatus.sidebarLabel)")
                }
            } trailing: {
                Button {
                    model.onOpenThemes?()
                } label: {
                    Label("Themes…", systemImage: "paintpalette")
                }
                .buttonStyle(SuiteButtonStyle(.secondary, size: .regular, theme: theme))
                .accessibilityLabel("Open Themes")
                .help("Open Themes manager")
            }

            HStack(spacing: 0) {
                sidebarPane
                    .frame(width: 204)
                    .background(theme.bgDimColor)

                Rectangle()
                    .fill(theme.dividerColor)
                    .frame(width: 1)

                ScrollView {
                    VStack(alignment: .leading, spacing: DotfilesDesignTokens.sectionSpacing) {
                        detailContent
                    }
                    .padding(DotfilesDesignTokens.pagePadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(theme.bgColor)
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .environment(\.dotfilesTheme, theme)
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.accentColor)
        .foregroundStyle(theme.fgOnBgColor)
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

    private var sidebarPane: some View {
        let theme = model.theme
        return VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 3) {
                    ForEach(SettingsTab.allCases) { tab in
                        SettingsSidebarRow(
                            tab: tab,
                            iconName: sidebarIconName(for: tab),
                            isSelected: model.selectedTab == tab,
                            theme: theme,
                            badge: { sidebarBadge(for: tab) },
                            action: { model.selectedTab = tab }
                        )
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
            }

            Spacer(minLength: 0)

            sidebarFooter
        }
    }

    private var sidebarFooter: some View {
        let theme = model.theme
        let statusColor = model.engineStatus.color(in: theme)

        return VStack(spacing: 0) {
            Rectangle()
                .fill(theme.dividerColor)
                .frame(height: 1)

            HStack(spacing: 8) {
                Image(systemName: model.engineStatus.systemImage)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(statusColor)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1) {
                    Text(model.engineStatus.sidebarLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.fgOnBgDimColor)
                    Text(sidebarFooterSubtitle)
                        .font(.caption2)
                        .foregroundStyle(theme.fgMutedColor)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(theme.bgDimColor)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Core, \(model.engineStatus.sidebarLabel), \(sidebarFooterSubtitle)")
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
            return model.permissions.allGranted ? "checkmark.shield" : "exclamationmark.shield"
        }
        return tab.systemImage
    }

    @ViewBuilder
    private func sidebarBadge(for tab: SettingsTab) -> some View {
        let theme = model.theme
        switch tab {
        case .general:
            if model.lastLoadError != nil {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(theme.statusForegroundColor(for: .red))
                    .help("Configuration file error")
                    .accessibilityLabel("Configuration file error")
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
                    .foregroundStyle(theme.statusForegroundColor(for: .orange))
                    .help("Required permissions missing")
                    .accessibilityLabel("Required permissions missing")
            } else if !model.permissions.screenRecordingGranted {
                Circle()
                    .fill(theme.statusForegroundColor(for: .orange))
                    .frame(width: 7, height: 7)
                    .help("Optional Screen Recording permission not granted")
                    .accessibilityLabel("Screen Recording permission not granted")
            } else {
                Circle()
                    .fill(theme.statusForegroundColor(for: .green))
                    .frame(width: 7, height: 7)
                    .help("All permissions granted")
                    .accessibilityLabel("All permissions granted")
            }
        }
    }

    @ViewBuilder
    private func moduleStatusBadge(enabled: Bool, hasWarning: Bool) -> some View {
        let theme = model.theme
        if hasWarning {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(theme.statusForegroundColor(for: .orange))
                .help("Shortcut conflict detected")
                .accessibilityLabel("Shortcut conflict detected")
        } else if !enabled {
            Circle()
                .fill(theme.fgSubtleColor.opacity(0.6))
                .frame(width: 7, height: 7)
                .help("Disabled")
                .accessibilityLabel("Module disabled")
        } else if !model.permissions.canRunEventTap {
            Circle()
                .fill(theme.statusForegroundColor(for: .orange))
                .frame(width: 7, height: 7)
                .help("Paused until permissions are granted")
                .accessibilityLabel("Module paused")
        } else {
            Circle()
                .fill(theme.statusForegroundColor(for: .green))
                .frame(width: 7, height: 7)
                .help("Active")
                .accessibilityLabel("Module active")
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

    // MARK: - Shared Card Helpers

    @ViewBuilder
    func cardSection<Content: View>(
        _ title: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                DotfilesSectionHeader(title, theme: model.theme)
                    .padding(.horizontal, 2)
            }
            DotfilesCardSurface(theme: model.theme, padding: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    content()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    var cardDivider: some View {
        Rectangle()
            .fill(model.theme.subtleDividerColor)
            .frame(height: 1)
    }

    func toggleRow(
        _ title: String,
        subtitle: String? = nil,
        isOn: Binding<Bool>
    ) -> some View {
        SettingsToggleRow(
            title: title,
            subtitle: subtitle,
            isOn: isOn,
            theme: model.theme
        )
    }

    @ViewBuilder
    var configErrorSection: some View {
        let theme = model.theme
        if let err = model.lastLoadError {
            DotfilesCardSurface(theme: theme, padding: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "xmark.octagon.fill")
                            .foregroundStyle(theme.statusForegroundColor(for: .red))
                            .font(.title3)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Configuration Error — Using Defaults")
                                .font(.headline)
                                .foregroundStyle(theme.fgOnBg1Color)
                            Text(err)
                                .font(.callout)
                                .foregroundStyle(theme.fgMutedColor)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    HStack(spacing: 8) {
                        Button("Open Config") {
                            NSWorkspace.shared.open(URL(fileURLWithPath: model.configPath))
                        }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))

                        Button("Reload") {
                            model.onReloadConfig?()
                        }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))

                        Spacer(minLength: 8)

                        Button("Reset to Defaults…", role: .destructive) {
                            model.showResetConfirmation = true
                        }
                        .buttonStyle(SuiteButtonStyle(.dangerSubtle, size: .compact, theme: theme))
                    }
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .strokeBorder(theme.statusForegroundColor(for: .red).opacity(0.55), lineWidth: 1)
            )
        }
    }

    @ViewBuilder
    func conflictSection(for conflicts: [ShortcutConflict]) -> some View {
        let theme = model.theme
        if !conflicts.isEmpty {
            let details = conflicts
                .map { "\($0.shortcut.displayString(using: model.keyboardLayoutSnapshot)) (\($0.owners.joined(separator: ", ")))" }
                .joined(separator: " · ")

            DotfilesCardSurface(theme: theme, padding: 14) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(theme.statusForegroundColor(for: .orange))
                        .font(.title3)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Shortcut Conflicts Detected")
                            .font(.headline)
                            .foregroundStyle(theme.fgOnBg1Color)
                        Text(details)
                            .font(.callout)
                            .foregroundStyle(theme.fgMutedColor)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .strokeBorder(theme.statusForegroundColor(for: .orange).opacity(0.55), lineWidth: 1)
            )
        }
    }

    @ViewBuilder
    func macOSConflictSection(for conflicts: [SystemShortcutConflict]) -> some View {
        let theme = model.theme
        if !conflicts.isEmpty {
            let details = conflicts
                .map { "\($0.systemName) (\($0.shortcut.displayString(using: model.keyboardLayoutSnapshot)))" }
                .joined(separator: " · ")

            DotfilesCardSurface(theme: theme, padding: 14) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(theme.statusForegroundColor(for: .orange))
                        .font(.title3)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Conflicting macOS Shortcuts")
                            .font(.headline)
                            .foregroundStyle(theme.fgOnBg1Color)
                        Text(details)
                            .font(.callout)
                            .foregroundStyle(theme.fgMutedColor)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button("Disable in macOS") {
                        model.onDisableMacOSShortcuts?(Set(conflicts.map(\.symbolicID)))
                    }
                    .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .strokeBorder(theme.statusForegroundColor(for: .orange).opacity(0.55), lineWidth: 1)
            )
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

private struct SettingsToggleRow: View {
    let title: String
    let subtitle: String?
    @Binding var isOn: Bool
    let theme: DotfilesThemePalette
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(theme.fgOnBg1Color)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(theme.fgMutedColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .opacity(isEnabled ? 1.0 : 0.5)

            Spacer(minLength: 12)

            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityLabel(title)
                .accessibilityHint(subtitle ?? "")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SettingsSidebarRow<Badge: View>: View {
    let tab: SettingsTab
    let iconName: String
    let isSelected: Bool
    let theme: DotfilesThemePalette
    @ViewBuilder let badge: () -> Badge
    let action: () -> Void

    @StateObject private var hoverModel = DotfilesHoverModel()

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: iconName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isSelected ? theme.ghostButtonForegroundColor(isActive: true) : theme.fgMutedColor)
                    .frame(width: 18)
                    .accessibilityHidden(true)

                Text(tab.title)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? theme.secondaryButtonForegroundColor(isActive: true) : theme.fgOnBgDimColor)

                Spacer(minLength: 4)

                badge()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                    .fill(
                        isSelected
                            ? theme.secondaryButtonFillColor(state: hoverModel.isHovered ? .hovered : .idle, isActive: true)
                            : (hoverModel.isHovered ? theme.rowHoverColor : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                    .strokeBorder(
                        isSelected ? theme.accentColor.opacity(0.45) : Color.clear,
                        lineWidth: 1
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous))
        }
        .buttonStyle(SidebarRowButtonStyle(theme: theme))
        .onHover { hoverModel.isHovered = $0 }
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

private struct SidebarRowButtonStyle: ButtonStyle {
    let theme: DotfilesThemePalette

    func makeBody(configuration: Configuration) -> some View {
        SidebarRowButtonBody(configuration: configuration, theme: theme)
    }

    private struct SidebarRowButtonBody: View {
        let configuration: ButtonStyle.Configuration
        let theme: DotfilesThemePalette
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .opacity(configuration.isPressed ? 0.85 : 1.0)
                .overlay(
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                        .strokeBorder(
                            isFocused ? theme.accentColor : Color.clear,
                            lineWidth: DotfilesDesignTokens.focusRingWidth
                        )
                )
        }
    }
}
