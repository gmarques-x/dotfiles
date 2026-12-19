import AppKit
import SwiftUI

public struct WindowDragArea: NSViewRepresentable {
    public init() {}

    public func makeNSView(context: Context) -> NSView {
        DraggableWindowView()
    }

    public func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DraggableWindowView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                window?.performZoom(nil)
            } else {
                window?.performDrag(with: event)
            }
        }
    }
}

public struct CursorArea: NSViewRepresentable {
    let cursor: NSCursor

    public init(_ cursor: NSCursor) {
        self.cursor = cursor
    }

    public func makeNSView(context: Context) -> NSView {
        CursorNSView(cursor: cursor)
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? CursorNSView)?.cursor = cursor
    }

    private final class CursorNSView: NSView {
        var cursor: NSCursor

        init(cursor: NSCursor) {
            self.cursor = cursor
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: cursor)
        }
    }
}

public struct SearchTextField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var theme: DotfilesThemePalette
    var focusTrigger: Int

    public init(
        text: Binding<String>,
        placeholder: String,
        theme: DotfilesThemePalette,
        focusTrigger: Int
    ) {
        self._text = text
        self.placeholder = placeholder
        self.theme = theme
        self.focusTrigger = focusTrigger
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: 12)
        field.textColor = theme.nsFgColor
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [.foregroundColor: theme.nsGreyColor]
        )
        field.stringValue = text
        field.delegate = context.coordinator
        return field
    }

    public func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.parent = self
        nsView.textColor = theme.nsFgColor
        nsView.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [.foregroundColor: theme.nsGreyColor]
        )
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
        if context.coordinator.lastFocusTrigger != focusTrigger {
            context.coordinator.lastFocusTrigger = focusTrigger
            DispatchQueue.main.async { [weak nsView] in
                guard let nsView, let window = nsView.window else { return }
                window.makeFirstResponder(nsView)
                nsView.currentEditor()?.selectedRange = NSRange(location: nsView.stringValue.utf16.count, length: 0)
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
                if !parent.text.isEmpty {
                    parent.text = ""
                    control.stringValue = ""
                } else {
                    control.window?.makeFirstResponder(nil)
                }
                return true
            }
            return false
        }
    }
}
