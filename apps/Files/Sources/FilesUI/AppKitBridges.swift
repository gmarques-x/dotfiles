import AppKit
import SwiftUI

public struct EditablePathField: NSViewRepresentable {
    @Binding var text: String
    var theme: DotfilesThemePalette
    var isError: Bool
    var onCommit: () -> Void
    var onCancel: () -> Void

    public init(
        text: Binding<String>,
        theme: DotfilesThemePalette,
        isError: Bool,
        onCommit: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self._text = text
        self.theme = theme
        self.isError = isError
        self.onCommit = onCommit
        self.onCancel = onCancel
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeNSView(context: Context) -> PathNSTextField {
        let field = PathNSTextField()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        field.textColor = theme.nsFgColor
        field.lineBreakMode = .byTruncatingHead
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.placeholderString = "/path/to/folder or ~/..."
        field.stringValue = text
        field.delegate = context.coordinator
        field.onCancel = {
            context.coordinator.didFinish = true
            context.coordinator.parent.onCancel()
        }
        field.onOutsideMouseDown = {
            guard !context.coordinator.didFinish else { return }
            context.coordinator.didFinish = true
            context.coordinator.parent.onCancel()
        }
        DispatchQueue.main.async { [weak field, weak coordinator = context.coordinator] in
            guard let field, let window = field.window else { return }
            window.makeFirstResponder(field)
            if let editor = field.currentEditor() {
                editor.selectedRange = NSRange(location: 0, length: field.stringValue.utf16.count)
            }
            coordinator?.isReady = true
        }
        return field
    }

    public func updateNSView(_ nsView: PathNSTextField, context: Context) {
        context.coordinator.parent = self
        nsView.textColor = isError ? theme.nsStatusForegroundColor(for: .red) : theme.nsFgColor
        if nsView.stringValue != text && nsView.currentEditor() == nil {
            nsView.stringValue = text
        }
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: EditablePathField
        var didFinish = false
        var isReady = false

        init(parent: EditablePathField) {
            self.parent = parent
        }

        public func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        public func controlTextDidEndEditing(_ obj: Notification) {
            guard isReady, !didFinish else { return }
            didFinish = true
            parent.onCancel()
        }

        public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                didFinish = true
                parent.text = control.stringValue
                parent.onCommit()
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                didFinish = true
                parent.onCancel()
                return true
            }
            return false
        }
    }
}

public final class PathNSTextField: NSTextField {
    var onCancel: (() -> Void)?
    var onOutsideMouseDown: (() -> Void)?
    nonisolated(unsafe) private var outsideClickMonitor: Any?

    public override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            startOutsideClickMonitoring()
        } else {
            stopOutsideClickMonitoring()
        }
    }

    private func startOutsideClickMonitoring() {
        guard outsideClickMonitor == nil else { return }
        outsideClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, let win = self.window, event.window === win, !self.isHidden else {
                return event
            }
            let localPoint = self.convert(event.locationInWindow, from: nil)
            if !self.bounds.contains(localPoint) {
                win.makeFirstResponder(nil)
                self.onOutsideMouseDown?()
            }
            return event
        }
    }

    func stopOutsideClickMonitoring() {
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
            self.outsideClickMonitor = nil
        }
    }

    deinit {
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
        }
    }
}

public struct InlineRenameField: NSViewRepresentable {
    @Binding var text: String
    var theme: DotfilesThemePalette
    var onCommit: () -> Void
    var onCancel: () -> Void

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeNSView(context: Context) -> PathNSTextField {
        let field = PathNSTextField()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = true
        field.backgroundColor = theme.nsBg1Color
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
        field.textColor = theme.nsFgColor
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.stringValue = text
        field.delegate = context.coordinator
        field.onCancel = {
            context.coordinator.didFinish = true
            context.coordinator.parent.onCancel()
        }
        field.onOutsideMouseDown = {
            guard !context.coordinator.didFinish else { return }
            context.coordinator.didFinish = true
            context.coordinator.parent.onCommit()
        }
        DispatchQueue.main.async { [weak field, weak coordinator = context.coordinator] in
            guard let field, let window = field.window else { return }
            window.makeFirstResponder(field)
            if let editor = field.currentEditor() {
                let name = field.stringValue
                let nsName = name as NSString
                let dotRange = nsName.range(of: ".", options: .backwards)
                if dotRange.location > 0 && dotRange.location != NSNotFound {
                    editor.selectedRange = NSRange(location: 0, length: dotRange.location)
                } else {
                    editor.selectedRange = NSRange(location: 0, length: nsName.length)
                }
            }
            coordinator?.isReady = true
        }
        return field
    }

