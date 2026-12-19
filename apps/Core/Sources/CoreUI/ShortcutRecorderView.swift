import AppKit
import CoreConfig
import CoreWindows
import DotfilesUI
import SwiftUI

/// Coordinates single active shortcut recorder across Settings and notifies EventPipeline to pause hotkey interception.
/// Observes window close, window resign-key, and app resign-active notifications so recording can never get stuck.
@MainActor
@Observable
public final class ShortcutRecordingCoordinator: NSObject {
    public static let shared = ShortcutRecordingCoordinator()
    @ObservationIgnored public var onRecordingChanged: ((Bool) -> Void)?
    @ObservationIgnored public var isEventTapActive: (() -> Bool)?

    public private(set) var activeRecorderID: String?
    public private(set) var inlineHint: String?
    public private(set) var liveModifiers: ModifierFlags = []

    @ObservationIgnored private weak var activeWindow: NSWindow?
    @ObservationIgnored private var allowsBareFunctionKeys = false
    @ObservationIgnored private var onCapture: ((KeyShortcut) -> Void)?
    @ObservationIgnored private var onClear: (() -> Void)?
    @ObservationIgnored nonisolated(unsafe) private var keyMonitor: Any?
    @ObservationIgnored nonisolated(unsafe) private var flagsMonitor: Any?
    @ObservationIgnored private var hintClearTask: Task<Void, Never>?

    private override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(
            self,
            selector: #selector(handleWindowLifecycleNotification(_:)),
            name: NSWindow.willCloseNotification,
            object: nil
        )
        center.addObserver(
            self,
            selector: #selector(handleWindowLifecycleNotification(_:)),
            name: NSWindow.didResignKeyNotification,
            object: nil
        )
        center.addObserver(
            self,
            selector: #selector(handleAppResignActive(_:)),
            name: NSApplication.didResignActiveNotification,
            object: nil
        )
    }

    deinit {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        if let flagsMonitor {
            NSEvent.removeMonitor(flagsMonitor)
        }
    }

    public var isRecording: Bool {
        activeRecorderID != nil
    }

    public func toggleRecording(
        recorderID: String,
        window: NSWindow?,
        allowsBareFunctionKeys: Bool = false,
        onCapture: @escaping (KeyShortcut) -> Void,
        onClear: @escaping () -> Void
    ) {
        if activeRecorderID == recorderID {
            stopRecording()
        } else {
            beginRecording(
                recorderID: recorderID,
                window: window,
                allowsBareFunctionKeys: allowsBareFunctionKeys,
                onCapture: onCapture,
                onClear: onClear
            )
        }
    }

    public func beginRecording(
        recorderID: String,
        window: NSWindow?,
        allowsBareFunctionKeys: Bool = false,
        onCapture: @escaping (KeyShortcut) -> Void,
        onClear: @escaping () -> Void
    ) {
        stopRecording()
        activeRecorderID = recorderID
        activeWindow = window ?? NSApp?.keyWindow
        self.allowsBareFunctionKeys = allowsBareFunctionKeys
        self.onCapture = onCapture
        self.onClear = onClear
        inlineHint = nil
        liveModifiers = Self.modifierFlags(from: NSEvent.modifierFlags)
        onRecordingChanged?(true)

        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.liveModifiers = Self.modifierFlags(from: event.modifierFlags)
            return event
        }

        // When EventTap is running, EventPipeline captures and consumes keyDown at the session tap
        // so active macOS shortcuts (like Ctrl+Up or Hyper+[) are recorded instead of firing in WindowServer.
        // Fall back to a local NSEvent monitor only when the event tap is inactive (e.g. missing permissions).
        if isEventTapActive?() != true {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self else { return event }
                let mods = Self.modifierFlags(from: event.modifierFlags)
                return self.handleRecordedKey(keyCode: event.keyCode, modifiers: mods) ? nil : event
            }
        }
    }

    @discardableResult
    public func handleRecordedKey(keyCode: UInt16, modifiers: ModifierFlags) -> Bool {
        guard isRecording else { return false }

        // Plain Escape cancels recording
        if keyCode == 53 && modifiers.isEmpty {
            stopRecording()
            return true
        }

        // Plain Backspace (51) or Forward Delete (117) clears shortcut and stops recording
        if (keyCode == 51 || keyCode == 117) && modifiers.isEmpty {
            let clearAction = onClear
            stopRecording()
            clearAction?()
            return true
        }

        let isAllowed = !modifiers.isEmpty
            || (allowsBareFunctionKeys && SymbolicHotkeysReader.isFunctionKey(keyCode))
        guard isAllowed else {
            showInlineHint(
                allowsBareFunctionKeys
                    ? "Include a modifier, Hyper, or use F1–F20"
                    : "Include ⌘, ⌥, ⌃, or Hyper"
            )
            return true
        }

        if modifiers == [.shift] && !SymbolicHotkeysReader.isFunctionKey(keyCode) {
            showInlineHint("Shift alone cannot be used — add ⌘, ⌥, ⌃, or Hyper")
            return true
        }

        let recorded = KeyShortcut(keyCode: keyCode, modifiers: modifiers)
        let captureAction = onCapture
        stopRecording()
        captureAction?(recorded)
        return true
    }

    public func stopRecording(ifMatching recorderID: String? = nil) {
        if let recorderID, activeRecorderID != recorderID {
            return
        }
        hintClearTask?.cancel()
        hintClearTask = nil
        inlineHint = nil
        liveModifiers = []

        let wasActive = (activeRecorderID != nil) || (keyMonitor != nil) || (flagsMonitor != nil)
        activeRecorderID = nil
        activeWindow = nil
        allowsBareFunctionKeys = false
        onCapture = nil
        onClear = nil

        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let flagsMonitor {
            NSEvent.removeMonitor(flagsMonitor)
            self.flagsMonitor = nil
        }

        if wasActive {
            onRecordingChanged?(false)
        }
    }

    public func cancelActiveRecording() {
        stopRecording()
    }

    private func showInlineHint(_ text: String) {
        inlineHint = text
        NSAccessibility.post(
            element: NSApp as Any,
            notification: .announcementRequested,
            userInfo: [
                .announcement: text,
                .priority: NSAccessibilityPriorityLevel.high.rawValue
            ]
        )
        hintClearTask?.cancel()
        hintClearTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(2.5))
            } catch {
                return
            }
            self?.inlineHint = nil
        }
    }

    private static func modifierFlags(from raw: NSEvent.ModifierFlags) -> ModifierFlags {
        let filtered = raw.intersection([.command, .option, .control, .shift])
        var mods: ModifierFlags = []
        if filtered.contains(.control) { mods.insert(.control) }
        if filtered.contains(.option)  { mods.insert(.option) }
        if filtered.contains(.shift)   { mods.insert(.shift) }
        if filtered.contains(.command) { mods.insert(.command) }
        return mods
    }

    @objc private func handleWindowLifecycleNotification(_ notification: Notification) {
        guard activeRecorderID != nil else { return }
        if let activeWindow, let notifWindow = notification.object as? NSWindow, notifWindow !== activeWindow {
            return
        }
        stopRecording()
    }

    @objc private func handleAppResignActive(_ notification: Notification) {
        guard activeRecorderID != nil else { return }
        stopRecording()
    }
}

