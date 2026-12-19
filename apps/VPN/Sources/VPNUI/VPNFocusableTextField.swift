import AppKit
import DotfilesUI
import SwiftUI

/// AppKit-backed text/secure input field with auto-focus, Escape/Return hooks,
/// and a `2pt` `theme.accentColor` focus ring matching `DotfilesSearchContainer`.
struct VPNFocusableTextField: View {
    @Binding var text: String
    let placeholder: String
    let theme: DotfilesThemePalette
    var isSecure: Bool = false
    var autoFocus: Bool = false
    var selectAllOnFocus: Bool = false
    var accessibilityLabel: String? = nil
    var onSubmit: (() -> Void)? = nil
    var onCancel: (() -> Void)? = nil
    var trailingAccessory: AnyView? = nil

    @StateObject private var focusModel = DotfilesHoverModel()
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: 6) {
            VPNAppKitFieldRepresentable(
                text: $text,
                placeholder: placeholder,
                theme: theme,
                isSecure: isSecure,
                isEnabled: isEnabled,
                autoFocus: autoFocus,
                selectAllOnFocus: selectAllOnFocus,
                accessibilityLabel: accessibilityLabel ?? placeholder,
                onFocusChange: { focused in
                    focusModel.isFocused = focused
                },
                onSubmit: onSubmit,
                onCancel: onCancel
            )
            .frame(height: 20)

            if let trailingAccessory {
                trailingAccessory
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, trailingAccessory != nil ? 4 : 9)
        .frame(minHeight: 30)
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                .fill(theme.bg1Color)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                .strokeBorder(
                    (focusModel.isFocused && isEnabled) ? theme.accentColor : theme.cardBorderColor,
                    lineWidth: (focusModel.isFocused && isEnabled) ? DotfilesDesignTokens.focusRingWidth : 1
                )
        )
        .opacity(isEnabled ? 1.0 : 0.60)
    }
}

private struct VPNAppKitFieldRepresentable: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let theme: DotfilesThemePalette
    let isSecure: Bool
    let isEnabled: Bool
    let autoFocus: Bool
    let selectAllOnFocus: Bool
    let accessibilityLabel: String
    let onFocusChange: (Bool) -> Void
    let onSubmit: (() -> Void)?
    let onCancel: (() -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> VPNFieldContainerNSView {
        let container = VPNFieldContainerNSView()
        container.coordinator = context.coordinator
        container.configure(
            isSecure: isSecure,
            text: text,
            placeholder: placeholder,
            theme: theme,
            isEnabled: isEnabled,
            autoFocus: autoFocus,
            selectAllOnFocus: selectAllOnFocus,
            accessibilityLabel: accessibilityLabel
        )
        return container
    }

    func updateNSView(_ nsView: VPNFieldContainerNSView, context: Context) {
        context.coordinator.parent = self
        nsView.coordinator = context.coordinator
        nsView.update(
            isSecure: isSecure,
            text: text,
            placeholder: placeholder,
            theme: theme,
            isEnabled: isEnabled,
            accessibilityLabel: accessibilityLabel
        )
    }

    static func dismantleNSView(_ nsView: VPNFieldContainerNSView, coordinator: Coordinator) {
        coordinator.stopObservingWindow()
        nsView.coordinator = nil
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: VPNAppKitFieldRepresentable

        private weak var observedField: NSTextField?
        private weak var observedWindow: NSWindow?
        nonisolated(unsafe) private var firstResponderObservation: NSKeyValueObservation?
        private var desiredFocus: Bool = false
        private var reportedFocus: Bool = false
        private var focusDispatchPending: Bool = false

        init(parent: VPNAppKitFieldRepresentable) {
            self.parent = parent
        }

        deinit {
            firstResponderObservation?.invalidate()
        }

        func observeWindow(_ window: NSWindow?, for field: NSTextField?) {
            observedField = field
            guard let window else {
                stopObservingWindow()
                return
            }
            if observedWindow === window {
                evaluateFirstResponder(window: window)
                return
            }
            stopObservingWindow()
            observedWindow = window
            firstResponderObservation = window.observe(\.firstResponder, options: [.initial, .new]) { [weak self] win, _ in
                MainActor.assumeIsolated {
                    self?.evaluateFirstResponder(window: win)
                }
            }
        }

        func stopObservingWindow() {
            firstResponderObservation?.invalidate()
            firstResponderObservation = nil
            observedWindow = nil
            setDesiredFocus(false)
        }

        func evaluateFirstResponder(window: NSWindow?) {
            guard let window, let field = observedField else {
                setDesiredFocus(false)
                return
            }
            let responder = window.firstResponder
            let isField = (responder === field)
            let isEditor = (field.currentEditor() != nil && responder === field.currentEditor())
            let isTextViewDelegate = ((responder as? NSTextView)?.delegate as AnyObject?) === field
            setDesiredFocus(isField || isEditor || isTextViewDelegate)
        }

        func handleFocusChanged(_ focused: Bool) {
            if focused {
                setDesiredFocus(true)
            } else {
                evaluateFirstResponder(window: observedWindow)
            }
        }

        private func setDesiredFocus(_ focused: Bool) {
            desiredFocus = focused
            guard !focusDispatchPending else { return }
            focusDispatchPending = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.focusDispatchPending = false
                guard self.reportedFocus != self.desiredFocus else { return }
                self.reportedFocus = self.desiredFocus
                self.parent.onFocusChange(self.reportedFocus)
            }
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            setDesiredFocus(true)
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            evaluateFirstResponder(window: observedWindow)
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                if let onCancel = parent.onCancel {
                    onCancel()
                    return true
                }
                return false
            }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                if let onSubmit = parent.onSubmit {
                    onSubmit()
                    return true
                }
            }
            return false
        }
    }
}

