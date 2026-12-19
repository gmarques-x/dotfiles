import AppKit
import DotfilesUI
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
        case .profiles: return "shield"
        case .backend: return "network"
        case .general: return "gearshape"
        }
    }
}

@MainActor
public final class VPNEncryptedImportSheet: Identifiable {
    public let id = UUID()
    public let fileURL: URL
    public let form: EncryptedImportFormState
    public let themeMonitor: DotfilesThemeMonitor
    public let onImport: (String, String) async -> String?

    public init(
        fileURL: URL,
        form: EncryptedImportFormState,
        themeMonitor: DotfilesThemeMonitor,
        onImport: @escaping (String, String) async -> String?
    ) {
        self.fileURL = fileURL
        self.form = form
        self.themeMonitor = themeMonitor
        self.onImport = onImport
    }
}

@MainActor
@Observable
public final class VPNManagerNavigationState {
    public var selectedTab: VPNSettingsTab
    public var renamingProfileID: UUID?
    public var renameDraft: String = ""
    public var pendingDeleteProfile: VPNProfile?
    public var encryptedImportSheet: VPNEncryptedImportSheet?
    public var theme: DotfilesThemePalette = .everforestDark

    public init(selectedTab: VPNSettingsTab = .profiles) {
        self.selectedTab = selectedTab
    }

    public func cancelRename() {
        renamingProfileID = nil
        renameDraft = ""
    }

    public func dismissEncryptedImportSheet() {
        encryptedImportSheet?.form.reset()
        encryptedImportSheet = nil
    }
}

/// Native macOS Manager & Settings window using the unified 40pt full-bleed suite shell.
public struct VPNManagerWindowView: View {
    public var manager: VPNConnectionManager
    public var navigation: VPNManagerNavigationState
    public var onImportProfile: () -> Void
    public var onToggleLaunchAtLogin: (Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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

    private var theme: DotfilesThemePalette {
        navigation.theme
    }

    public var body: some View {
        VStack(spacing: 0) {
            DotfilesTopBar(theme: theme) {
                HStack(spacing: 8) {
                    Text(navigation.selectedTab.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.fgOnBgDimColor)

                    DotfilesStatusPill(
                        manager.state.statusLabel,
                        semantic: statusSemantic,
                        systemImage: statusSystemImage,
                        theme: theme
                    )
                }
            } trailing: {
                Button(action: onImportProfile) {
                    Label("Import Profile…", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                .accessibilityLabel("Import Profile")
                .help("Import WireGuard profile")
            }

            HStack(spacing: 0) {
                sidebar
                detailArea
            }
        }
        .background(theme.bgDimColor)
        .ignoresSafeArea(.container, edges: .top)
        .environment(\.dotfilesTheme, theme)
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.accentColor)
        .foregroundStyle(theme.fgOnBgColor)
        .frame(minWidth: 680, minHeight: 460)
        .animation(
            DotfilesMotion.animation(.easeOut(duration: DotfilesMotion.quickDuration), reduceMotion: reduceMotion),
            value: manager.state
        )
        .animation(
            DotfilesMotion.animation(.easeOut(duration: DotfilesMotion.quickDuration), reduceMotion: reduceMotion),
            value: manager.lastError != nil || manager.lastNotice != nil
        )
        .onChange(of: navigation.selectedTab) { _, _ in
            navigation.cancelRename()
        }
        .sheet(
            item: Binding(
                get: { navigation.encryptedImportSheet },
                set: { next in
                    if next == nil {
                        navigation.dismissEncryptedImportSheet()
                    } else {
                        navigation.encryptedImportSheet = next
                    }
                }
            )
        ) { sheet in
            EncryptedImportDialogView(
                fileURL: sheet.fileURL,
                form: sheet.form,
                themeMonitor: sheet.themeMonitor,
                onImport: sheet.onImport,
                onCancel: {
                    navigation.dismissEncryptedImportSheet()
                }
            )
            .interactiveDismissDisabled(sheet.form.isDecrypting)
        }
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

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                DotfilesSectionHeader("VPN", theme: theme)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 4)

                ForEach(VPNSettingsTab.allCases) { tab in
                    VPNSidebarTabButton(
                        tab: tab,
                        isSelected: navigation.selectedTab == tab,
                        theme: theme
                    ) {
                        navigation.selectedTab = tab
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 12)

            Spacer(minLength: 12)

            sidebarFooter
        }
        .frame(width: 192)
        .background(theme.bgDimColor)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(theme.dividerColor)
                .frame(width: 1)
        }
    }