public struct ShortcutRecorderView: View {
    @Binding var shortcut: KeyShortcut?
    var placeholder: String
    var actionLabel: String
    var recorderID: String
    var hasConflict: Bool
    var allowsBareFunctionKeys: Bool
    var keyboardLayout: KeyboardLayoutSnapshot?

    private let coordinator = ShortcutRecordingCoordinator.shared
    @StateObject private var surfaceHover = DotfilesHoverModel()
    @StateObject private var clearHover = DotfilesHoverModel()
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.dotfilesTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        shortcut: Binding<KeyShortcut?>,
        placeholder: String = "Record Shortcut",
        actionLabel: String = "Shortcut",
        recorderID: String? = nil,
        hasConflict: Bool = false,
        allowsBareFunctionKeys: Bool = false,
        keyboardLayout: KeyboardLayoutSnapshot? = nil
    ) {
        self._shortcut = shortcut
        self.placeholder = placeholder
        self.actionLabel = actionLabel
        self.recorderID = recorderID ?? actionLabel
        self.hasConflict = hasConflict
        self.allowsBareFunctionKeys = allowsBareFunctionKeys
        self.keyboardLayout = keyboardLayout
    }

    private var isRecording: Bool {
        coordinator.activeRecorderID == recorderID
    }

    public var body: some View {
        let warningColor = theme.statusForegroundColor(for: .orange)

        VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 6) {
                Button {
                    coordinator.toggleRecording(
                        recorderID: recorderID,
                        window: NSApp?.keyWindow,
                        allowsBareFunctionKeys: allowsBareFunctionKeys,
                        onCapture: { captured in
                            shortcut = captured
                        },
                        onClear: {
                            shortcut = nil
                        }
                    )
                } label: {
                    recorderSurface
                }
                .buttonStyle(RecorderFocusButtonStyle(theme: theme))
                .onHover { surfaceHover.isHovered = $0 }
                .accessibilityLabel(recorderAccessibilityLabel)
                .accessibilityHint(
                    isRecording
                        ? "Press a shortcut with a modifier key, Delete to clear, or Escape to cancel."
                        : "Activates shortcut recording."
                )
                .help(recorderHelpText)

                if shortcut != nil && !isRecording {
                    Button {
                        shortcut = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(clearHover.isHovered ? theme.fgOnBg1Color : theme.fgMutedColor)
                            .frame(
                                minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                                minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                            )
                            .contentShape(Circle())
                    }
                    .buttonStyle(RecorderFocusButtonStyle(theme: theme))
                    .onHover { clearHover.isHovered = $0 }
                    .accessibilityLabel("Clear shortcut for \(actionLabel)")
                    .help("Clear shortcut for \(actionLabel)")
                }
            }

            if isRecording {
                let hint = coordinator.inlineHint
                Text(hint ?? "Press shortcut · Esc cancels")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(hint != nil ? warningColor : theme.fgMutedColor)
                    .frame(minHeight: 16)
                    .transition(.opacity)
                    .accessibilityLabel(hint ?? "Press shortcut, or Escape to cancel")
            }
        }
        .background(
            WindowLifecycleAnchor(recorderID: recorderID)
                .allowsHitTesting(false)
        )
        .animation(DotfilesMotion.animation(.easeOut(duration: 0.14), reduceMotion: reduceMotion), value: isRecording)
        .animation(DotfilesMotion.animation(.easeOut(duration: 0.14), reduceMotion: reduceMotion), value: coordinator.inlineHint)
        .animation(DotfilesMotion.animation(.easeOut(duration: 0.10), reduceMotion: reduceMotion), value: coordinator.liveModifiers)
        .onChange(of: isEnabled) { _, enabled in
            if !enabled {
                coordinator.stopRecording(ifMatching: recorderID)
            }
        }
        .onDisappear {
            coordinator.stopRecording(ifMatching: recorderID)
        }
    }

    @ViewBuilder
    private var recorderSurface: some View {
        let warningColor = theme.statusForegroundColor(for: .orange)

        Group {
            if isRecording {
                let heldTokens = KeyShortcut(keyCode: 0, modifiers: coordinator.liveModifiers).modifierTokens
                HStack(spacing: 6) {
                    Circle()
                        .fill(theme.accentColor)
                        .frame(width: 6.5, height: 6.5)
                        .accessibilityHidden(true)

                    if heldTokens.isEmpty {
                        Text("Press keys…")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(theme.fgOnBg1Color)
                    } else {
                        HStack(spacing: 3) {
                            ForEach(Array(heldTokens.enumerated()), id: \.offset) { _, token in
                                KeycapBadgeView(
                                    label: token,
                                    isHyperBadge: token == "HYPER",
                                    theme: theme
                                )
                            }
                            Text("…")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(theme.fgMutedColor)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .frame(minWidth: 112, minHeight: 26)
                .background(
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                        .fill(theme.accentColor.opacity(0.16))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                        .strokeBorder(theme.accentColor, lineWidth: 1.5)
                )
            } else if let shortcut {
                let keySymbol = keyboardLayout.map { shortcut.keyDisplaySymbol(using: $0) } ?? shortcut.keyDisplaySymbol
                KeycapClusterView(
                    modifiers: shortcut.modifierTokens,
                    keySymbol: keySymbol
                )
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .frame(minHeight: 26)
                .background(
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                        .fill(
                            hasConflict
                                ? theme.orangeColor.opacity(0.15)
                                : (surfaceHover.isHovered ? theme.bg2Color.opacity(0.65) : Color.clear)
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                        .strokeBorder(
                            hasConflict
                                ? warningColor.opacity(0.85)
                                : (surfaceHover.isHovered ? theme.cardBorderColor : Color.clear),
                            lineWidth: hasConflict ? 1.25 : 1
                        )
                )
            } else {
                Text(placeholder)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(surfaceHover.isHovered ? theme.fgOnBg1Color : theme.fgMutedColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .frame(minWidth: 100, minHeight: 26)
                    .background(
                        RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                            .fill(surfaceHover.isHovered ? theme.bg2Color : theme.bg1Color)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                            .strokeBorder(
                                surfaceHover.isHovered ? theme.fgSubtleColor : theme.cardBorderColor,
                                lineWidth: 1
                            )
                    )
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .contentShape(RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous))
    }

    private var recorderAccessibilityLabel: String {
        if isRecording {
            return "Recording shortcut for \(actionLabel)"
        }
        if let shortcut {
            let formatted = keyboardLayout.map { shortcut.displayString(using: $0) } ?? shortcut.displayString
            return "\(actionLabel) shortcut, \(formatted)"
        }
        return "\(actionLabel) shortcut, \(placeholder)"
    }

    private var recorderHelpText: String {
        if isRecording {
            return "Press a modifier + key to assign, Delete to clear, or Escape to cancel."
        }
        if let shortcut {
            if shortcut.isExactHyper {
                let keySymbol = keyboardLayout.map { shortcut.keyDisplaySymbol(using: $0) } ?? shortcut.keyDisplaySymbol
                return "Hyper (\(shortcut.modifiers.displaySymbols)) + \(keySymbol) — click to change"
            }
            let formatted = keyboardLayout.map { shortcut.displayString(using: $0) } ?? shortcut.displayString
            return "\(formatted) — click to change"
        }
        return "Click to record a shortcut for \(actionLabel)"
    }
}

private struct RecorderFocusButtonStyle: ButtonStyle {
    let theme: DotfilesThemePalette

    func makeBody(configuration: Configuration) -> some View {
        RecorderFocusBody(configuration: configuration, theme: theme)
    }

    private struct RecorderFocusBody: View {
        let configuration: ButtonStyle.Configuration
        let theme: DotfilesThemePalette
        @Environment(\.isFocused) private var isFocused
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .opacity(configuration.isPressed && isEnabled ? 0.85 : 1.0)
                .overlay(
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                        .strokeBorder(
                            isFocused && isEnabled ? theme.accentColor : Color.clear,
                            lineWidth: DotfilesDesignTokens.focusRingWidth
                        )
                        .allowsHitTesting(false)
                )
        }
    }
}

private struct KeycapClusterView: View {
    let modifiers: [String]
    let keySymbol: String
    @Environment(\.dotfilesTheme) private var theme

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(modifiers.enumerated()), id: \.offset) { _, token in
                KeycapBadgeView(label: token, isHyperBadge: token == "HYPER", theme: theme)
            }
            KeycapBadgeView(label: keySymbol, isHyperBadge: false, theme: theme)
        }
    }
}

private struct KeycapBadgeView: View {
    let label: String
    let isHyperBadge: Bool
    let theme: DotfilesThemePalette

    var body: some View {
        Text(label)
            .font(
                isHyperBadge
                    ? .system(size: 9.5, weight: .bold, design: .rounded)
                    : .system(size: 11.5, weight: .semibold, design: .rounded)
            )
            .foregroundStyle(isHyperBadge ? theme.accentForegroundColor : theme.fgOnBg1Color)
            .padding(.horizontal, isHyperBadge ? 6 : 5)
            .frame(minWidth: 21, minHeight: 21)
            .background(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(isHyperBadge ? theme.accentColor.opacity(0.16) : theme.bg2Color)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .strokeBorder(
                        isHyperBadge ? theme.accentColor.opacity(0.45) : theme.cardBorderColor,
                        lineWidth: 0.75
                    )
            )
    }
}

/// Invisible AppKit anchor ensuring dismantling this recorder stops any active capture cleanly.
private struct WindowLifecycleAnchor: NSViewRepresentable {
    let recorderID: String

    func makeCoordinator() -> Coordinator {
        Coordinator(recorderID: recorderID)
    }

    func makeNSView(context: Context) -> NSView {
        context.coordinator.register(recorderID: recorderID)
        return NSView(frame: .zero)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.register(recorderID: recorderID)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        if coordinator.unregisterAndIsLastForRecorder() {
            ShortcutRecordingCoordinator.shared.stopRecording(ifMatching: coordinator.recorderID)
        }
    }

    @MainActor
    final class Coordinator {
        private static var activeTokensByRecorderID: [String: Set<ObjectIdentifier>] = [:]

        var recorderID: String
        private var registeredRecorderID: String?

        init(recorderID: String) {
            self.recorderID = recorderID
        }

        func register(recorderID newID: String) {
            let token = ObjectIdentifier(self)
            if let oldID = registeredRecorderID, oldID != newID {
                Self.remove(token: token, for: oldID)
            }
            self.recorderID = newID
            self.registeredRecorderID = newID
            Self.activeTokensByRecorderID[newID, default: []].insert(token)
        }

        func unregisterAndIsLastForRecorder() -> Bool {
            let token = ObjectIdentifier(self)
            let id = registeredRecorderID ?? recorderID
            registeredRecorderID = nil
            return Self.remove(token: token, for: id)
        }

        @discardableResult
        private static func remove(token: ObjectIdentifier, for recorderID: String) -> Bool {
            guard var tokens = activeTokensByRecorderID[recorderID] else {
                return true
            }
            tokens.remove(token)
            if tokens.isEmpty {
                activeTokensByRecorderID.removeValue(forKey: recorderID)
                return true
            }
            activeTokensByRecorderID[recorderID] = tokens
            return false
        }
    }
}
