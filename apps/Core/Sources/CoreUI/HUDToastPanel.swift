import AppKit
import SwiftUI

/// Visual tone for the floating Core status toast.
public enum HUDToastTone: Sendable {
    case info
    case success
    case warning
    case error

    public var systemImage: String {
        switch self {
        case .info: return "info.circle.fill"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    public var tintColor: Color {
        switch self {
        case .info: return .accentColor
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }
}

/// Non-activating native `.regularMaterial` floating HUD toast panel for runtime notices and errors.
@MainActor
public final class HUDToastPanel {
    private var panel: NSPanel?
    private var hostingController: NSHostingController<HUDToastView>?
    private var dismissTask: Task<Void, Never>?
    private var showGeneration: UInt64 = 0

    public init() {}

    public func show(
        message: String,
        tone: HUDToastTone = .warning,
        actionTitle: String? = nil,
        duration: TimeInterval = 4.0,
        onAction: (() -> Void)? = nil
    ) {
        dismissTask?.cancel()
        dismissTask = nil
        showGeneration &+= 1

        let view = HUDToastView(
            message: message,
            tone: tone,
            actionTitle: actionTitle,
            onAction: { [weak self] in
                self?.dismiss(animated: true)
                onAction?()
            },
            onDismiss: { [weak self] in
                self?.dismiss(animated: true)
            }
        )

        let panel = ensurePanel(rootView: view)
        let wasVisible = panel.isVisible && panel.alphaValue > 0.1
        hostingController?.rootView = view
        hostingController?.view.layoutSubtreeIfNeeded()

        let fittingSize = hostingController?.view.fittingSize ?? NSSize(width: 380, height: 48)
        let targetSize = NSSize(
            width: min(max(ceil(fittingSize.width), 280), 480),
            height: max(ceil(fittingSize.height), 44)
        )

        let screen = screenForToast()
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let targetFrame = NSRect(
            origin: NSPoint(
                x: round(visibleFrame.midX - targetSize.width / 2.0),
                y: round(visibleFrame.maxY - targetSize.height - 20.0)
            ),
            size: targetSize
        )

        if wasVisible {
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(targetFrame, display: true)
                panel.animator().alphaValue = 1.0
            }
        } else {
            panel.setFrame(targetFrame, display: true)
            panel.alphaValue = 0.0
            panel.orderFrontRegardless()

            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1.0
            }
        }
        panel.invalidateShadow()

        NSAccessibility.post(
            element: NSApp as Any,
            notification: .announcementRequested,
            userInfo: [
                .announcement: message,
                .priority: NSAccessibilityPriorityLevel.high.rawValue
            ]
        )

        let clampedDuration = max(1.5, duration)
        dismissTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(clampedDuration))
            } catch {
                return
            }
            self?.dismiss(animated: true)
        }
    }

    public func dismiss(animated: Bool = true) {
        dismissTask?.cancel()
        dismissTask = nil
        guard let panel, panel.isVisible else { return }

        if !animated {
            panel.orderOut(nil)
            return
        }

        let expectedGeneration = showGeneration
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.20
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.showGeneration == expectedGeneration else { return }
                self.panel?.orderOut(nil)
            }
        })
    }

    private func ensurePanel(rootView: HUDToastView) -> NSPanel {
        if let existing = panel {
            return existing
        }

        let hosting = NSHostingController(rootView: rootView)
        hosting.view.wantsLayer = true
        hosting.view.layer?.backgroundColor = NSColor.clear.cgColor

        let p = ToastNSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 48),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        p.hidesOnDeactivate = false
        p.isMovable = false
        p.contentViewController = hosting

        self.hostingController = hosting
        self.panel = p
        return p
    }

    private func screenForToast() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        if let underMouse = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) {
            return underMouse
        }
        return NSScreen.main ?? NSScreen.screens.first
    }
}

private final class ToastNSPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private struct HUDToastView: View {
    let message: String
    let tone: HUDToastTone
    let actionTitle: String?
    let onAction: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: tone.systemImage)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tone.tintColor)
                .accessibilityHidden(true)

            Text(message)
                .font(.callout.weight(.medium))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(3)

            Spacer(minLength: 4)

            if let actionTitle {
                Button(actionTitle, action: onAction)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Circle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        )
    }
}