    private var sidebarFooter: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(theme.dividerColor)
                .frame(height: 1)

            HStack(spacing: 8) {
                if manager.state.isTransitioning {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: statusSystemImage)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(statusForegroundColor)
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(manager.state.statusLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.fgOnBgDimColor)
                    Text("\(manager.profiles.count) \(manager.profiles.count == 1 ? "profile" : "profiles")")
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(theme.fgMutedColor)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(theme.bgDimColor)
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: - Detail Canvas

    private var detailArea: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DotfilesDesignTokens.sectionSpacing) {
                statusBannerSection

                switch navigation.selectedTab {
                case .profiles:
                    profilesPane
                case .backend:
                    backendPane
                case .general:
                    generalPane
                }
            }
            .padding(DotfilesDesignTokens.pagePadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(theme.bgColor)
    }

    private var statusSemantic: DotfilesSemanticColor {
        switch manager.state {
        case .connected: return .green
        case .connecting, .disconnecting: return .orange
        case .error: return .red
        case .disconnected: return .blue
        }
    }

    private var statusForegroundColor: Color {
        switch manager.state {
        case .connected: return theme.statusForegroundColor(for: .green)
        case .connecting, .disconnecting: return theme.statusForegroundColor(for: .orange)
        case .error: return theme.statusForegroundColor(for: .red)
        case .disconnected: return theme.fgMutedColor
        }
    }

    private var statusSystemImage: String {
        switch manager.state {
        case .connected: return "checkmark.shield.fill"
        case .connecting, .disconnecting: return "arrow.triangle.2.circlepath"
        case .error: return "exclamationmark.shield.fill"
        case .disconnected: return "shield.slash"
        }
    }

    @ViewBuilder
    private var statusBannerSection: some View {
        if let error = manager.lastError {
            bannerCard(
                message: error,
                systemImage: "exclamationmark.triangle.fill",
                semantic: .red
            )
        } else if let notice = manager.lastNotice {
            bannerCard(
                message: notice,
                systemImage: "checkmark.circle.fill",
                semantic: .green
            )
        }
    }

