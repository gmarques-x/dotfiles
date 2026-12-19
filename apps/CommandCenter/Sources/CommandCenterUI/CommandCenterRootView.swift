import SwiftUI

public struct CommandCenterRootView: View {
    @Bindable var store: CommandCenterStore
    @Bindable var themeMonitor: DotfilesThemeMonitor

    public init(store: CommandCenterStore, themeMonitor: DotfilesThemeMonitor) {
        self.store = store
        self.themeMonitor = themeMonitor
    }

    public var body: some View {
        let theme = themeMonitor.palette

        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                TopBarView(store: store, theme: theme)

                HStack(spacing: 0) {
                    if store.sidebarVisible {
                        SidebarView(store: store, theme: theme)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                    }

                    Group {
                        switch store.activeSection {
                        case .overview:
                            OverviewView(store: store, theme: theme)
                        case .processes:
                            ProcessesView(store: store, theme: theme)
                        case .network:
                            NetworkView(store: store, theme: theme)
                        case .logs:
                            LogsView(store: store, theme: theme)
                        case .agents:
                            LaunchAgentsView(store: store, theme: theme)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }

            if let toast = store.toastMessage {
                HStack(spacing: 8) {
                    Circle()
                        .fill(store.toastIsWarning ? theme.orangeColor : theme.greenColor)
                        .frame(width: 7, height: 7)
                    Text(toast)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.fgColor)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.bg1Color))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.bg3Color, lineWidth: 1))
                .shadow(color: .black.opacity(0.28), radius: 12, y: 4)
                .padding(.bottom, 16)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .background(theme.bgDimColor)
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.accentColor)
        .foregroundStyle(theme.fgColor)
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 820, minHeight: 520)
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
    }
}
