import AppKit
import DotfilesUI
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

    public var semantic: DotfilesSemanticColor {
        switch self {
        case .info: return .blue
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }

    public func color(in theme: DotfilesThemePalette) -> Color {
        theme.statusForegroundColor(for: semantic)
    }
}

@MainActor
@Observable
internal final class HUDToastViewModel {
    var message: String = ""
    var tone: HUDToastTone = .warning
    var actionTitle: String?
    var theme: DotfilesThemePalette = .everforestDark
    var onAction: () -> Void = {}
    var onDismiss: () -> Void = {}
    var onHoverChange: (Bool) -> Void = { _ in }
}

private struct QueuedToast {
    let message: String
    let tone: HUDToastTone
    let actionTitle: String?
    let duration: TimeInterval
    let onAction: (() -> Void)?
}

/// Non-activating themed floating HUD toast panel for runtime notices and errors,
/// supporting FIFO queueing, hover-to-pause auto-dismiss, Reduce Motion, and Reduce Transparency.
@MainActor
public final class HUDToastPanel {
    private static let maxQueueCount = 8

    private var panel: NSPanel?
    private var hostingController: NSHostingController<HUDToastView>?
    private let viewModel = HUDToastViewModel()
    private var dismissTask: Task<Void, Never>?
    private var showGeneration: UInt64 = 0

    private var queue: [QueuedToast] = []
    private var isShowingToast = false
    private var isHovered = false
    private var remainingDuration: TimeInterval = 4.0
    private var timerStartedAt: Date?

    public init() {}

    public func updateTheme(_ palette: DotfilesThemePalette) {
        viewModel.theme = palette
        panel?.appearance = palette.nsAppearance
    }

    public func show(
        message: String,
        tone: HUDToastTone = .warning,
        actionTitle: String? = nil,
        duration: TimeInterval = 4.0,
        onAction: (() -> Void)? = nil
    ) {
        let entry = QueuedToast(
            message: message,
            tone: tone,
            actionTitle: actionTitle,
            duration: max(1.5, duration),
            onAction: onAction
        )

        if isShowingToast {
            // Avoid flooding the queue with identical consecutive messages.
            if viewModel.message == message && queue.isEmpty {
                return
            }
            if queue.last?.message == message {
                return
            }
            if queue.count >= Self.maxQueueCount {
                queue.removeFirst()
            }
            queue.append(entry)
            return
        }

        presentNow(entry)
    }

