import FilesCore
import SwiftUI

public struct FilesRootView: View {
    @Bindable var store: WorkspaceStore
    @Bindable var themeMonitor: DotfilesThemeMonitor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(store: WorkspaceStore, themeMonitor: DotfilesThemeMonitor) {
        self.store = store
        self.themeMonitor = themeMonitor
    }

    public var body: some View {
        let theme = themeMonitor.palette

        VStack(spacing: 0) {
            TopBarView(store: store, theme: theme)

            HStack(spacing: 0) {
                if store.sidebarVisible {
                    SidebarView(store: store, theme: theme)
                        .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
                }

                PaneWorkspaceView(store: store, theme: theme)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(theme.bgDimColor)
        .environment(\.dotfilesTheme, theme)
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.accentColor)
        .foregroundStyle(theme.fgOnBgColor)
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 780, minHeight: 480)
        .alert(
            "Action Failed",
            isPresented: Binding(
                get: { store.alertErrorMessage != nil },
                set: { if !$0 { store.alertErrorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {
                store.alertErrorMessage = nil
            }
        } message: {
            Text(store.alertErrorMessage ?? "")
        }
        .sheet(isPresented: Binding(
            get: { store.newFolderPromptPaneID != nil },
            set: { if !$0 { store.newFolderPromptPaneID = nil } }
        )) {
            promptSheet(
                title: "New Folder",
                placeholder: "Folder name",
                confirmLabel: "Create",
                text: $store.newFolderDraft,
                validationError: store.newFolderValidationError,
                theme: theme,
                onConfirm: { store.commitNewFolderPrompt() },
                onCancel: { store.newFolderPromptPaneID = nil }
            )
        }
        .sheet(isPresented: Binding(
            get: { store.connectToServerPromptOpen },
            set: { isPresented in
                if !isPresented {
                    store.dismissMountShareSheet()
                }
            }
        )) {
            mountShareSheet(theme: theme)
        }
        .confirmationDialog(
            "Empty Trash?",
            isPresented: $store.emptyTrashConfirmOpen,
            titleVisibility: .visible
        ) {
            Button("Empty Trash", role: .destructive) {
                store.emptyTrash()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Items in the Trash will be permanently deleted. This action cannot be undone.")
        }
    }

    private func promptSheet(
        title: String,
        placeholder: String,
        confirmLabel: String,
        text: Binding<String>,
        validationError: String?,
        theme: DotfilesThemePalette,
        onConfirm: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(theme.fgOnBgColor)

            AutoFocusSheetTextField(
                text: text,
                placeholder: placeholder,
                selectAllOnFocus: true,
                onSubmit: onConfirm
            )
            .frame(height: 24)

            if let validationError {
                Text(validationError)
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.statusForegroundColor(for: .red))
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .buttonStyle(SuiteButtonStyle(.secondary, theme: theme))
                    .keyboardShortcut(.cancelAction)
                Button(confirmLabel, action: onConfirm)
                    .buttonStyle(SuiteButtonStyle(.primary, theme: theme))
                    .keyboardShortcut(.defaultAction)
                    .disabled(validationError != nil)
            }
        }
        .padding(20)
        .frame(width: 340)
        .background(theme.bgColor)
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.accentColor)
    }

    private func mountShareSheet(theme: DotfilesThemePalette) -> some View {
        let validationError = store.mountShareValidationError
        let displayedError = store.mountShareError ?? (
            store.connectToServerDraft.trimmingCharacters(in: .whitespacesAndNewlines) == "smb://"
                ? nil
                : validationError
        )

        return VStack(alignment: .leading, spacing: 12) {
            Text("Mount Network Share")
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(theme.fgOnBgColor)

            VStack(alignment: .leading, spacing: 4) {
                Text("Server Address")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.fgMutedColor)
                AutoFocusSheetTextField(
                    text: Binding(
                        get: { store.connectToServerDraft },
                        set: {
                            store.connectToServerDraft = $0
                            store.mountShareError = nil
                        }
                    ),
                    placeholder: "smb://server.local/share",
                    selectAllOnFocus: false,
                    onSubmit: {
                        if !store.isMountingShare && validationError == nil {
                            store.submitMountShareSheet()
                        }
                    }
                )
                .frame(height: 24)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Display Name (optional)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.fgMutedColor)
                TextField("Auto-detected from share name", text: $store.mountShareNameDraft)
                    .textFieldStyle(.roundedBorder)
            }

            Toggle("Connect as Guest", isOn: $store.mountShareUseGuest)
                .font(.system(size: 12))

            if !store.mountShareUseGuest {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Username (optional)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(theme.fgMutedColor)
                        TextField("Leave blank for prompt/keychain", text: $store.mountShareUsernameDraft)
                            .textFieldStyle(.roundedBorder)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Password (optional)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(theme.fgMutedColor)
                        SecureField("Password", text: $store.mountSharePasswordDraft)
                            .textFieldStyle(.roundedBorder)
                    }
                }
            }

            Toggle("Save in Network Shares", isOn: $store.mountShareSaveBookmark)
                .font(.system(size: 12))

            if let displayedError {
                Text(displayedError)
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.statusForegroundColor(for: .red))
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                if store.isMountingShare {
                    ProgressView()
                        .scaleEffect(0.6)
                    Text("Mounting…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.fgMutedColor)
                }
                Spacer()
                Button("Cancel", role: .cancel) {
                    store.dismissMountShareSheet()
                }
                .buttonStyle(SuiteButtonStyle(.secondary, theme: theme))
                .keyboardShortcut(.cancelAction)

                Button("Mount") {
                    store.submitMountShareSheet()
                }
                .buttonStyle(SuiteButtonStyle(.primary, theme: theme))
                .keyboardShortcut(.defaultAction)
                .disabled(store.isMountingShare || validationError != nil)
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(width: 410)
        .background(theme.bgColor)
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.accentColor)
    }
}