    public func updateNSView(_ nsView: PathNSTextField, context: Context) {
        context.coordinator.parent = self
        nsView.backgroundColor = theme.nsBg1Color
        nsView.textColor = theme.nsFgColor
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: InlineRenameField
        var didFinish = false
        var isReady = false

        init(parent: InlineRenameField) {
            self.parent = parent
        }

        public func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        public func controlTextDidEndEditing(_ obj: Notification) {
            guard isReady, !didFinish else { return }
            didFinish = true
            parent.onCommit()
        }

        public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                didFinish = true
                parent.text = control.stringValue
                parent.onCommit()
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                didFinish = true
                parent.onCancel()
                return true
            }
            return false
        }
    }
}

public struct SearchTextField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var theme: DotfilesThemePalette
    var focusTrigger: Int

    public init(text: Binding<String>, placeholder: String, theme: DotfilesThemePalette, focusTrigger: Int) {
        self._text = text
        self.placeholder = placeholder
        self.theme = theme
        self.focusTrigger = focusTrigger
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeNSView(context: Context) -> PathNSTextField {
        let field = PathNSTextField()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        field.textColor = theme.nsFgOnBg1Color
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .foregroundColor: theme.nsFgMutedColor,
                .font: NSFont.systemFont(ofSize: 12, weight: .regular)
            ]
        )
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.stringValue = text
        field.delegate = context.coordinator
        return field
    }

    public func updateNSView(_ nsView: PathNSTextField, context: Context) {
        context.coordinator.parent = self
        nsView.textColor = theme.nsFgOnBg1Color
        nsView.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .foregroundColor: theme.nsFgMutedColor,
                .font: NSFont.systemFont(ofSize: 12, weight: .regular)
            ]
        )
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
        if context.coordinator.lastFocusTrigger != focusTrigger {
            context.coordinator.lastFocusTrigger = focusTrigger
            DispatchQueue.main.async { [weak nsView] in
                guard let nsView, let window = nsView.window else { return }
                window.makeFirstResponder(nsView)
                nsView.currentEditor()?.selectAll(nil)
            }
        }
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: SearchTextField
        var lastFocusTrigger: Int

        init(parent: SearchTextField) {
            self.parent = parent
            self.lastFocusTrigger = parent.focusTrigger
        }

        public func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                parent.text = ""
                control.stringValue = ""
                control.window?.makeFirstResponder(nil)
                return true
            }
            return false
        }
    }
}

public struct WindowDragArea: NSViewRepresentable {
    public init() {}

    public func makeNSView(context: Context) -> WindowDragNSView {
        WindowDragNSView()
    }

    public func updateNSView(_ nsView: WindowDragNSView, context: Context) {}

    public final class WindowDragNSView: NSView {
        public override var mouseDownCanMoveWindow: Bool { true }
        public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        public override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                window?.zoom(nil)
                return
            }
            super.mouseDown(with: event)
        }
    }
}

public struct CursorArea: NSViewRepresentable {
    let cursor: NSCursor

    public init(_ cursor: NSCursor) {
        self.cursor = cursor
    }

    public func makeNSView(context: Context) -> CursorNSView {
        let view = CursorNSView()
        view.cursor = cursor
        return view
    }

    public func updateNSView(_ nsView: CursorNSView, context: Context) {
        nsView.cursor = cursor
        nsView.window?.invalidateCursorRects(for: nsView)
    }

    public final class CursorNSView: NSView {
        var cursor: NSCursor = .arrow

        public override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        public override func resetCursorRects() {
            addCursorRect(bounds, cursor: cursor)
        }
    }
}

/// Non-intrusive mouse-down observer that immediately activates a pane whenever any click
/// (left or right, including clicks on buttons, tabs, scroll views, or rows) lands inside its bounds.
public struct PaneActivationOverlay: NSViewRepresentable {
    var isEnabled: Bool
    var onActivate: () -> Void

    public init(isEnabled: Bool, onActivate: @escaping () -> Void) {
        self.isEnabled = isEnabled
        self.onActivate = onActivate
    }

