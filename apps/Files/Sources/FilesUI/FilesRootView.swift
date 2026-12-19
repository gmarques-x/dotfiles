import FilesCore
import SwiftUI

public struct FilesRootView: View {
    @Bindable var store: WorkspaceStore
    @Bindable var themeMonitor: DotfilesThemeMonitor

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
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }

                PaneWorkspaceView(store: store, theme: theme)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(theme.bgDimColor)
        .environment(\.dotfilesTheme, theme)
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.accentColor)
        .foregroundStyle(theme.fgColor)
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
                theme: theme,
                onConfirm: { store.commitNewFolderPrompt() },
                onCancel: { store.newFolderPromptPaneID = nil }
            )
        }
        .sheet(isPresented: $store.connectToServerPromptOpen) {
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
        theme: DotfilesThemePalette,
        onConfirm: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(theme.fgColor)

            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
                .onSubmit(onConfirm)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(confirmLabel, action: onConfirm)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 340)
        .background(theme.bgColor)
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.accentColor)
    }

    private func mountShareSheet(theme: DotfilesThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Mount Network Share")
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(theme.fgColor)

            VStack(alignment: .leading, spacing: 4) {
                Text("Server Address")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.grey2Color)
                TextField("smb://server.local/share", text: $store.connectToServerDraft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        if !store.isMountingShare {
                            store.submitMountShareSheet()
                        }
                    }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Display Name (optional)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.grey2Color)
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
                            .foregroundStyle(theme.grey2Color)
                        TextField("Leave blank for prompt/keychain", text: $store.mountShareUsernameDraft)
                            .textFieldStyle(.roundedBorder)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Password (optional)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(theme.grey2Color)
                        SecureField("Password", text: $store.mountSharePasswordDraft)
                            .textFieldStyle(.roundedBorder)
                    }
                }
            }

            Toggle("Save in Network Shares", isOn: $store.mountShareSaveBookmark)
                .font(.system(size: 12))

            if let error = store.mountShareError {
                Text(error)
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.redColor)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                if store.isMountingShare {
                    ProgressView()
                        .scaleEffect(0.6)
                    Text("Mounting…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.grey2Color)
                }
                Spacer()
                Button("Cancel", role: .cancel) {
                    store.connectToServerPromptOpen = false
                }
                .keyboardShortcut(.cancelAction)

                Button("Mount") {
                    store.submitMountShareSheet()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(store.isMountingShare || store.connectToServerDraft.trimmingCharacters(in: .whitespacesAndNewlines).count < 6)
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
