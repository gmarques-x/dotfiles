import SwiftUI

extension SettingsView {
    // MARK: - Permissions

    var permissionsTab: some View {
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

        return Form {
            configErrorSection

            Section {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: active ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                        .font(.title2)
                        .foregroundStyle(active ? .green : .orange)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(active ? "Engine Active" : pausedHeadline)
                            .font(.headline)
                        Text(statusMessage)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 2)
            }

            Section("Required for Core Engine") {
                ForEach(requiredPermissions, id: \.self) { permission in
                    permissionRow(permission, granted: isPermissionGranted(permission))
                }
            }

            Section("Optional") {
                ForEach(optionalPermissions, id: \.self) { permission in
                    permissionRow(permission, granted: isPermissionGranted(permission))
                }
            }

            Section {
                HStack {
                    Text("Core detects permission changes automatically without restarting.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        model.permissions.refresh()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .formStyle(.grouped)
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
        HStack(alignment: .center, spacing: 12) {
            Image(
                systemName: granted
                    ? "checkmark.circle.fill"
                    : (permission.isRequired ? "exclamationmark.triangle.fill" : "info.circle.fill")
            )
            .foregroundStyle(granted ? model.theme.greenColor : (permission.isRequired ? model.theme.orangeColor : model.theme.accentColor))
            .font(.title3)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(permission.title)
                    .font(.body.weight(.medium))
                Text(permission.purpose)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            if granted {
                Label("Granted", systemImage: "checkmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(model.theme.greenColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(model.theme.greenColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
                if permission.isRequired {
                    Button("Open System Settings") {
                        model.permissions.request(permission)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .accessibilityLabel("Grant \(permission.title) permission")
                } else {
                    Button("Open System Settings") {
                        model.permissions.request(permission)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("Grant \(permission.title) permission")
                }
            }
        }
    }
}
