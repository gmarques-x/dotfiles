import AppKit
import SwiftUI
import VPNCore

public enum VPNSettingsTab: String, CaseIterable, Identifiable, Hashable, Sendable {
    case profiles
    case backend
    case general

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .profiles: return "Profiles"
        case .backend: return "WireGuard"
        case .general: return "General"
        }
    }

    public var systemImage: String {
        switch self {
        case .profiles: return "shield.lefthalf.filled"
        case .backend: return "network"
        case .general: return "gearshape"
        }
    }
}

@MainActor
@Observable
public final class VPNManagerNavigationState {
    public var selectedTab: VPNSettingsTab
    public var renamingProfileID: UUID?
    public var renameDraft: String = ""
    public var pendingDeleteProfile: VPNProfile?
    public var theme: DotfilesThemePalette = .everforestDark

    public init(selectedTab: VPNSettingsTab = .profiles) {
        self.selectedTab = selectedTab
    }
}

/// Native macOS Manager & Settings window built with `NavigationSplitView` and grouped `Form`.
public struct VPNManagerWindowView: View {
    public var manager: VPNConnectionManager
    public var navigation: VPNManagerNavigationState
    public var onImportProfile: () -> Void
    public var onToggleLaunchAtLogin: (Bool) -> Void

    public init(
        manager: VPNConnectionManager,
        navigation: VPNManagerNavigationState,
        onImportProfile: @escaping () -> Void,
        onToggleLaunchAtLogin: @escaping (Bool) -> Void
    ) {
        self.manager = manager
        self.navigation = navigation
        self.onImportProfile = onImportProfile
        self.onToggleLaunchAtLogin = onToggleLaunchAtLogin
    }