    public func makeNSView(context: Context) -> ActivationNSView {
        let view = ActivationNSView()
        view.isActive = isEnabled
        view.onActivate = onActivate
        return view
    }

    public func updateNSView(_ nsView: ActivationNSView, context: Context) {
        nsView.isActive = isEnabled
        nsView.onActivate = onActivate
    }

    public static func dismantleNSView(_ nsView: ActivationNSView, coordinator: ()) {
        nsView.stopMonitoring()
    }

    public final class ActivationNSView: NSView {
        var isActive = true
        var onActivate: (() -> Void)?
        nonisolated(unsafe) private var monitor: Any?

        public override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        public override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil {
                startMonitoring()
            } else {
                stopMonitoring()
            }
        }

        private func startMonitoring() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                guard let self, self.isActive, let win = self.window, event.window === win, !self.isHidden else {
                    return event
                }
                let localPoint = self.convert(event.locationInWindow, from: nil)
                if self.bounds.contains(localPoint) {
                    self.onActivate?()
                }
                return event
            }
        }

        func stopMonitoring() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        deinit {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
        }
    }
}

/// Reports the live AppKit window-coordinate frame of the pane workspace on demand,
/// ensuring pane drag coordinates never go stale during resizes or animations.
public struct WorkspaceFrameReporter: NSViewRepresentable {
    var onProviderReady: (@escaping @MainActor () -> CGRect) -> Void

    public init(onProviderReady: @escaping (@escaping @MainActor () -> CGRect) -> Void) {
        self.onProviderReady = onProviderReady
    }

    public func makeNSView(context: Context) -> FrameReporterNSView {
        let view = FrameReporterNSView()
        let provider: @MainActor () -> CGRect = { [weak view] in
            guard let view, view.window != nil else { return .zero }
            return view.convert(view.bounds, to: nil)
        }
        DispatchQueue.main.async {
            onProviderReady(provider)
        }
        return view
    }

    public func updateNSView(_ nsView: FrameReporterNSView, context: Context) {
        let provider: @MainActor () -> CGRect = { [weak nsView] in
            guard let nsView, nsView.window != nil else { return .zero }
            return nsView.convert(nsView.bounds, to: nil)
        }
        onProviderReady(provider)
    }

    public final class FrameReporterNSView: NSView {
        public override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }
    }
}

/// Native AppKit mouse monitor attached to each pane's tab bar so pressing & holding
/// (or dragging anywhere on the tab bar except the trailing close button) reliably
/// lifts and swaps panes without SwiftUI ScrollView gesture interference.
public struct TabBarPaneDragSensor: NSViewRepresentable {
    var isEnabled: Bool
    var excludedTrailingWidth: CGFloat
    var workspaceWindowFrame: () -> CGRect
    var onDragStart: () -> Void
    var onDragMove: (CGPoint, CGSize) -> Void
    var onDragEnd: () -> Void

    public init(
        isEnabled: Bool,
        excludedTrailingWidth: CGFloat,
        workspaceWindowFrame: @escaping () -> CGRect,
        onDragStart: @escaping () -> Void,
        onDragMove: @escaping (CGPoint, CGSize) -> Void,
        onDragEnd: @escaping () -> Void
    ) {
        self.isEnabled = isEnabled
        self.excludedTrailingWidth = excludedTrailingWidth
        self.workspaceWindowFrame = workspaceWindowFrame
        self.onDragStart = onDragStart
        self.onDragMove = onDragMove
        self.onDragEnd = onDragEnd
    }

    public func makeNSView(context: Context) -> SensorNSView {
        let view = SensorNSView()
        apply(to: view)
        return view
    }

    public func updateNSView(_ nsView: SensorNSView, context: Context) {
        apply(to: nsView)
    }

    public static func dismantleNSView(_ nsView: SensorNSView, coordinator: ()) {
        nsView.stopMonitoring()
    }

    private func apply(to view: SensorNSView) {
        view.isEnabled = isEnabled
        view.excludedTrailingWidth = excludedTrailingWidth
        view.workspaceWindowFrame = workspaceWindowFrame
        view.onDragStart = onDragStart
        view.onDragMove = onDragMove
        view.onDragEnd = onDragEnd
    }

    public final class SensorNSView: NSView {
        var isEnabled = false
        var excludedTrailingWidth: CGFloat = 0
        var workspaceWindowFrame: (() -> CGRect)?
        var onDragStart: (() -> Void)?
        var onDragMove: ((CGPoint, CGSize) -> Void)?
        var onDragEnd: (() -> Void)?

