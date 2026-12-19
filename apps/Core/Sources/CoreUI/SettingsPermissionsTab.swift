import DotfilesUI
import SwiftUI

extension SettingsView {
    // MARK: - Permissions

    var permissionsTab: some View {
        let theme = model.theme
        let active = model.permissions.canRunEventTap
        let allGranted = model.permissions.allGranted
        let missingTitles = model.permissions.missingRequiredPermissions.map(\.title)
        let pausedHeadline = missingTitles.isEmpty
            ? "Engine Paused — Accessibility Required"
            : "Engine Paused — \(missingTitles.joined(separator: " & ")) Required"

        let statusMessage: String = {
            if allGranted {
                return "All permissions are granted. Hyperkey, window snapping, launcher, and live switcher previews are ready."
            }
            if active {
                return "Core engine is running. Grant Screen Recording below to enable live window thumbnails in the Cmd+Tab switcher."
            }
            return "Grant \(missingTitles.joined(separator: " and ")) in System Settings to activate Hyperkey, window shortcuts, app launcher, and Cmd+Tab switcher."
        }()

        let requiredPermissions = CorePermission.allCases.filter(\.isRequired)
        let optionalPermissions = CorePermission.allCases.filter { !$0.isRequired }

        return VStack(alignment: .leading, spacing: DotfilesDesignTokens.sectionSpacing) {
            configErrorSection

            cardSection {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: active ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                        .font(.title2)
                        .foregroundStyle(active ? theme.statusForegroundColor(for: .green) : theme.statusForegroundColor(for: .orange))
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(active ? "Engine Active" : pausedHeadline)
                            .font(.headline)
                            .foregroundStyle(theme.fgOnBg1Color)
                        Text(statusMessage)
                            .font(.callout)
                            .foregroundStyle(theme.fgMutedColor)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            cardSection("Required for Core Engine") {
                ForEach(Array(requiredPermissions.enumerated()), id: \.element) { idx, permission in
                    if idx > 0 { cardDivider }
                    permissionRow(permission, granted: isPermissionGranted(permission))
                }
            }

            cardSection("Optional") {
                ForEach(Array(optionalPermissions.enumerated()), id: \.element) { idx, permission in
                    if idx > 0 { cardDivider }
                    permissionRow(permission, granted: isPermissionGranted(permission))
                }
            }

            cardSection {
                HStack {
                    Text("Core detects permission changes automatically without restarting.")
                        .font(.caption)
                        .foregroundStyle(theme.fgMutedColor)
                    Spacer()
                    Button {
                        model.permissions.refresh()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                    .accessibilityLabel("Refresh permission status")
                }
            }
        }
    }

    private func isPermissionGranted(_ permission: CorePermission) -> Bool {
        switch permission {
        case .accessibility: return model.permissions.accessibilityGranted
        case .inputMonitoring: return model.permissions.inputMonitoringGranted
        case .screenRecording: return model.permissions.screenRecordingGranted
        case .fullDiskAccess: return model.permissions.fullDiskAccessGranted
        }
    }

    private func permissionRow(_ permission: CorePermission, granted: Bool) -> some View {
        let theme = model.theme

        return HStack(alignment: .center, spacing: 12) {
            Image(
                systemName: granted
                    ? "checkmark.circle.fill"
                    : (permission.isRequired ? "exclamationmark.triangle.fill" : "info.circle.fill")
            )
            .foregroundStyle(
                granted
                    ? theme.statusForegroundColor(for: .green)
                    : (permission.isRequired ? theme.statusForegroundColor(for: .orange) : theme.accentForegroundColor)
            )
            .font(.title3)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(permission.title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(theme.fgOnBg1Color)
                Text(permission.purpose)
                    .font(.caption)
                    .foregroundStyle(theme.fgMutedColor)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            if granted {
                DotfilesStatusPill("Granted", semantic: .green, systemImage: "checkmark", theme: theme)
                    .accessibilityLabel("\(permission.title), Granted")
            } else {
                Button("Open System Settings") {
                    model.permissions.request(permission)
                }
                .buttonStyle(
                    SuiteButtonStyle(
                        permission.isRequired ? .primary : .secondary,
                        size: .compact,
                        theme: theme
                    )
                )
                .accessibilityLabel("Grant \(permission.title) permission")
            }
        }
    }
}