    public var body: some View {
        NavigationSplitView {
            List(
                VPNSettingsTab.allCases,
                selection: Binding<VPNSettingsTab?>(
                    get: { navigation.selectedTab },
                    set: { if let tab = $0 { navigation.selectedTab = tab } }
                )
            ) { tab in
                Label(tab.title, systemImage: tab.systemImage)
                    .tag(tab)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 220)
            .scrollContentBackground(.hidden)
            .background(navigation.theme.bgDimColor)
            .safeAreaInset(edge: .bottom) {
                sidebarFooter
            }
        } detail: {
            detailForm
                .scrollContentBackground(.hidden)
                .background(navigation.theme.bgColor)
                .navigationTitle(navigation.selectedTab.title)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button(action: onImportProfile) {
                            Label("Import Profile…", systemImage: "square.and.arrow.down")
                        }
                    }
                }
        }
        .environment(\.dotfilesTheme, navigation.theme)
        .preferredColorScheme(navigation.theme.colorScheme)
        .tint(navigation.theme.accentColor)
        .foregroundStyle(navigation.theme.fgColor)
        .frame(minWidth: 680, minHeight: 460)
        .confirmationDialog(
            "Delete VPN Profile?",
            isPresented: Binding(
                get: { navigation.pendingDeleteProfile != nil },
                set: { if !$0 { navigation.pendingDeleteProfile = nil } }
            ),
            titleVisibility: .visible,
            presenting: navigation.pendingDeleteProfile
        ) { profile in
            Button("Delete \"\(profile.displayName)\"", role: .destructive) {
                navigation.pendingDeleteProfile = nil
                Task { await manager.deleteProfile(id: profile.id) }
            }
            Button("Cancel", role: .cancel) {
                navigation.pendingDeleteProfile = nil
            }
        } message: { profile in
            let isActive = manager.state.isConnected && manager.state.activeProfileID == profile.id
            if isActive {
                Text("This will disconnect \"\(profile.displayName)\" and permanently remove \(profile.interfaceName).conf from local storage.")
            } else {
                Text("This will permanently remove \"\(profile.displayName)\" and \(profile.interfaceName).conf from local storage.")
            }
        }
    }

    private var sidebarFooter: some View {
        VStack(spacing: 0) {
            Divider()
                .overlay(navigation.theme.bg2Color)
            HStack(spacing: 8) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text(manager.state.statusLabel)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(navigation.theme.fgColor)
                    Text("\(manager.profiles.count) \(manager.profiles.count == 1 ? "profile" : "profiles")")
                        .font(.caption2)
                        .foregroundStyle(navigation.theme.grey2Color)
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(navigation.theme.bgDimColor)
        }
    }

    @ViewBuilder
    private var detailForm: some View {
        switch navigation.selectedTab {
        case .profiles:
            profilesPane
        case .backend:
            backendPane
        case .general:
            generalPane
        }
    }

    private var statusColor: Color {
        switch manager.state {
        case .connected: return navigation.theme.greenColor
        case .connecting, .disconnecting: return navigation.theme.orangeColor
        case .error: return navigation.theme.redColor
        case .disconnected: return navigation.theme.greyColor
        }
    }

    @ViewBuilder
    private var statusBannerSection: some View {
        if let error = manager.lastError {
            Section {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(error)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Dismiss") {
                        manager.clearBanner()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        } else if let notice = manager.lastNotice {
            Section {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text(notice)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Dismiss") {
                        manager.clearBanner()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }

    // MARK: - Profiles Pane

    private var profilesPane: some View {
        Form {
            statusBannerSection
            connectionStatusSection
            profilesListSection
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var connectionStatusSection: some View {
        Section("Status") {
            HStack(spacing: 12) {
                Image(systemName: manager.state.isConnected ? "checkmark.shield.fill" : "shield.lefthalf.filled")
                    .font(.title2)
                    .foregroundStyle(statusColor)

                VStack(alignment: .leading, spacing: 2) {
                    if case .connected(let info) = manager.state, let active = manager.activeProfile {
                        Text("Connected to \(active.displayName)")
                            .font(.headline)
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            let duration = VPNFormatters.formatDuration(since: info.connectedAt, now: context.date)
                            let parts = [
                                active.summary.primaryAddress,
                                info.utunInterface,
                                duration
                            ].compactMap { $0 }
                            Text(parts.joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else if case .connecting(let id) = manager.state,
                              let target = manager.profiles.first(where: { $0.id == id }) {
                        Text("Connecting to \(target.displayName)…")
                            .font(.headline)
                    } else if case .disconnecting(let id) = manager.state,
                              let target = manager.profiles.first(where: { $0.id == id }) {
                        Text("Disconnecting \(target.displayName)…")
                            .font(.headline)
                    } else {
                        Text(manager.state.statusLabel)
                            .font(.headline)
                        if let selected = manager.selectedProfile {
                            Text("Ready: \(selected.displayName)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Import a WireGuard profile to connect.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Spacer()

                if manager.state.isConnected {
                    Button("Disconnect") {
                        Task { await manager.disconnect() }
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)
                    .disabled(manager.state.isTransitioning)
                } else if let target = manager.selectedProfile {
                    Button("Connect") {
                        Task { await manager.connect(profileID: target.id) }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(manager.state.isTransitioning || !manager.toolchain.isReady)
                }
            }

            if !manager.toolchain.isReady {
                HStack {
                    Label(
                        "Missing WireGuard tools: \(manager.toolchain.missingTools.joined(separator: ", "))",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                    Spacer()
                    Button("Inspect Toolchain") {
                        navigation.selectedTab = .backend
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            if case .connected(let info) = manager.state {
                if let telemetry = info.telemetry, telemetry.hasDetailedStats {
                    LabeledContent("Download") {
                        Text("\(VPNFormatters.formatBytes(telemetry.rxBytes)) · \(VPNFormatters.formatRate(telemetry.rxBytesPerSecond))")
                            .font(.system(.body, design: .monospaced))
                    }
                    LabeledContent("Upload") {
                        Text("\(VPNFormatters.formatBytes(telemetry.txBytes)) · \(VPNFormatters.formatRate(telemetry.txBytesPerSecond))")
                            .font(.system(.body, design: .monospaced))
                    }
                    LabeledContent("Latest Handshake") {
                        Text(VPNFormatters.formatHandshakeAge(telemetry.latestHandshake))
                    }
                    if let endpoint = telemetry.endpoint {
                        LabeledContent("Endpoint") {
                            Text(endpoint)
                                .font(.system(.body, design: .monospaced))
                                .textSelection(.enabled)
                        }
                    }
                } else {
                    Text("Enable Seamless Mode in the WireGuard tab for live RX/TX telemetry and handshake stats.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var profilesListSection: some View {
        if manager.profiles.isEmpty {
            Section("Profiles") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Import your WireGuard configuration")
                        .font(.headline)
                    Text("VPN supports standard WireGuard .conf files as well as OpenSSL-encrypted .conf.enc profiles (prompting for your passphrase on import and storing the decrypted profile locally with 0600 permissions).")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Import Profile…", action: onImportProfile)
                        .buttonStyle(.borderedProminent)
                }
                .padding(.vertical, 6)
            }
        } else {
            ForEach(manager.profiles) { profile in
                profileSection(profile)
            }
        }
    }

    private func profileSection(_ profile: VPNProfile) -> some View {
        let isActive = manager.state.isConnected && manager.state.activeProfileID == profile.id
        let isDefault = manager.config.defaultProfileID == profile.id

        return Section {
            HStack(spacing: 10) {
                Image(systemName: isActive ? "checkmark.shield.fill" : "shield.lefthalf.filled")
                    .font(.title3)
                    .foregroundStyle(isActive ? navigation.theme.greenColor : navigation.theme.accentColor)

                VStack(alignment: .leading, spacing: 3) {
                    if navigation.renamingProfileID == profile.id {
                        HStack(spacing: 6) {
                            TextField(
                                "Profile name",
                                text: Binding(
                                    get: { navigation.renameDraft },
                                    set: { navigation.renameDraft = $0 }
                                )
                            )
                            .textFieldStyle(.roundedBorder)
                            .onSubmit {
                                manager.renameProfile(id: profile.id, newName: navigation.renameDraft)
                                navigation.renamingProfileID = nil
                            }

                            Button("Save") {
                                manager.renameProfile(id: profile.id, newName: navigation.renameDraft)
                                navigation.renamingProfileID = nil
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)

                            Button("Cancel") {
                                navigation.renamingProfileID = nil
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    } else {
                        HStack(spacing: 6) {
                            Text(profile.displayName)
                                .font(.headline)

                            tag(profile.protocolKind.shortBadge, prominent: true)
                            tag(profile.summary.routingMode.label)
                            if isDefault {
                                tag("Default")
                            }
                            if profile.importedFromEncrypted {
                                tag("Encrypted")
                            }
                        }
                    }

                    Text("Interface: \(profile.interfaceName).conf")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                HStack(spacing: 6) {
                    if isActive {
                        Button("Disconnect") {
                            Task { await manager.disconnect() }
                        }
                        .buttonStyle(.bordered)
                        .tint(.red)
                        .controlSize(.small)
                        .disabled(manager.state.isTransitioning)
                    } else {
                        Button("Connect") {
                            Task { await manager.connect(profileID: profile.id) }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(manager.state.isTransitioning || !manager.toolchain.isReady)
                    }

                    if !isDefault {
                        Button("Set Default") {
                            manager.setDefaultProfile(id: profile.id)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Button {
                        navigation.renameDraft = profile.displayName
                        navigation.renamingProfileID = profile.id
                    } label: {
                        Image(systemName: "pencil")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Rename Profile")

                    Button {
                        let confURL = manager.store.configFileURL(for: profile)
                        NSWorkspace.shared.activateFileViewerSelecting([confURL])
                    } label: {
                        Image(systemName: "folder")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Reveal Config in Finder")

                    Button(role: .destructive) {
                        navigation.pendingDeleteProfile = profile
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(manager.state.isTransitioning)
                    .help("Delete Profile")
                }
            }

            if !profile.summary.addresses.isEmpty {
                LabeledContent("Address") {
                    Text(profile.summary.addresses.joined(separator: ", "))
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
            if let endpoint = profile.summary.primaryEndpoint {
                LabeledContent("Endpoint") {
                    Text(endpoint)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
            if !profile.summary.dnsServers.isEmpty {
                LabeledContent("DNS") {
                    Text(profile.summary.dnsServers.joined(separator: ", "))
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
            if !profile.summary.allAllowedIPs.isEmpty {
                LabeledContent("Allowed IPs") {
                    Text(profile.summary.allAllowedIPs.joined(separator: ", "))
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
            if let mtu = profile.summary.mtu {
                LabeledContent("MTU") {
                    Text("\(mtu)")
                        .font(.system(.caption, design: .monospaced))
                }
            }
            if let sourcePath = profile.sourcePath {
                LabeledContent("Source") {
                    Text(VPNPaths.prettyPath(sourcePath))
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
        }
    }

    private func tag(_ text: String, prominent: Bool = false) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(prominent ? navigation.theme.accentColor : navigation.theme.grey2Color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                prominent ? AnyShapeStyle(navigation.theme.accentColor.opacity(0.16)) : AnyShapeStyle(navigation.theme.bg2Color.opacity(0.65)),
                in: RoundedRectangle(cornerRadius: 4, style: .continuous)
            )
    }

    // MARK: - WireGuard Backend Pane

    private var backendPane: some View {
        Form {
            statusBannerSection

            Section {
                HStack(spacing: 12) {
                    Image(systemName: manager.toolchain.seamlessHelperInstalled ? "checkmark.seal.fill" : "lock.shield")
                        .font(.title2)
                        .foregroundStyle(manager.toolchain.seamlessHelperInstalled ? .green : .secondary)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(manager.toolchain.seamlessHelperInstalled ? "Seamless Mode Active" : "Standard Admin Prompt Mode")
                            .font(.headline)
                        Text(
                            manager.toolchain.seamlessHelperInstalled
                                ? "Installed at \(SeamlessHelperInstaller.helperPath) with \(SeamlessHelperInstaller.sudoersPath) for zero-prompt toggling and live RX/TX telemetry."
                                : "Without the helper, macOS prompts for Touch ID or your password on every Connect/Disconnect and live transfer stats are unavailable."
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer()

                    if manager.toolchain.seamlessHelperInstalled {
                        Button(manager.isInstallingHelper ? "Removing…" : "Uninstall Helper", role: .destructive) {
                            Task { await manager.uninstallSeamlessHelper() }
                        }
                        .buttonStyle(.bordered)
                        .disabled(manager.isInstallingHelper)
                    } else {
                        Button(manager.isInstallingHelper ? "Installing…" : "Install Helper") {
                            Task { await manager.installSeamlessHelper() }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(manager.isInstallingHelper || !manager.toolchain.isReady)
                    }
                }
            } header: {
                Text("Seamless Mode")
            }

            Section("WireGuard Toolchain") {
                toolRow("wg-quick", path: manager.toolchain.wgQuickPath)
                toolRow("wg", path: manager.toolchain.wgPath)
                toolRow("wireguard-go", path: manager.toolchain.wireguardGoPath)
                toolRow("Homebrew bash", path: manager.toolchain.bashPath)
                toolRow("OpenSSL", path: manager.toolchain.opensslPath)

                HStack {
                    Spacer()
                    Button {
                        manager.refreshToolchain()
                    } label: {
                        Label("Re-check Toolchain", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func toolRow(_ name: String, path: String?) -> some View {
        LabeledContent {
            HStack(spacing: 6) {
                Text(path ?? "Not found")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                Image(systemName: path != nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(path != nil ? .green : .orange)
            }
        } label: {
            Text(name)
        }
    }

    // MARK: - General Pane

    private var generalPane: some View {
        Form {
            statusBannerSection

            Section("Startup & Behavior") {
                Toggle(
                    "Launch at Login",
                    isOn: Binding(
                        get: { manager.config.launchAtLogin },
                        set: { onToggleLaunchAtLogin($0) }
                    )
                )

                Toggle(
                    "Auto-connect default profile on launch",
                    isOn: Binding(
                        get: { manager.config.autoConnectOnLaunch },
                        set: { manager.updateSettings(autoConnectOnLaunch: $0) }
                    )
                )

                Toggle(
                    "Disconnect active tunnel on quit",
                    isOn: Binding(
                        get: { manager.config.disconnectOnQuit },
                        set: { manager.updateSettings(disconnectOnQuit: $0) }
                    )
                )
            }

            Section("Configuration") {
                LabeledContent("Config File") {
                    Text(VPNPaths.prettyPath(manager.store.configFileURL))
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }

                LabeledContent("Profiles Folder") {
                    Text(VPNPaths.prettyPath(manager.store.profilesDirectory))
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }

                HStack {
                    Spacer()
                    Button("Open Profiles Folder") {
                        try? manager.store.ensureDirectoriesExist()
                        NSWorkspace.shared.open(manager.store.profilesDirectory)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .formStyle(.grouped)
    }
}
