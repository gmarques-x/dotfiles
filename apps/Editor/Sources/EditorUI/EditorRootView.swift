import SwiftUI

public struct EditorRootView: View {
    @Bindable var store: EditorWorkspaceStore
    @Bindable var themeMonitor: EditorThemeMonitor

    public init(store: EditorWorkspaceStore, themeMonitor: EditorThemeMonitor) {
        self.store = store
        self.themeMonitor = themeMonitor
    }

    public var body: some View {
        let theme = themeMonitor.palette

        VStack(spacing: 0) {
            EditorTopBarView(store: store, theme: theme)

            HStack(spacing: 0) {
                if store.sidebarVisible {
                    EditorSidebarView(store: store, theme: theme)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }
                EditorPaneWorkspaceView(store: store, theme: theme)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(theme.bgDimColor)
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.accentColor)
        .foregroundStyle(theme.fgColor)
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
    }
}
