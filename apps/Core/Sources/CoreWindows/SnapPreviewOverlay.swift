import AppKit
import Foundation
import QuartzCore

/// Native macOS drag-snap preview overlay using `NSVisualEffectView` (`.hudWindow`, `.behindWindow`)
/// with `NSColor.controlAccentColor` tint/border and a system-styled capsule `NSTextField` pill.
@MainActor
public final class SnapPreviewOverlay {
    private var window: NSWindow?
    private var effectView: NSVisualEffectView?
    private var tintView: SnapPreviewTintView?
    private var titlePillView: CapsuleLabelPillView?
    private var titleLabel: NSTextField?
    private var currentFrame: CGRect?
    private var currentTitle: String?
    private var isShowing = false
    private var isHiding = false
    private var visibilityToken: UInt64 = 0

    public init() {}

    public func show(quartzRect: CGRect, primaryScreenHeight: CGFloat, actionTitle: String? = nil) {
        let appKitRect = WindowGeometry.quartzToAppKit(rect: quartzRect, primaryScreenHeight: primaryScreenHeight)
        guard appKitRect.width > 1, appKitRect.height > 1 else {
            hide()
            return
        }

        let normalizedTitle = actionTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveTitle = (normalizedTitle?.isEmpty == false) ? normalizedTitle : nil

        let overlay = ensureWindow()
        tintView?.needsDisplay = true
        titlePillView?.needsDisplay = true

        if isShowing,
           !isHiding,
           currentFrame == appKitRect,
           currentTitle == effectiveTitle,
           overlay.isVisible {
            return
        }

        let shouldAnimateFrame = overlay.isVisible && isShowing && !isHiding
        currentFrame = appKitRect
        currentTitle = effectiveTitle
        isShowing = true
        isHiding = false
        visibilityToken &+= 1

        updateTitlePill(effectiveTitle)

        let insetX = min(4, appKitRect.width / 4)
        let insetY = min(4, appKitRect.height / 4)
        let targetFrame = appKitRect.insetBy(dx: insetX, dy: insetY)

        if !overlay.isVisible {
            overlay.setFrame(targetFrame, display: true, animate: false)
            overlay.alphaValue = 0
            overlay.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                overlay.animator().alphaValue = 1
            }
        } else if shouldAnimateFrame {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                ctx.allowsImplicitAnimation = true
                overlay.animator().setFrame(targetFrame, display: true)
                overlay.animator().alphaValue = 1
            }
        } else {
            // Re-showing mid-fade-out: snap cleanly to the new zone frame and fade back in.
            overlay.setFrame(targetFrame, display: true, animate: false)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                overlay.animator().alphaValue = 1
            }
        }
    }

    public func hide() {
        if !isShowing && (isHiding || window?.isVisible != true) {
            return
        }

        currentFrame = nil
        currentTitle = nil
        isShowing = false
        isHiding = true
        visibilityToken &+= 1
        let token = visibilityToken

        guard let overlay = window, overlay.isVisible else {
            isHiding = false
            return
        }

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            overlay.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.visibilityToken == token, !self.isShowing else { return }
                self.isHiding = false
                self.window?.orderOut(nil)
            }
        })
    }

    private func updateTitlePill(_ title: String?) {
        guard let titlePillView, let titleLabel else { return }
        if let title {
            titleLabel.stringValue = title
            titlePillView.isHidden = false
        } else {
            titleLabel.stringValue = ""
            titlePillView.isHidden = true
        }
    }

    private func ensureWindow() -> NSWindow {
        if let window {
            return window
        }

        let win = NSWindow(
            contentRect: .zero,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.isOpaque = false
        win.backgroundColor = .clear
        win.ignoresMouseEvents = true
        win.hasShadow = false
        win.level = .floating
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        let backdrop = NSVisualEffectView()
        backdrop.material = .hudWindow
        backdrop.blendingMode = .behindWindow
        backdrop.state = .active
        backdrop.wantsLayer = true
        backdrop.layer?.cornerRadius = 10
        backdrop.layer?.cornerCurve = .continuous
        backdrop.layer?.masksToBounds = true

        let tint = SnapPreviewTintView()
        tint.translatesAutoresizingMaskIntoConstraints = false

        let pill = CapsuleLabelPillView()
        pill.translatesAutoresizingMaskIntoConstraints = false
        pill.isHidden = true

        let label = NSTextField(labelWithString: "")
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.textColor = .labelColor
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.usesSingleLineMode = true
        label.cell?.truncatesLastVisibleLine = true
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        pill.contentContainer.addSubview(label)
        backdrop.addSubview(tint)
        backdrop.addSubview(pill)

        NSLayoutConstraint.activate([
            tint.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
            tint.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
            tint.topAnchor.constraint(equalTo: backdrop.topAnchor),
            tint.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor),

            label.leadingAnchor.constraint(equalTo: pill.contentContainer.leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(equalTo: pill.contentContainer.trailingAnchor, constant: -12),
            label.topAnchor.constraint(equalTo: pill.contentContainer.topAnchor, constant: 6),
            label.bottomAnchor.constraint(equalTo: pill.contentContainer.bottomAnchor, constant: -6),

            pill.centerXAnchor.constraint(equalTo: backdrop.centerXAnchor),
            pill.centerYAnchor.constraint(equalTo: backdrop.centerYAnchor),
            pill.widthAnchor.constraint(lessThanOrEqualTo: backdrop.widthAnchor, constant: -24)
        ])

        win.contentView = backdrop

        self.window = win
        self.effectView = backdrop
        self.tintView = tint
        self.titlePillView = pill
        self.titleLabel = label
        return win
    }
}

private final class SnapPreviewTintView: NSView {
    override var wantsUpdateLayer: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func updateLayer() {
        super.updateLayer()
        guard let layer else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer.cornerRadius = 10
            layer.cornerCurve = .continuous
            layer.borderWidth = 2.0
            layer.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor
            layer.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.85).cgColor
        }
    }
}

private final class CapsuleLabelPillView: NSView {
    let contentContainer = NSVisualEffectView()

    override var wantsUpdateLayer: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.material = .hudWindow
        contentContainer.blendingMode = .withinWindow
        contentContainer.state = .active
        addSubview(contentContainer)
        NSLayoutConstraint.activate([
            contentContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentContainer.topAnchor.constraint(equalTo: topAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
        layer?.cornerCurve = .circular
        layer?.masksToBounds = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func updateLayer() {
        super.updateLayer()
        guard let layer else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer.borderWidth = 1.0
            layer.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.55).cgColor
        }
    }
}