    public func dismiss(animated: Bool = true) {
        dismissTask?.cancel()
        dismissTask = nil
        timerStartedAt = nil
        isHovered = false

        if !animated {
            queue.removeAll()
        }

        guard let panel, panel.isVisible || isShowingToast else {
            isShowingToast = false
            return
        }

        isShowingToast = false
        showGeneration &+= 1

        if !queue.isEmpty && animated {
            let next = queue.removeFirst()
            presentNow(next)
            return
        }

        let reduceMotion = DotfilesMotion.systemReduceMotion
        if !animated || reduceMotion {
            panel.orderOut(nil)
            return
        }

        let expectedGeneration = showGeneration
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = DotfilesMotion.standardDuration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.showGeneration == expectedGeneration else { return }
                self.panel?.orderOut(nil)
            }
        })
    }

    private func presentNow(_ entry: QueuedToast) {
        dismissTask?.cancel()
        dismissTask = nil
        showGeneration &+= 1
        isShowingToast = true
        isHovered = false
        remainingDuration = entry.duration
        timerStartedAt = nil

        viewModel.message = entry.message
        viewModel.tone = entry.tone
        viewModel.actionTitle = entry.actionTitle
        viewModel.onAction = { [weak self] in
            self?.dismiss(animated: true)
            entry.onAction?()
        }
        viewModel.onDismiss = { [weak self] in
            self?.dismiss(animated: true)
        }
        viewModel.onHoverChange = { [weak self] hovering in
            self?.handleHoverChanged(hovering)
        }

        let panel = ensurePanel()
        panel.appearance = viewModel.theme.nsAppearance
        let wasVisible = panel.isVisible && panel.alphaValue > 0.1
        let targetSize = Self.measureToastSize(
            for: hostingController,
            minWidth: 280,
            maxWidth: 480,
            minHeight: 44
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

        let reduceMotion = DotfilesMotion.systemReduceMotion
        if reduceMotion {
            panel.setFrame(targetFrame, display: true)
            panel.alphaValue = 1.0
            panel.orderFrontRegardless()
        } else if wasVisible {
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
                ctx.duration = DotfilesMotion.standardDuration
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1.0
            }
        }
        panel.invalidateShadow()

        NSAccessibility.post(
            element: NSApp as Any,
            notification: .announcementRequested,
            userInfo: [
                .announcement: entry.message,
                .priority: NSAccessibilityPriorityLevel.high.rawValue
            ]
        )

        scheduleDismissTimer(after: remainingDuration)
    }

    private func handleHoverChanged(_ hovering: Bool) {
        guard isShowingToast, isHovered != hovering else { return }
        isHovered = hovering
        if hovering {
            dismissTask?.cancel()
            dismissTask = nil
            if let started = timerStartedAt {
                let elapsed = Date().timeIntervalSince(started)
                remainingDuration = max(0.8, remainingDuration - elapsed)
                timerStartedAt = nil
            }
        } else {
            scheduleDismissTimer(after: remainingDuration)
        }
    }

    private func scheduleDismissTimer(after seconds: TimeInterval) {
        dismissTask?.cancel()
        timerStartedAt = Date()
        let generation = showGeneration
        dismissTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(seconds))
            } catch {
                return
            }
            guard let self, self.showGeneration == generation, !self.isHovered else { return }
            self.dismiss(animated: true)
        }
    }

    private func ensurePanel() -> NSPanel {
        if let existing = panel {
            return existing
        }

        let hosting = NSHostingController(rootView: HUDToastView(model: viewModel))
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

    internal static func measureToastSize(
        for hostingController: NSHostingController<HUDToastView>?,
        minWidth: CGFloat = 280,
        maxWidth: CGFloat = 480,
        minHeight: CGFloat = 44
    ) -> NSSize {
        guard let hostingController else {
            return NSSize(width: 380, height: 48)
        }
        hostingController.view.layoutSubtreeIfNeeded()
        let unconstrained = hostingController.view.fittingSize
        if unconstrained.width <= maxWidth {
            return NSSize(
                width: max(ceil(unconstrained.width), minWidth),
                height: max(ceil(unconstrained.height), minHeight)
            )
        }
        let wrapped = hostingController.sizeThatFits(in: NSSize(width: maxWidth, height: 600))
        return NSSize(
            width: min(max(ceil(wrapped.width), minWidth), maxWidth),
            height: max(ceil(wrapped.height), minHeight)
        )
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

internal struct HUDToastView: View {
    @Bindable var model: HUDToastViewModel
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let theme = model.theme
        let useOpaqueFallback = reduceTransparency || DotfilesMotion.systemReduceTransparency
        let toneColor = model.tone.color(in: theme)

        HStack(spacing: 10) {
            Image(systemName: model.tone.systemImage)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(toneColor)
                .accessibilityHidden(true)

            Text(model.message)
                .font(.callout.weight(.medium))
                .foregroundStyle(useOpaqueFallback ? theme.fgOnBgDimColor : theme.fgOnBg1Color)
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(4)

            Spacer(minLength: 4)

            if let actionTitle = model.actionTitle {
                Button(actionTitle, action: model.onAction)
                    .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
            }

            Button(action: model.onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.fgMutedColor)
                    .frame(
                        minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                        minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 12))
            .accessibilityLabel("Dismiss notification")
            .help("Dismiss")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background {
            if useOpaqueFallback {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(theme.bgDimColor)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(.regularMaterial)
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(theme.bgDimColor.opacity(0.68))
                }
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    useOpaqueFallback ? toneColor.opacity(0.65) : theme.cardBorderColor,
                    lineWidth: useOpaqueFallback ? 1.5 : 1
                )
        )
        .onHover { hovering in
            model.onHoverChange(hovering)
        }
    }
}