    private func bannerCard(message: String, systemImage: String, semantic: DotfilesSemanticColor) -> some View {
        let base = theme.semanticColor(for: semantic)
        let fg = theme.statusForegroundColor(for: semantic)

        return HStack(alignment: .center, spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(fg)
                .accessibilityHidden(true)

            Text(message)
                .font(.callout)
                .foregroundStyle(theme.fgOnBg1Color)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 8)

            Button("Dismiss") {
                manager.clearBanner()
            }
            .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                .fill(base.opacity(0.14))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                .strokeBorder(base.opacity(0.42), lineWidth: 1)
        )
    }

    // MARK: - Profiles Pane

    @ViewBuilder
    private var profilesPane: some View {
        connectionStatusSection
        profilesListSection
    }

    private var connectionStatusSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            DotfilesSectionHeader("Status", theme: theme)

            DotfilesCardSurface(theme: theme, padding: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        HStack(spacing: 12) {
                            if manager.state.isTransitioning {
                                ProgressView()
                                    .controlSize(.small)
                                    .frame(width: 22, height: 22)
                            } else {
                                Image(systemName: statusSystemImage)
                                    .font(.title2)
                                    .foregroundStyle(statusForegroundColor)
                                    .frame(width: 22, height: 22)
                                    .accessibilityHidden(true)
                            }

                            VStack(alignment: .leading, spacing: 2) {
                                if case .connected(let info) = manager.state, let active = manager.activeProfile {
                                    Text("Connected to \(active.displayName)")
                                        .font(.headline)
                                        .foregroundStyle(theme.fgOnBg1Color)
                                    TimelineView(.periodic(from: .now, by: 1)) { context in
                                        let duration = VPNFormatters.formatDuration(since: info.connectedAt, now: context.date)
                                        let parts = [
                                            active.summary.primaryAddress,
                                            info.utunInterface,
                                            duration
                                        ].compactMap { $0 }
                                        Text(parts.joined(separator: " · "))
                                            .font(.caption)
                                            .monospacedDigit()
                                            .foregroundStyle(theme.fgMutedColor)
                                    }
                                } else if case .connecting(let id) = manager.state {
                                    let targetName = manager.profiles.first(where: { $0.id == id })?.displayName
                                    Text(targetName.map { "Connecting to \($0)…" } ?? "Connecting…")
                                        .font(.headline)
                                        .foregroundStyle(theme.fgOnBg1Color)
                                    Text("Establishing WireGuard tunnel…")
                                        .font(.caption)
                                        .foregroundStyle(theme.fgMutedColor)
                                } else if case .disconnecting(let id) = manager.state {
                                    let targetName = (manager.profiles.first(where: { $0.id == id }) ?? manager.activeProfile)?.displayName
                                    Text(targetName.map { "Disconnecting \($0)…" } ?? "Disconnecting…")
                                        .font(.headline)
                                        .foregroundStyle(theme.fgOnBg1Color)
                                    Text("Tearing down WireGuard tunnel…")
                                        .font(.caption)
                                        .foregroundStyle(theme.fgMutedColor)
                                } else {
                                    Text(manager.state.statusLabel)
                                        .font(.headline)
                                        .foregroundStyle(theme.fgOnBg1Color)
                                    if let selected = manager.selectedProfile {
                                        Text("Ready: \(selected.displayName)")
                                            .font(.caption)
                                            .foregroundStyle(theme.fgMutedColor)
                                    } else {
                                        Text("Import a WireGuard profile to connect.")
                                            .font(.caption)
                                            .foregroundStyle(theme.fgMutedColor)
                                    }
                                }
                            }
                        }
                        .accessibilityElement(children: .combine)

                        Spacer(minLength: 8)

                        if manager.state.isConnected {
                            Button("Disconnect") {
                                Task { await manager.disconnect() }
                            }
                            .buttonStyle(SuiteButtonStyle(.dangerSubtle, theme: theme))
                            .disabled(manager.state.isTransitioning)
                        } else if case .connecting = manager.state {
                            Button {
                            } label: {
                                HStack(spacing: 6) {
                                    ProgressView()
                                        .controlSize(.small)
                                    Text("Connecting…")
                                }
                            }
                            .buttonStyle(SuiteButtonStyle(.secondary, theme: theme))
                            .disabled(true)
                        } else if case .disconnecting = manager.state {
                            Button {
                            } label: {
                                HStack(spacing: 6) {
                                    ProgressView()
                                        .controlSize(.small)
                                    Text("Disconnecting…")
                                }
                            }
                            .buttonStyle(SuiteButtonStyle(.secondary, theme: theme))
                            .disabled(true)
                        } else if let target = manager.selectedProfile {
                            Button("Connect") {
                                Task { await manager.connect(profileID: target.id) }
                            }
                            .buttonStyle(SuiteButtonStyle(.primary, theme: theme))
                            .disabled(manager.state.isTransitioning || !manager.toolchain.isReady)
                        }
                    }

                    if !manager.toolchain.isReady {
                        cardDivider
                        HStack(spacing: 8) {
                            Label(
                                "Missing WireGuard tools: \(manager.toolchain.missingTools.joined(separator: ", "))",
                                systemImage: "exclamationmark.triangle.fill"
                            )
                            .font(.caption)
                            .foregroundStyle(theme.statusForegroundColor(for: .orange))

                            Spacer(minLength: 8)

                            Button("Inspect Toolchain") {
                                navigation.selectedTab = .backend
                            }
                            .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                        }
                    }

                    if case .connected(let info) = manager.state {
                        cardDivider
                        if let telemetry = info.telemetry, telemetry.hasDetailedStats {
                            VStack(alignment: .leading, spacing: 8) {
                                keyValueRow(
                                    "Download",
                                    value: "\(VPNFormatters.formatBytes(telemetry.rxBytes)) · \(VPNFormatters.formatRate(telemetry.rxBytesPerSecond))",
                                    monospaced: true
                                )
                                keyValueRow(
                                    "Upload",
                                    value: "\(VPNFormatters.formatBytes(telemetry.txBytes)) · \(VPNFormatters.formatRate(telemetry.txBytesPerSecond))",
                                    monospaced: true
                                )
                                HStack(alignment: .firstTextBaseline, spacing: 12) {
                                    Text("Latest Handshake")
                                        .font(.caption)
                                        .foregroundStyle(theme.fgMutedColor)
                                        .frame(width: 120, alignment: .leading)
                                    Spacer(minLength: 8)
                                    TimelineView(.periodic(from: .now, by: 1)) { context in
                                        Text(VPNFormatters.formatHandshakeAge(telemetry.latestHandshake, now: context.date))
                                            .font(.system(.caption, design: .monospaced))
                                            .monospacedDigit()
                                            .foregroundStyle(theme.fgOnBg1Color)
                                    }
                                }
                                if let endpoint = telemetry.endpoint {
                                    keyValueRow("Endpoint", value: endpoint, monospaced: true, selectable: true)
                                }
                            }
                        } else {
                            Text("Enable Seamless Mode in the WireGuard tab for live RX/TX telemetry and handshake stats.")
                                .font(.caption)
                                .foregroundStyle(theme.fgMutedColor)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var profilesListSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            DotfilesSectionHeader("Profiles", theme: theme)

            if manager.profiles.isEmpty {
                DotfilesCardSurface(theme: theme, padding: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Import your WireGuard configuration")
                            .font(.headline)
                            .foregroundStyle(theme.fgOnBg1Color)
                        Text("VPN supports standard WireGuard .conf files as well as OpenSSL-encrypted .conf.enc profiles (prompting for your passphrase on import and storing the decrypted profile locally with 0600 permissions).")
                            .font(.callout)
                            .foregroundStyle(theme.fgMutedColor)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Import Profile…", action: onImportProfile)
                            .buttonStyle(SuiteButtonStyle(.primary, theme: theme))
                    }
                }
            } else {
                ForEach(manager.profiles) { profile in
                    profileSection(profile)
                }
            }
        }
    }

    private func profileSection(_ profile: VPNProfile) -> some View {
        let isActive = manager.state.isConnected && manager.state.activeProfileID == profile.id
        let isConnectingThis = manager.state == .connecting(profile.id)
        let isDisconnectingThis = manager.state == .disconnecting(profile.id)
        let isTransitioningThis = isConnectingThis || isDisconnectingThis
        let isDefault = manager.config.defaultProfileID == profile.id
        let isRenaming = navigation.renamingProfileID == profile.id
        let trimmedRename = navigation.renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)

        return DotfilesCardSurface(theme: theme, padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                if isRenaming {
                    // Inline rename gets full card width without the trailing action cluster
                    HStack(alignment: .top, spacing: 10) {
                        profileStateIcon(
                            isActive: isActive,
                            isTransitioning: isTransitioningThis
                        )
                        .padding(.top, 5)

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                VPNFocusableTextField(
                                    text: Binding(
                                        get: { navigation.renameDraft },
                                        set: { navigation.renameDraft = $0 }
                                    ),
                                    placeholder: "Profile name",
                                    theme: theme,
                                    isSecure: false,
                                    autoFocus: true,
                                    selectAllOnFocus: true,
                                    accessibilityLabel: "Rename \(profile.displayName)",
                                    onSubmit: {
                                        guard !trimmedRename.isEmpty else { return }
                                        manager.renameProfile(id: profile.id, newName: trimmedRename)
                                        navigation.cancelRename()
                                    },
                                    onCancel: {
                                        navigation.cancelRename()
                                    }
                                )
                                .frame(minWidth: 160, maxWidth: .infinity)

                                Button("Save") {
                                    guard !trimmedRename.isEmpty else { return }
                                    manager.renameProfile(id: profile.id, newName: trimmedRename)
                                    navigation.cancelRename()
                                }
                                .buttonStyle(SuiteButtonStyle(.primary, size: .compact, theme: theme))
                                .disabled(trimmedRename.isEmpty)

                                Button("Cancel") {
                                    navigation.cancelRename()
                                }
                                .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                            }

                            Text("Interface: \(profile.interfaceName).conf")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(theme.fgSubtleColor)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                } else {
                    // Responsive header: single row when wide enough for full title + actions,
                    // cleanly stacked into identity row + action row when narrow (e.g. minWidth: 680).
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .center, spacing: 10) {
                            profileIdentityBlock(
                                profile,
                                isActive: isActive,
                                isTransitioning: isTransitioningThis,
                                fixedTitleWidth: true
                            )
                            Spacer(minLength: 10)
                            profileActionCluster(
                                profile,
                                isActive: isActive,
                                isConnectingThis: isConnectingThis,
                                isDisconnectingThis: isDisconnectingThis,
                                isDefault: isDefault
                            )
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            profileIdentityBlock(
                                profile,
                                isActive: isActive,
                                isTransitioning: isTransitioningThis,
                                fixedTitleWidth: false
                            )
                            profileActionCluster(
                                profile,
                                isActive: isActive,
                                isConnectingThis: isConnectingThis,
                                isDisconnectingThis: isDisconnectingThis,
                                isDefault: isDefault
                            )
                        }
                    }
                }

                // Row 2: Wrapping metadata & state pills (never crushes at 680pt width)
                if !isRenaming {
                    DotfilesFlowLayout(spacing: 6, lineSpacing: 6) {
                        if isActive {
                            DotfilesStatusPill(
                                "Active",
                                semantic: .green,
                                systemImage: "checkmark.circle.fill",
                                theme: theme
                            )
                        } else if isConnectingThis {
                            DotfilesStatusPill(
                                "Connecting…",
                                semantic: .orange,
                                systemImage: "arrow.triangle.2.circlepath",
                                theme: theme
                            )
                        } else if isDisconnectingThis {
                            DotfilesStatusPill(
                                "Disconnecting…",
                                semantic: .orange,
                                systemImage: "arrow.triangle.2.circlepath",
                                theme: theme
                            )
                        }

                        DotfilesStatusPill(
                            profile.protocolKind.shortBadge,
                            semantic: .blue,
                            theme: theme
                        )

                        DotfilesStatusPill(
                            profile.summary.routingMode.label,
                            semantic: .aqua,
                            theme: theme
                        )

                        if isDefault {
                            DotfilesStatusPill(
                                "Default",
                                semantic: .purple,
                                theme: theme
                            )
                        }

                        if profile.importedFromEncrypted {
                            DotfilesStatusPill(
                                "Encrypted",
                                semantic: .yellow,
                                systemImage: "lock.fill",
                                theme: theme
                            )
                        }
                    }
                }

                if hasMetadataRows(profile) {
                    cardDivider

                    VStack(alignment: .leading, spacing: 7) {
                        if !profile.summary.addresses.isEmpty {
                            keyValueRow(
                                "Address",
                                value: profile.summary.addresses.joined(separator: ", "),
                                monospaced: true,
                                selectable: true
                            )
                        }
                        if let endpoint = profile.summary.primaryEndpoint {
                            keyValueRow("Endpoint", value: endpoint, monospaced: true, selectable: true)
                        }
                        if !profile.summary.dnsServers.isEmpty {
                            keyValueRow(
                                "DNS",
                                value: profile.summary.dnsServers.joined(separator: ", "),
                                monospaced: true,
                                selectable: true
                            )
                        }
                        if !profile.summary.allAllowedIPs.isEmpty {
                            keyValueRow(
                                "Allowed IPs",
                                value: profile.summary.allAllowedIPs.joined(separator: ", "),
                                monospaced: true,
                                selectable: true
                            )
                        }
                        if let mtu = profile.summary.mtu {
                            keyValueRow("MTU", value: "\(mtu)", monospaced: true)
                        }
                        if let sourcePath = profile.sourcePath {
                            keyValueRow(
                                "Source",
                                value: VPNPaths.prettyPath(sourcePath),
                                monospaced: true,
                                mutedValue: true,
                                selectable: true
                            )
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func profileStateIcon(isActive: Bool, isTransitioning: Bool) -> some View {
        if isTransitioning {
            ProgressView()
                .controlSize(.small)
                .frame(width: 20, height: 20)
        } else {
            Image(systemName: isActive ? "checkmark.shield.fill" : "shield")
                .font(.title3)
                .foregroundStyle(isActive ? theme.statusForegroundColor(for: .green) : theme.accentForegroundColor)
                .frame(width: 20, height: 20)
                .accessibilityHidden(true)
        }
    }

    private func profileIdentityBlock(
        _ profile: VPNProfile,
        isActive: Bool,
        isTransitioning: Bool,
        fixedTitleWidth: Bool
    ) -> some View {
        HStack(alignment: .center, spacing: 10) {
            profileStateIcon(isActive: isActive, isTransitioning: isTransitioning)

            VStack(alignment: .leading, spacing: 2) {
                Text(profile.displayName)
                    .font(.headline)
                    .foregroundStyle(theme.fgOnBg1Color)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: fixedTitleWidth, vertical: false)

                Text("Interface: \(profile.interfaceName).conf")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(theme.fgSubtleColor)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: fixedTitleWidth, vertical: false)
            }
        }
    }

    private func profileActionCluster(
        _ profile: VPNProfile,
        isActive: Bool,
        isConnectingThis: Bool,
        isDisconnectingThis: Bool,
        isDefault: Bool
    ) -> some View {
        HStack(spacing: 6) {
            if isConnectingThis {
                Button {
                } label: {
                    HStack(spacing: 5) {
                        ProgressView()
                            .controlSize(.mini)
                        Text("Connecting…")
                    }
                }
                .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                .disabled(true)
            } else if isDisconnectingThis {
                Button {
                } label: {
                    HStack(spacing: 5) {
                        ProgressView()
                            .controlSize(.mini)
                        Text("Disconnecting…")
                    }
                }
                .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                .disabled(true)
            } else if isActive {
                Button("Disconnect") {
                    Task { await manager.disconnect() }
                }
                .buttonStyle(SuiteButtonStyle(.dangerSubtle, size: .compact, theme: theme))
                .disabled(manager.state.isTransitioning)
            } else {
                Button("Connect") {
                    Task { await manager.connect(profileID: profile.id) }
                }
                .buttonStyle(SuiteButtonStyle(.primary, size: .compact, theme: theme))
                .disabled(manager.state.isTransitioning || !manager.toolchain.isReady)
            }

            if !isDefault {
                Button("Set Default") {
                    manager.setDefaultProfile(id: profile.id)
                }
                .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
            }

            Button {
                navigation.renameDraft = profile.displayName
                navigation.renamingProfileID = profile.id
            } label: {
                Image(systemName: "pencil")
                    .frame(
                        minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                        minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                    )
            }
            .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
            .accessibilityLabel("Rename \(profile.displayName)")
            .help("Rename Profile")

            Button {
                let confURL = manager.store.configFileURL(for: profile)
                NSWorkspace.shared.activateFileViewerSelecting([confURL])
            } label: {
                Image(systemName: "folder")
                    .frame(
                        minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                        minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                    )
            }
            .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
            .accessibilityLabel("Reveal \(profile.displayName) config in Finder")
            .help("Reveal Config in Finder")

            Button {
                navigation.pendingDeleteProfile = profile
            } label: {
                Image(systemName: "trash")
                    .frame(
                        minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                        minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                    )
            }
            .buttonStyle(SuiteButtonStyle(.dangerSubtle, size: .compact, theme: theme))
            .disabled(manager.state.isTransitioning)
            .accessibilityLabel("Delete \(profile.displayName)")
            .help("Delete Profile")
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func hasMetadataRows(_ profile: VPNProfile) -> Bool {
        !profile.summary.addresses.isEmpty
            || profile.summary.primaryEndpoint != nil
            || !profile.summary.dnsServers.isEmpty
            || !profile.summary.allAllowedIPs.isEmpty
            || profile.summary.mtu != nil
            || profile.sourcePath != nil
    }

    // MARK: - WireGuard Backend Pane

    @ViewBuilder
    private var backendPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            DotfilesSectionHeader("Seamless Mode", theme: theme)

            DotfilesCardSurface(theme: theme, padding: 14) {
                HStack(spacing: 12) {
                    Image(systemName: manager.toolchain.seamlessHelperInstalled ? "checkmark.seal.fill" : "lock.shield")
                        .font(.title2)
                        .foregroundStyle(
                            manager.toolchain.seamlessHelperInstalled
                                ? theme.statusForegroundColor(for: .green)
                                : theme.fgMutedColor
                        )
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(manager.toolchain.seamlessHelperInstalled ? "Seamless Mode Active" : "Standard Admin Prompt Mode")
                            .font(.headline)
                            .foregroundStyle(theme.fgOnBg1Color)
                        Text(
                            manager.toolchain.seamlessHelperInstalled
                                ? "Installed at \(SeamlessHelperInstaller.helperPath) with \(SeamlessHelperInstaller.sudoersPath) for zero-prompt toggling and live RX/TX telemetry."
                                : "Without the helper, macOS prompts for Touch ID or your password on every Connect/Disconnect and live transfer stats are unavailable."
                        )
                        .font(.caption)
                        .foregroundStyle(theme.fgMutedColor)
                        .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 8)

                    if manager.toolchain.seamlessHelperInstalled {
                        Button {
                            Task { await manager.uninstallSeamlessHelper() }
                        } label: {
                            HStack(spacing: 6) {
                                if manager.isInstallingHelper {
                                    ProgressView().controlSize(.small)
                                }
                                Text(manager.isInstallingHelper ? "Removing…" : "Uninstall Helper")
                            }
                        }
                        .buttonStyle(SuiteButtonStyle(.dangerSubtle, theme: theme))
                        .disabled(manager.isInstallingHelper)
                    } else {
                        Button {
                            Task { await manager.installSeamlessHelper() }
                        } label: {
                            HStack(spacing: 6) {
                                if manager.isInstallingHelper {
                                    ProgressView().controlSize(.small)
                                }
                                Text(manager.isInstallingHelper ? "Installing…" : "Install Helper")
                            }
                        }
                        .buttonStyle(SuiteButtonStyle(.primary, theme: theme))
                        .disabled(manager.isInstallingHelper || !manager.toolchain.isReady)
                    }
                }
            }
        }

        VStack(alignment: .leading, spacing: 8) {
            DotfilesSectionHeader("WireGuard Toolchain", theme: theme)

            DotfilesCardSurface(theme: theme, padding: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    toolRow("wg-quick", path: manager.toolchain.wgQuickPath)
                    cardDivider
                    toolRow("wg", path: manager.toolchain.wgPath)
                    cardDivider
                    toolRow("wireguard-go", path: manager.toolchain.wireguardGoPath)
                    cardDivider
                    toolRow("Homebrew bash", path: manager.toolchain.bashPath)
                    cardDivider
                    toolRow("OpenSSL", path: manager.toolchain.opensslPath)
                    cardDivider

                    HStack {
                        Spacer()
                        Button {
                            manager.refreshToolchain()
                        } label: {
                            Label("Re-check Toolchain", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                    }
                }
            }
        }
    }

    private func toolRow(_ name: String, path: String?) -> some View {
        HStack(spacing: 10) {
            Text(name)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(theme.fgOnBg1Color)

            Spacer(minLength: 8)

            Text(path ?? "Not found")
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(path != nil ? theme.fgMutedColor : theme.statusForegroundColor(for: .orange))
                .lineLimit(1)
                .truncationMode(.middle)

            Image(systemName: path != nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(
                    path != nil
                        ? theme.statusForegroundColor(for: .green)
                        : theme.statusForegroundColor(for: .orange)
                )
                .accessibilityLabel(path != nil ? "Installed" : "Missing")
        }
    }

    // MARK: - General Pane

    @ViewBuilder
    private var generalPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            DotfilesSectionHeader("Startup & Behavior", theme: theme)

            DotfilesCardSurface(theme: theme, padding: 14) {
                VStack(alignment: .leading, spacing: 11) {
                    toggleRow(
                        "Launch at Login",
                        isOn: Binding(
                            get: { manager.config.launchAtLogin },
                            set: { onToggleLaunchAtLogin($0) }
                        )
                    )
                    cardDivider
                    toggleRow(
                        "Auto-connect default profile on launch",
                        isOn: Binding(
                            get: { manager.config.autoConnectOnLaunch },
                            set: { manager.updateSettings(autoConnectOnLaunch: $0) }
                        )
                    )
                    cardDivider
                    toggleRow(
                        "Disconnect active tunnel on quit",
                        isOn: Binding(
                            get: { manager.config.disconnectOnQuit },
                            set: { manager.updateSettings(disconnectOnQuit: $0) }
                        )
                    )
                }
            }
        }

        VStack(alignment: .leading, spacing: 8) {
            DotfilesSectionHeader("Configuration", theme: theme)

            DotfilesCardSurface(theme: theme, padding: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    keyValueRow(
                        "Config File",
                        value: VPNPaths.prettyPath(manager.store.configFileURL),
                        monospaced: true,
                        mutedValue: true,
                        selectable: true
                    )
                    cardDivider
                    keyValueRow(
                        "Profiles Folder",
                        value: VPNPaths.prettyPath(manager.store.profilesDirectory),
                        monospaced: true,
                        mutedValue: true,
                        selectable: true
                    )
                    cardDivider
                    HStack {
                        Spacer()
                        Button("Open Profiles Folder") {
                            try? manager.store.ensureDirectoriesExist()
                            NSWorkspace.shared.open(manager.store.profilesDirectory)
                        }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                    }
                }
            }
        }
    }

    // MARK: - Shared Row Helpers

    private var cardDivider: some View {
        Rectangle()
            .fill(theme.subtleDividerColor)
            .frame(height: 1)
    }

    private func toggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(theme.fgOnBg1Color)
            Spacer(minLength: 12)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityLabel(title)
        }
    }

    private func keyValueRow(
        _ label: String,
        value: String,
        monospaced: Bool = false,
        mutedValue: Bool = false,
        selectable: Bool = false
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.caption)
                .foregroundStyle(theme.fgMutedColor)
                .frame(width: 120, alignment: .leading)

            Spacer(minLength: 8)

            Group {
                if selectable {
                    Text(value)
                        .textSelection(.enabled)
                } else {
                    Text(value)
                }
            }
            .font(monospaced ? .system(.caption, design: .monospaced) : .caption)
            .monospacedDigit()
            .foregroundStyle(mutedValue ? theme.fgMutedColor : theme.fgOnBg1Color)
            .multilineTextAlignment(.trailing)
        }
    }
}

private struct VPNSidebarTabButton: View {
    let tab: VPNSettingsTab
    let isSelected: Bool
    let theme: DotfilesThemePalette
    let action: () -> Void

    @StateObject private var hoverModel = DotfilesHoverModel()
    @Environment(\.isFocused) private var isFocused

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(isSelected ? theme.accentForegroundColor : theme.fgMutedColor)
                    .frame(width: 16)
                    .accessibilityHidden(true)

                Text(tab.title)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? theme.fgOnBgDimColor : theme.fgOnBgDimColor.opacity(0.88))
                    .lineLimit(1)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .frame(minHeight: 30)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                    .fill(
                        isSelected
                            ? theme.accentColor.opacity(0.16)
                            : (hoverModel.isHovered ? theme.bg1Color.opacity(0.90) : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                    .strokeBorder(
                        isFocused
                            ? theme.accentColor
                            : (isSelected ? theme.accentColor.opacity(0.35) : Color.clear),
                        lineWidth: isFocused ? DotfilesDesignTokens.focusRingWidth : 1
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoverModel.isHovered = hovering
        }
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
