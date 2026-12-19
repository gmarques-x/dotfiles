import CommandCenterCore
import Darwin
import SwiftUI

public struct CommandCenterRootView: View {
    @Bindable var store: CommandCenterStore
    @Bindable var themeMonitor: DotfilesThemeMonitor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
                            .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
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
                .animation(
                    DotfilesMotion.animation(.easeInOut(duration: 0.16), reduceMotion: reduceMotion),
                    value: store.sidebarVisible
                )
            }

            if let toast = store.toastMessage {
                let toastDotColor = theme.statusForegroundColor(for: store.toastIsWarning ? .orange : .green)
                HStack(spacing: 8) {
                    Circle()
                        .fill(toastDotColor)
                        .frame(width: 7, height: 7)
                    Text(toast)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.fgOnBg1Color)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.bg1Color))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))
                .shadow(color: .black.opacity(0.28), radius: 12, y: 4)
                .padding(.bottom, 16)
                .allowsHitTesting(false)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(toast)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(
            DotfilesMotion.animation(.easeOut(duration: DotfilesMotion.standardDuration), reduceMotion: reduceMotion),
            value: store.toastMessage
        )
        .background(theme.bgDimColor)
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.accentColor)
        .foregroundStyle(theme.fgOnBgColor)
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 820, minHeight: 520)
        .confirmationDialog(
            store.pendingKillConfirmTitle,
            isPresented: Binding(
                get: { store.pendingKillPID != nil },
                set: { if !$0 { store.cancelPendingKill() } }
            ),
            titleVisibility: .visible
        ) {
            Button(store.pendingKillConfirmTitle, role: .destructive) {
                store.confirmPendingKill()
            }
            Button("Cancel", role: .cancel) {
                store.cancelPendingKill()
            }
        } message: {
            if let pid = store.pendingKillPID {
                let targetName = store.pendingKillTargetName ?? "PID \(pid)"
                if store.pendingKillSignal == SIGKILL {
                    Text("Force kill \(targetName) (PID \(pid)) with \(store.pendingKillSignalLabel)? Unsaved work in this process will be lost immediately.")
                } else {
                    Text("Send \(store.pendingKillSignalLabel) to \(targetName) (PID \(pid))?")
                }
            }
        }
        .confirmationDialog(
            store.pendingAgentAction.map { "\($0.kind.rawValue) Launch Agent?" } ?? "Confirm Agent Action",
            isPresented: Binding(
                get: { store.pendingAgentAction != nil },
                set: { if !$0 { store.cancelPendingAgentAction() } }
            ),
            titleVisibility: .visible
        ) {
            if let pending = store.pendingAgentAction {
                Button(
                    pending.kind == .stop ? "Stop Agent" : "Restart Agent",
                    role: pending.kind == .stop ? .destructive : nil
                ) {
                    store.confirmPendingAgentAction()
                }
                Button("Cancel", role: .cancel) {
                    store.cancelPendingAgentAction()
                }
            }
        } message: {
            if let pending = store.pendingAgentAction {
                Text("\(pending.kind.rawValue) \(pending.agent.label) in \(pending.agent.domain)?")
            }
        }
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
