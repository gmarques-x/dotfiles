import SwiftUI

public struct EditorRootView: View {
    @Bindable var store: EditorWorkspaceStore
    @Bindable var themeMonitor: EditorThemeMonitor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(store: EditorWorkspaceStore, themeMonitor: EditorThemeMonitor) {
        self.store = store
        self.themeMonitor = themeMonitor
    }

    public var body: some View {
        let theme = themeMonitor.palette

        VStack(spacing: 0) {
            EditorTopBarView(store: store, theme: theme)

            if store.isFindBarVisible {
                EditorFindBarView(store: store, theme: theme)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }

            HStack(spacing: 0) {
                if store.sidebarVisible {
                    EditorSidebarView(store: store, theme: theme)
                        .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
                }
                EditorPaneWorkspaceView(store: store, theme: theme)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(theme.bgDimColor)
        .environment(\.dotfilesTheme, theme)
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.accentColor)
        .foregroundStyle(theme.fgOnBgColor)
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 740, minHeight: 460)
        .alert(
            "Error",
            isPresented: Binding(
                get: { store.alertErrorMessage != nil },
                set: { if !$0 { store.alertErrorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { store.alertErrorMessage = nil }
        } message: {
            Text(store.alertErrorMessage ?? "")
        }
        .confirmationDialog(
            "Unsaved Changes",
            isPresented: Binding(
                get: { store.pendingCloseAction != nil },
                set: { if !$0 { store.cancelPendingClose() } }
            ),
            titleVisibility: .visible
        ) {
            Button("Save") {
                _ = store.savePendingClose()
            }
            Button("Discard Changes", role: .destructive) {
                store.discardPendingClose()
            }
            Button("Cancel", role: .cancel) {
                store.cancelPendingClose()
            }
        } message: {
            Text("Save changes to “\(store.pendingCloseSummaryTitle)” before closing?")
        }
    }
}