@MainActor
private final class VPNFieldContainerNSView: NSView {
    weak var coordinator: VPNAppKitFieldRepresentable.Coordinator?

    private var activeField: NSTextField?
    private var currentIsSecure: Bool = false
    private var shouldAutoFocus: Bool = false
    private var shouldSelectAllOnFocus: Bool = false
    private var didAutoFocus: Bool = false

    override var acceptsFirstResponder: Bool { true }

    func configure(
        isSecure: Bool,
        text: String,
        placeholder: String,
        theme: DotfilesThemePalette,
        isEnabled: Bool,
        autoFocus: Bool,
        selectAllOnFocus: Bool,
        accessibilityLabel: String
    ) {
        self.shouldAutoFocus = autoFocus
        self.shouldSelectAllOnFocus = selectAllOnFocus
        installField(
            isSecure: isSecure,
            text: text,
            placeholder: placeholder,
            theme: theme,
            isEnabled: isEnabled,
            accessibilityLabel: accessibilityLabel,
            preserveFocus: false
        )
    }

    func update(
        isSecure: Bool,
        text: String,
        placeholder: String,
        theme: DotfilesThemePalette,
        isEnabled: Bool,
        accessibilityLabel: String
    ) {
        if currentIsSecure != isSecure || activeField == nil {
            let wasFocused = isFieldFocused()
            installField(
                isSecure: isSecure,
                text: text,
                placeholder: placeholder,
                theme: theme,
                isEnabled: isEnabled,
                accessibilityLabel: accessibilityLabel,
                preserveFocus: wasFocused
            )
            return
        }

        guard let field = activeField else { return }
        field.textColor = theme.nsFgOnBg1Color
        field.placeholderAttributedString = placeholderAttributedString(placeholder, theme: theme)
        field.isEnabled = isEnabled
        field.isEditable = isEnabled
        field.setAccessibilityLabel(accessibilityLabel)
        if field.stringValue != text {
            field.stringValue = text
        }
        coordinator?.observeWindow(window, for: field)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        coordinator?.observeWindow(window, for: activeField)
        guard shouldAutoFocus, !didAutoFocus, window != nil else { return }
        didAutoFocus = true
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window, let field = self.activeField, field.isEnabled else { return }
            window.makeFirstResponder(field)
            if self.shouldSelectAllOnFocus {
                field.currentEditor()?.selectAll(nil)
            }
            self.coordinator?.evaluateFirstResponder(window: window)
        }
    }

    private func isFieldFocused() -> Bool {
        guard let window, let field = activeField else { return false }
        if window.firstResponder === field {
            return true
        }
        if let editor = field.currentEditor(), window.firstResponder === editor {
            return true
        }
        if ((window.firstResponder as? NSTextView)?.delegate as AnyObject?) === field {
            return true
        }
        return false
    }

    private func installField(
        isSecure: Bool,
        text: String,
        placeholder: String,
        theme: DotfilesThemePalette,
        isEnabled: Bool,
        accessibilityLabel: String,
        preserveFocus: Bool
    ) {
        activeField?.removeFromSuperview()
        currentIsSecure = isSecure

        let field: NSTextField
        if isSecure {
            let secure = VPNInnerSecureTextField()
            secure.onFocusChange = { [weak self] focused in
                self?.coordinator?.handleFocusChanged(focused)
            }
            secure.onWindowChanged = { [weak self, weak secure] win in
                self?.coordinator?.observeWindow(win, for: secure)
            }
            secure.onCancel = { [weak self] in
                self?.coordinator?.parent.onCancel?()
            }
            field = secure
        } else {
            let plain = VPNInnerTextField()
            plain.onFocusChange = { [weak self] focused in
                self?.coordinator?.handleFocusChanged(focused)
            }
            plain.onWindowChanged = { [weak self, weak plain] win in
                self?.coordinator?.observeWindow(win, for: plain)
            }
            plain.onCancel = { [weak self] in
                self?.coordinator?.parent.onCancel?()
            }
            field = plain
        }

        field.translatesAutoresizingMaskIntoConstraints = false
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: 13, weight: .regular)
        field.textColor = theme.nsFgOnBg1Color
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.placeholderAttributedString = placeholderAttributedString(placeholder, theme: theme)
        field.stringValue = text
        field.isEnabled = isEnabled
        field.isEditable = isEnabled
        field.setAccessibilityLabel(accessibilityLabel)
        field.delegate = coordinator

        addSubview(field)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: leadingAnchor),
            field.trailingAnchor.constraint(equalTo: trailingAnchor),
            field.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        activeField = field
        coordinator?.observeWindow(window, for: field)

        if preserveFocus, let window, isEnabled {
            DispatchQueue.main.async { [weak self, weak field, weak window] in
                guard let field, let window else { return }
                window.makeFirstResponder(field)
                if let editor = field.currentEditor() {
                    let end = (editor.string as NSString).length
                    editor.selectedRange = NSRange(location: end, length: 0)
                }
                self?.coordinator?.evaluateFirstResponder(window: window)
            }
        }
    }

    private func placeholderAttributedString(_ placeholder: String, theme: DotfilesThemePalette) -> NSAttributedString {
        NSAttributedString(
            string: placeholder,
            attributes: [
                .foregroundColor: theme.nsFgMutedColor,
                .font: NSFont.systemFont(ofSize: 13, weight: .regular)
            ]
        )
    }
}

private final class VPNInnerTextField: NSTextField {
    var onFocusChange: ((Bool) -> Void)?
    var onWindowChanged: ((NSWindow?) -> Void)?
    var onCancel: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindowChanged?(window)
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            onFocusChange?(true)
        }
        return accepted
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

private final class VPNInnerSecureTextField: NSSecureTextField {
    var onFocusChange: ((Bool) -> Void)?
    var onWindowChanged: ((NSWindow?) -> Void)?
    var onCancel: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindowChanged?(window)
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            onFocusChange?(true)
        }
        return accepted
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}
