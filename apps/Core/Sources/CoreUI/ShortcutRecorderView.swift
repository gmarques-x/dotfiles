import AppKit
import CoreConfig
import CoreWindows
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

    @ObservationIgnored private weak var activeWindow: NSWindow?
    @ObservationIgnored private var allowsBareFunctionKeys = false
    @ObservationIgnored private var onCapture: ((KeyShortcut) -> Void)?
    @ObservationIgnored private var onClear: (() -> Void)?
    @ObservationIgnored nonisolated(unsafe) private var monitor: Any?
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
        if let monitor {
            NSEvent.removeMonitor(monitor)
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
        onRecordingChanged?(true)

        // When EventTap is running, EventPipeline captures and consumes keyDown at the session tap
        // so active macOS shortcuts (like Ctrl+Up or Hyper+[) are recorded instead of firing in WindowServer.
        // Fall back to a local NSEvent monitor only when the event tap is inactive (e.g. missing permissions).
        if isEventTapActive?() != true {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self else { return event }
                let rawMods = event.modifierFlags.intersection([.command, .option, .control, .shift])
                var mods: ModifierFlags = []
                if rawMods.contains(.control) { mods.insert(.control) }
                if rawMods.contains(.option)  { mods.insert(.option) }
                if rawMods.contains(.shift)   { mods.insert(.shift) }
                if rawMods.contains(.command) { mods.insert(.command) }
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
                    : "Include ⌘, ⌥, ⌃, ⇧, or Hyper"
            )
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

        let wasActive = (activeRecorderID != nil) || (monitor != nil)
        activeRecorderID = nil
        activeWindow = nil
        allowsBareFunctionKeys = false
        onCapture = nil
        onClear = nil

        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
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

/// Native macOS shortcut recorder control styled with system colors and materials.
@MainActor
private final class RecorderHoverState: ObservableObject {
    @Published var isHovered = false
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
    @StateObject private var surfaceHover = RecorderHoverState()
    @StateObject private var clearHover = RecorderHoverState()
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.dotfilesTheme) private var theme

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
                .buttonStyle(.plain)
                .focusEffectDisabled(false)
                .onHover { surfaceHover.isHovered = $0 }
                .background(
                    WindowLifecycleAnchor(recorderID: recorderID)
                )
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
                            .foregroundStyle(clearHover.isHovered ? Color.primary : Color.secondary)
                            .frame(width: 20, height: 20)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled(false)
                    .onHover { clearHover.isHovered = $0 }
                    .accessibilityLabel("Clear shortcut for \(actionLabel)")
                    .help("Clear shortcut for \(actionLabel)")
                }
            }

            if isRecording, let hint = coordinator.inlineHint {
                Text(hint)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
                    .transition(.opacity)
                    .accessibilityLabel(hint)
            }
        }
        .animation(.easeOut(duration: 0.14), value: isRecording)
        .animation(.easeOut(duration: 0.14), value: coordinator.inlineHint)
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
        Group {
            if isRecording {
                HStack(spacing: 6) {
                    Circle()
                        .fill(theme.accentColor)
                        .frame(width: 6.5, height: 6.5)
                    Text("Press keys…")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.primary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .frame(minWidth: 112, minHeight: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(theme.accentColor.opacity(0.16))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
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
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(
                            hasConflict
                                ? Color.orange.opacity(0.14)
                                : (surfaceHover.isHovered ? Color(nsColor: .quaternaryLabelColor).opacity(0.25) : Color.clear)
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(
                            hasConflict
                                ? Color.orange.opacity(0.85)
                                : (surfaceHover.isHovered ? Color.secondary.opacity(0.35) : Color.clear),
                            lineWidth: hasConflict ? 1.25 : 1
                        )
                )
            } else {
                Text(placeholder)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(surfaceHover.isHovered ? .primary : .secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .frame(minWidth: 100, minHeight: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor).opacity(surfaceHover.isHovered ? 1.0 : 0.75))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(
                                surfaceHover.isHovered ? Color.secondary.opacity(0.55) : Color(nsColor: .quaternaryLabelColor),
                                lineWidth: 1
                            )
                    )
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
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

private struct KeycapClusterView: View {
    let modifiers: [String]
    let keySymbol: String
    @Environment(\.dotfilesTheme) private var theme

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(modifiers.enumerated()), id: \.offset) { _, token in
                keycap(token, isHyperBadge: token == "HYPER")
            }
            keycap(keySymbol, isHyperBadge: false)
        }
    }

    private func keycap(_ label: String, isHyperBadge: Bool) -> some View {
        Text(label)
            .font(
                isHyperBadge
                    ? .system(size: 9.5, weight: .bold, design: .rounded)
                    : .system(size: 11.5, weight: .semibold, design: .rounded)
            )
            .foregroundStyle(isHyperBadge ? theme.accentColor : Color.primary)
            .padding(.horizontal, isHyperBadge ? 6 : 5)
            .frame(minWidth: 21, minHeight: 21)
            .background(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(isHyperBadge ? theme.accentColor.opacity(0.16) : Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .strokeBorder(
                        isHyperBadge ? theme.accentColor.opacity(0.45) : Color(nsColor: .quaternaryLabelColor),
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
        NSView(frame: .zero)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.recorderID = recorderID
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        ShortcutRecordingCoordinator.shared.stopRecording(ifMatching: coordinator.recorderID)
    }

    @MainActor
    final class Coordinator {
        var recorderID: String
        init(recorderID: String) {
            self.recorderID = recorderID
        }
    }
}