        nonisolated(unsafe) private var monitor: Any?
        private var isArmed = false
        private var isDraggingPane = false
        private var startWindowPoint: CGPoint = .zero
        private var holdTimer: DispatchWorkItem?

        public override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        public override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil {
                startMonitoring()
            } else {
                stopMonitoring()
            }
        }

        private func startMonitoring() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
                guard let self else { return event }
                return self.handle(event)
            }
        }

        private func handle(_ event: NSEvent) -> NSEvent? {
            guard isEnabled, let win = window, event.window === win, !isHidden else {
                return event
            }

            switch event.type {
            case .leftMouseDown:
                let local = convert(event.locationInWindow, from: nil)
                let draggableRect = CGRect(
                    x: bounds.minX,
                    y: bounds.minY,
                    width: max(0, bounds.width - excludedTrailingWidth),
                    height: bounds.height
                )
                guard draggableRect.contains(local) else {
                    return event
                }
                startWindowPoint = event.locationInWindow
                isArmed = true
                isDraggingPane = false
                holdTimer?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.isArmed, !self.isDraggingPane else { return }
                        self.beginDragIfNeeded()
                    }
                }
                holdTimer = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
                return event

            case .leftMouseDragged:
                guard isArmed else { return event }
                let pt = event.locationInWindow
                let dx = pt.x - startWindowPoint.x
                let dy = pt.y - startWindowPoint.y
                if !isDraggingPane {
                    guard hypot(dx, dy) >= 6 else { return event }
                    holdTimer?.cancel()
                    holdTimer = nil
                    beginDragIfNeeded()
                }
                if isDraggingPane {
                    let ws = workspaceWindowFrame?() ?? .zero
                    let cursor = CGPoint(x: pt.x - ws.minX, y: ws.maxY - pt.y)
                    let startWs = CGPoint(x: startWindowPoint.x - ws.minX, y: ws.maxY - startWindowPoint.y)
                    let translation = CGSize(width: cursor.x - startWs.x, height: cursor.y - startWs.y)
                    onDragMove?(cursor, translation)
                    return nil
                }
                return event

            case .leftMouseUp:
                guard isArmed else { return event }
                holdTimer?.cancel()
                holdTimer = nil
                isArmed = false
                if isDraggingPane {
                    isDraggingPane = false
                    onDragEnd?()
                    return nil
                }
                return event

            default:
                return event
            }
        }

        private func beginDragIfNeeded() {
            guard !isDraggingPane else { return }
            isDraggingPane = true
            onDragStart?()
        }

        func stopMonitoring() {
            holdTimer?.cancel()
            holdTimer = nil
            isArmed = false
            if isDraggingPane {
                isDraggingPane = false
                onDragEnd?()
            }
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        deinit {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
        }
    }
}

/// Bordered AppKit text field that automatically acquires first responder when presented inside a modal sheet.
public struct AutoFocusSheetTextField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var selectAllOnFocus: Bool
    var onSubmit: () -> Void

    public init(
        text: Binding<String>,
        placeholder: String,
        selectAllOnFocus: Bool = false,
        onSubmit: @escaping () -> Void = {}
    ) {
        self._text = text
        self.placeholder = placeholder
        self.selectAllOnFocus = selectAllOnFocus
        self.onSubmit = onSubmit
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.bezelStyle = .roundedBezel
        field.isBezeled = true
        field.isEditable = true
        field.isSelectable = true
        field.font = NSFont.systemFont(ofSize: 13)
        field.placeholderString = placeholder
        field.stringValue = text
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = context.coordinator
        DispatchQueue.main.async { [weak field] in
            guard let field, let window = field.window else { return }
            window.makeFirstResponder(field)
            if selectAllOnFocus {
                field.currentEditor()?.selectAll(nil)
            } else if let editor = field.currentEditor() {
                let len = (field.stringValue as NSString).length
                editor.selectedRange = NSRange(location: len, length: 0)
            }
        }
        return field
    }

    public func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.parent = self
        if nsView.stringValue != text && nsView.currentEditor() == nil {
            nsView.stringValue = text
        }
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: AutoFocusSheetTextField

        init(parent: AutoFocusSheetTextField) {
            self.parent = parent
        }

        public func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                parent.text = control.stringValue
                parent.onSubmit()
                return true
            }
            return false
        }
    }
}
