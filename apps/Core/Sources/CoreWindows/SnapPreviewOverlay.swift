import AppKit
import DotfilesUI
import Foundation
import QuartzCore

/// Native macOS drag-snap preview overlay themed with `DotfilesThemePalette`,
/// supporting opaque Reduce Transparency fallback and Reduce Motion compliance.
@MainActor
public final class SnapPreviewOverlay {
    private var window: NSWindow?
    private var containerView: NSView?
    private var effectView: NSVisualEffectView?
    private var tintView: SnapPreviewTintView?
    private var titlePillView: CapsuleLabelPillView?
    private var titleLabel: NSTextField?
    private var theme: DotfilesThemePalette
    private var currentFrame: CGRect?
    private var currentTitle: String?
    private var isShowing = false
    private var isHiding = false
    private var visibilityToken: UInt64 = 0

    public init(theme: DotfilesThemePalette = .everforestDark) {
        self.theme = theme
    }

    public func updateTheme(_ palette: DotfilesThemePalette) {
        self.theme = palette
        applyAppearanceAndTransparency()
    }

    public func show(quartzRect: CGRect, primaryScreenHeight: CGFloat, actionTitle: String? = nil) {
        let appKitRect = WindowGeometry.quartzToAppKit(rect: quartzRect, primaryScreenHeight: primaryScreenHeight)
        guard appKitRect.width > 1, appKitRect.height > 1 else {
            hide()
            return
        }

        let normalizedTitle = actionTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveTitle = (normalizedTitle?.isEmpty == false) ? normalizedTitle : nil

        let overlay = ensureWindow()
        applyAppearanceAndTransparency()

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
        let reduceMotion = DotfilesMotion.systemReduceMotion

        if reduceMotion {
            overlay.setFrame(targetFrame, display: true, animate: false)
            overlay.alphaValue = 1
            overlay.orderFrontRegardless()
        } else if !overlay.isVisible {
            overlay.setFrame(targetFrame, display: true, animate: false)
            overlay.alphaValue = 0
            overlay.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = DotfilesMotion.quickDuration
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
                ctx.duration = DotfilesMotion.quickDuration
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
        visibilityToken &+= 1
        let token = visibilityToken

        guard let overlay = window, overlay.isVisible else {
            isHiding = false
            return
        }

        if DotfilesMotion.systemReduceMotion {
            isHiding = false
            overlay.orderOut(nil)
            return
        }

        isHiding = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = DotfilesMotion.quickDuration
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

    private func applyAppearanceAndTransparency() {
        let reduceTransparency = DotfilesMotion.systemReduceTransparency
        window?.appearance = theme.nsAppearance
        effectView?.isHidden = reduceTransparency
        tintView?.update(theme: theme, reduceTransparency: reduceTransparency)
        titlePillView?.update(theme: theme, reduceTransparency: reduceTransparency)
        titleLabel?.textColor = reduceTransparency ? theme.nsFgOnBgDimColor : theme.nsFgOnBg1Color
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
        win.appearance = theme.nsAppearance

        let container = NSView()
        container.wantsLayer = true
        container.layer?.cornerRadius = 10
        container.layer?.cornerCurve = .continuous
        container.layer?.masksToBounds = true

        let backdrop = NSVisualEffectView()
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        backdrop.material = .hudWindow
        backdrop.blendingMode = .behindWindow
        backdrop.state = .active

        let tint = SnapPreviewTintView()
        tint.translatesAutoresizingMaskIntoConstraints = false

        let pill = CapsuleLabelPillView()
        pill.translatesAutoresizingMaskIntoConstraints = false
        pill.isHidden = true

        let label = NSTextField(labelWithString: "")
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.textColor = theme.nsFgOnBg1Color
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.usesSingleLineMode = true
        label.cell?.truncatesLastVisibleLine = true
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        pill.contentContainer.addSubview(label)
        container.addSubview(backdrop)
        container.addSubview(tint)
        container.addSubview(pill)

        NSLayoutConstraint.activate([
            backdrop.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            backdrop.topAnchor.constraint(equalTo: container.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: container.bottomAnchor),

            tint.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            tint.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            tint.topAnchor.constraint(equalTo: container.topAnchor),
            tint.bottomAnchor.constraint(equalTo: container.bottomAnchor),

            label.leadingAnchor.constraint(equalTo: pill.contentContainer.leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(equalTo: pill.contentContainer.trailingAnchor, constant: -12),
            label.topAnchor.constraint(equalTo: pill.contentContainer.topAnchor, constant: 6),
            label.bottomAnchor.constraint(equalTo: pill.contentContainer.bottomAnchor, constant: -6),

            pill.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            pill.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            pill.widthAnchor.constraint(lessThanOrEqualTo: container.widthAnchor, constant: -24)
        ])

        win.contentView = container

        self.window = win
        self.containerView = container
        self.effectView = backdrop
        self.tintView = tint
        self.titlePillView = pill
        self.titleLabel = label
        applyAppearanceAndTransparency()
        return win
    }
}

private final class SnapPreviewTintView: NSView {
    private var theme: DotfilesThemePalette = .everforestDark
    private var reduceTransparency: Bool = false

    override var wantsUpdateLayer: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(theme: DotfilesThemePalette, reduceTransparency: Bool) {
        self.theme = theme
        self.reduceTransparency = reduceTransparency
        needsDisplay = true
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
            if reduceTransparency {
                layer.borderWidth = 2.5
                layer.backgroundColor = theme.nsBgColor.withAlphaComponent(0.92).cgColor
                layer.borderColor = theme.nsAccentColor.cgColor
            } else {
                layer.borderWidth = 2.0
                layer.backgroundColor = theme.nsAccentColor.withAlphaComponent(0.16).cgColor
                layer.borderColor = theme.nsAccentColor.withAlphaComponent(0.85).cgColor
            }
        }
    }
}

private final class CapsuleLabelPillView: NSView {
    let contentContainer = NSView()
    private let effectView = NSVisualEffectView()
    private var theme: DotfilesThemePalette = .everforestDark
    private var reduceTransparency: Bool = false

    override var wantsUpdateLayer: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        effectView.translatesAutoresizingMaskIntoConstraints = false
        effectView.material = .hudWindow
        effectView.blendingMode = .withinWindow
        effectView.state = .active

        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.wantsLayer = true

        addSubview(effectView)
        addSubview(contentContainer)
        NSLayoutConstraint.activate([
            effectView.leadingAnchor.constraint(equalTo: leadingAnchor),
            effectView.trailingAnchor.constraint(equalTo: trailingAnchor),
            effectView.topAnchor.constraint(equalTo: topAnchor),
            effectView.bottomAnchor.constraint(equalTo: bottomAnchor),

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

    func update(theme: DotfilesThemePalette, reduceTransparency: Bool) {
        self.theme = theme
        self.reduceTransparency = reduceTransparency
        effectView.isHidden = reduceTransparency
        needsDisplay = true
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
            if reduceTransparency {
                layer.backgroundColor = theme.nsBgDimColor.cgColor
                layer.borderWidth = 1.5
                layer.borderColor = theme.nsAccentColor.cgColor
            } else {
                layer.backgroundColor = theme.nsBgDimColor.withAlphaComponent(0.60).cgColor
                layer.borderWidth = 1.0
                layer.borderColor = theme.nsAccentColor.withAlphaComponent(0.60).cgColor
            }
        }
    }
}
