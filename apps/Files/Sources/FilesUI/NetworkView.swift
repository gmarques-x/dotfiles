import AppKit
import FilesCore
import SwiftUI

public struct NetworkView: View {
    @Bindable var store: WorkspaceStore
    @Bindable var tab: TabModel
    let theme: DotfilesThemePalette

    public init(store: WorkspaceStore, tab: TabModel, theme: DotfilesThemePalette) {
        self.store = store
        self.tab = tab
        self.theme = theme
    }

    public var body: some View {
        let monitor = store.networkMonitor

        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Network")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(theme.fgColor)
                        Text("Mounted shares and discovered local file servers")
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.grey2Color)
                    }

                    Spacer()

                    Button {
                        store.presentMountShareSheet()
                    } label: {
                        Label("Mount Share", systemImage: "link.badge.plus")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        monitor.startScanning()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Rescan Network")
                }

                // Mounted network volumes
                VStack(alignment: .leading, spacing: 6) {
                    Text("MOUNTED SHARES")
                        .font(.system(size: 10.5, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(theme.grey2Color)

                    if monitor.mountedShares.isEmpty {
                        Text("No network volumes are currently mounted.")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.greyColor)
                            .padding(.vertical, 6)
                    } else {
                        ForEach(monitor.mountedShares) { entry in
                            networkRow(entry: entry, icon: "externaldrive.connected.to.line.below", tint: theme.accentColor) {
                                if case let .mountedVolume(url) = entry.kind {
                                    tab.navigate(to: .directory(url))
                                }
                            }
                        }
                    }
                }

                // Bonjour servers
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text("DISCOVERED SERVERS")
                            .font(.system(size: 10.5, weight: .semibold))
                            .tracking(0.6)
                            .foregroundStyle(theme.grey2Color)
                        if monitor.isScanning {
                            ProgressView()
                                .scaleEffect(0.45)
                                .frame(width: 12, height: 12)
                        }
                    }

                    if monitor.discoveredHosts.isEmpty {
                        Text("Scanning local network for SMB, AFP, and SFTP servers…")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.greyColor)
                            .padding(.vertical, 6)
                    } else {
                        ForEach(monitor.discoveredHosts) { entry in
                            networkRow(entry: entry, icon: "server.rack", tint: theme.purpleColor) {
                                if let url = entry.mountURL {
                                    store.presentMountShareSheet(prefillAddress: url.absoluteString, prefillName: entry.name)
                                }
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
        .onAppear {
            monitor.startScanning()
        }
    }

    private func networkRow(entry: NetworkEntry, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(tint)
                    .frame(width: 26, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(tint.opacity(0.14))
                    )

                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.name)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(theme.fgColor)
                    Text(entry.subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(theme.grey2Color)
                        .lineLimit(1)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(theme.greyColor)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(theme.bg1Color.opacity(0.75))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(theme.bg3Color.opacity(0.55), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
