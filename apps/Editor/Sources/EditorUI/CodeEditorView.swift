import AppKit
import EditorCore
import SwiftUI

public struct CodeTextView: NSViewRepresentable {
    @Binding var text: String
    var language: EditorLanguage
    var theme: EditorThemePalette
    var fontSize: CGFloat
    var wordWrap: Bool
    var isReadOnly: Bool
    var searchQuery: String
    var activeSearchMatchIndex: Int
    var focusTrigger: Int
    var onCursorChange: (Int, Int) -> Void
    var onSearchMatchCountChanged: (Int) -> Void

    public init(
        text: Binding<String>,
        language: EditorLanguage,
        theme: EditorThemePalette,
        fontSize: CGFloat = 12.5,
        wordWrap: Bool = true,
        isReadOnly: Bool = false,
        searchQuery: String = "",
        activeSearchMatchIndex: Int = 0,
        focusTrigger: Int = 0,
        onCursorChange: @escaping (Int, Int) -> Void = { _, _ in },
        onSearchMatchCountChanged: @escaping (Int) -> Void = { _ in }
    ) {
        self._text = text
        self.language = language
        self.theme = theme
        self.fontSize = fontSize
        self.wordWrap = wordWrap
        self.isReadOnly = isReadOnly
        self.searchQuery = searchQuery
        self.activeSearchMatchIndex = activeSearchMatchIndex
        self.focusTrigger = focusTrigger
        self.onCursorChange = onCursorChange
        self.onSearchMatchCountChanged = onSearchMatchCountChanged
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeNSView(context: Context) -> CodeEditorHostView {
        let host = CodeEditorHostView()
        let textView = host.textView
        textView.delegate = context.coordinator
        context.coordinator.hostView = host
        context.coordinator.applyConfiguration(
            fontSize: fontSize,
            wordWrap: wordWrap,
            isReadOnly: isReadOnly,
            theme: theme,
            language: language
        )
        textView.string = text
        host.refreshLineStartOffsets(for: text)
        context.coordinator.scheduleHighlighting(immediate: true)
        context.coordinator.updateSearchHighlights(scrollToActive: false)
        host.gutterView.needsDisplay = true
        host.layoutSubtreeIfNeeded()
        return host
    }

    public func updateNSView(_ nsView: CodeEditorHostView, context: Context) {
        let coord = context.coordinator
        let oldLang = coord.parent.language
        let oldThemeID = coord.parent.theme.id
        let oldFontSize = coord.parent.fontSize
        let oldWrap = coord.parent.wordWrap
        let oldReadOnly = coord.parent.isReadOnly
        let oldQuery = coord.parent.searchQuery
        let oldMatchIdx = coord.parent.activeSearchMatchIndex
        coord.parent = self

        let configChanged = (oldThemeID != theme.id)
            || (oldFontSize != fontSize)
            || (oldWrap != wordWrap)
            || (oldLang != language)
            || (oldReadOnly != isReadOnly)
        if configChanged {
            coord.applyConfiguration(
                fontSize: fontSize,
                wordWrap: wordWrap,
                isReadOnly: isReadOnly,
                theme: theme,
                language: language
            )
        }

        let textChangedExternally = !coord.isApplyingLocalEdit && nsView.textView.string != text
        if textChangedExternally {
            let selected = nsView.textView.selectedRange()
            nsView.textView.string = text
            nsView.refreshLineStartOffsets(for: text)
            let len = (text as NSString).length
            nsView.textView.setSelectedRange(NSRange(location: min(selected.location, len), length: 0))
            coord.scheduleHighlighting(immediate: true)
            nsView.gutterView.needsDisplay = true
            coord.reportCursor()
        } else if configChanged {
            coord.scheduleHighlighting(immediate: true)
            nsView.gutterView.needsDisplay = true
        }

        if oldQuery != searchQuery || oldMatchIdx != activeSearchMatchIndex || textChangedExternally {
            coord.updateSearchHighlights(scrollToActive: oldQuery != searchQuery || oldMatchIdx != activeSearchMatchIndex)
        }

        if coord.lastFocusTrigger != focusTrigger {
            coord.lastFocusTrigger = focusTrigger
            DispatchQueue.main.async { [weak tv = nsView.textView] in
                guard let tv, let win = tv.window else { return }
                win.makeFirstResponder(tv)
            }
        }
    }

    public static func resolvedEditorFont(size: CGFloat) -> NSFont {
        for name in ["JetBrainsMonoNFM-Regular", "JetBrainsMono-Regular", "SFMono-Regular"] {
            if let font = NSFont(name: name, size: size) {
                return font
            }
        }
        return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeTextView
        weak var hostView: CodeEditorHostView?
        var isApplyingLocalEdit = false
        var lastFocusTrigger = 0
        private var highlightTask: Task<Void, Never>?
        private var highlightGeneration: UInt64 = 0
        private var searchRanges: [NSRange] = []

        init(parent: CodeTextView) {
            self.parent = parent
            self.lastFocusTrigger = parent.focusTrigger
        }

        func applyConfiguration(
            fontSize: CGFloat,
            wordWrap: Bool,
            isReadOnly: Bool,
            theme: EditorThemePalette,
            language: EditorLanguage
        ) {
            guard let host = hostView else { return }
            let font = CodeTextView.resolvedEditorFont(size: fontSize)
            let tv = host.textView
            tv.font = font
            tv.indentSpaces = language.indentSpaces
            tv.isEditable = !isReadOnly
            tv.isSelectable = true
            tv.backgroundColor = theme.nsBgColor
            tv.insertionPointColor = theme.nsAccentColor
            tv.selectedTextAttributes = [
                .backgroundColor: theme.nsSelectionBgColor,
                .foregroundColor: theme.nsFgOnSelectionColor
            ]
            host.scrollView.backgroundColor = theme.nsBgColor
            host.gutterView.theme = theme
            host.gutterView.editorFont = font
            host.gutterView.needsDisplay = true
            host.applyWordWrap(wordWrap)
        }

        public func textDidChange(_ notification: Notification) {
            guard let tv = hostView?.textView else { return }
            let updatedText = tv.string
            isApplyingLocalEdit = true
            parent.text = updatedText
            isApplyingLocalEdit = false
            hostView?.refreshLineStartOffsets(for: updatedText)
            hostView?.gutterView.needsDisplay = true
            scheduleHighlighting(immediate: false)
            updateSearchHighlights(scrollToActive: false)
            reportCursor()
        }

        public func textViewDidChangeSelection(_ notification: Notification) {
            hostView?.gutterView.needsDisplay = true
            reportCursor()
        }

        func reportCursor() {
            guard let tv = hostView?.textView, let host = hostView else { return }
            let pos = tv.selectedRange().location
            let starts = host.gutterView.lineStartOffsets
            let line = EditorTextMetrics.lineNumber(atUTF16Offset: pos, inLineStarts: starts)
            let lineStart = starts.indices.contains(line - 1) ? starts[line - 1] : 0
            let col = max(1, (pos - lineStart) + 1)
            parent.onCursorChange(line, col)
        }

        func scheduleHighlighting(immediate: Bool) {
            highlightTask?.cancel()
            highlightGeneration &+= 1
            let gen = highlightGeneration

            guard let host = hostView, let storage = host.textView.textStorage else { return }
            let text = host.textView.string
            let len = (text as NSString).length
            let font = CodeTextView.resolvedEditorFont(size: parent.fontSize)
            let theme = parent.theme
            let language = parent.language
            let fullRange = NSRange(location: 0, length: len)

            // Apply base font & foreground immediately without disturbing search background highlights
            storage.beginEditing()
            storage.addAttributes([
                .foregroundColor: theme.nsFgOnBgColor,
                .font: font
            ], range: fullRange)
            storage.endEditing()
            host.updateGutterWidthIfNeeded()
            host.gutterView.needsDisplay = true

            guard language != .plainText, len > 0 else { return }

            highlightTask = Task { @MainActor [weak self] in
                if !immediate {
                    try? await Task.sleep(for: .milliseconds(35))
                    guard !Task.isCancelled else { return }
                }
                let spans = await Task.detached(priority: .userInitiated) {
                    SyntaxHighlighter.highlight(text: text, language: language)
                }.value
                guard !Task.isCancelled,
                      let self,
                      self.highlightGeneration == gen,
                      let host = self.hostView,
                      let storage = host.textView.textStorage else { return }
                let currentLen = (host.textView.string as NSString).length
                let currentTheme = self.parent.theme
                storage.beginEditing()
                for span in spans {
                    guard span.range.location + span.range.length <= currentLen else { continue }
                    storage.addAttribute(
                        .foregroundColor,
                        value: self.color(for: span.kind, theme: currentTheme),
                        range: span.range
                    )
                }
                storage.endEditing()
            }
        }

        func updateSearchHighlights(scrollToActive: Bool) {
            guard let tv = hostView?.textView, let storage = tv.textStorage else { return }
            let text = tv.string as NSString
            let fullRange = NSRange(location: 0, length: text.length)
            storage.beginEditing()
            storage.removeAttribute(.backgroundColor, range: fullRange)

            let query = parent.searchQuery
            searchRanges.removeAll()
            if !query.isEmpty {
                var searchRange = fullRange
                while searchRange.location < text.length {
                    let found = text.range(of: query, options: [.caseInsensitive], range: searchRange)
                    if found.location == NSNotFound { break }
                    searchRanges.append(found)
                    let nextLoc = found.location + max(1, found.length)
                    searchRange = NSRange(location: nextLoc, length: text.length - nextLoc)
                }

                let activeIdx = searchRanges.isEmpty ? -1 : ((parent.activeSearchMatchIndex % searchRanges.count) + searchRanges.count) % searchRanges.count
                for (i, rng) in searchRanges.enumerated() {
                    let bg = (i == activeIdx)
                        ? parent.theme.nsAccentColor.withAlphaComponent(0.45)
                        : parent.theme.nsYellowColor.withAlphaComponent(0.24)
                    storage.addAttribute(.backgroundColor, value: bg, range: rng)
                }
                if scrollToActive && activeIdx >= 0 {
                    let target = searchRanges[activeIdx]
                    tv.scrollRangeToVisible(target)
                }
            }
            storage.endEditing()
            parent.onSearchMatchCountChanged(searchRanges.count)
        }

        private func color(for kind: SyntaxTokenKind, theme: EditorThemePalette) -> NSColor {
            switch kind {
            case .keyword: return theme.nsPurpleColor
            case .string: return theme.nsGreenColor
            case .comment: return theme.nsGreyColor
            case .number: return theme.nsOrangeColor
            case .type: return theme.nsYellowColor
            case .function: return theme.nsBlueColor
            case .property: return theme.nsAquaColor
            case .preprocessor: return theme.nsRedColor
            case .heading: return theme.nsBlueColor
            case .tag: return theme.nsRedColor
            case .operatorToken: return theme.nsOrangeColor
            }
        }
    }
}

public final class CodeEditorHostView: NSView {
    public let gutterView = LineNumberGutterView()
    public let scrollView = NSScrollView()
    public let textView = CodeNSTextView()
    private var currentGutterWidth: CGFloat = 42
    nonisolated(unsafe) private var scrollObserver: NSObjectProtocol?

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        wantsLayer = true
        clipsToBounds = true

        textView.isRichText = false
        textView.allowsUndo = true
        textView.usesFindBar = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.textContainerInset = NSSize(width: 8, height: 10)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true

        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.borderType = .noBorder
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.clipsToBounds = true
        scrollView.contentView.postsBoundsChangedNotifications = true

        gutterView.wantsLayer = true
        gutterView.clipsToBounds = true
        gutterView.textView = textView
        gutterView.scrollView = scrollView

        addSubview(gutterView)
        addSubview(scrollView)

        scrollObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: scrollView.contentView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.gutterView.needsDisplay = true
            }
        }
    }

    public func applyWordWrap(_ wrap: Bool) {
        if wrap {
            textView.isHorizontallyResizable = false
            textView.textContainer?.containerSize = NSSize(width: max(100, scrollView.contentSize.width), height: CGFloat.greatestFiniteMagnitude)
            textView.textContainer?.widthTracksTextView = true
            scrollView.hasHorizontalScroller = false
        } else {
            textView.textContainer?.widthTracksTextView = false
            textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            textView.isHorizontallyResizable = true
            scrollView.hasHorizontalScroller = true
        }
        needsLayout = true
    }

    public func refreshLineStartOffsets(for text: String) {
        gutterView.lineStartOffsets = EditorTextMetrics.lineStartOffsets(in: text)
        updateGutterWidthIfNeeded()
    }

    public func updateGutterWidthIfNeeded() {
        let lines = max(1, gutterView.lineStartOffsets.count)
        let digits = max(2, String(lines).count)
        let desired = max(42, CGFloat(digits) * 8.5 + 22)
        if abs(desired - currentGutterWidth) > 0.5 {
            currentGutterWidth = desired
            needsLayout = true
        }
    }

    public override func layout() {
        super.layout()
        gutterView.frame = NSRect(x: 0, y: 0, width: currentGutterWidth, height: bounds.height)
        scrollView.frame = NSRect(x: currentGutterWidth, y: 0, width: max(0, bounds.width - currentGutterWidth), height: bounds.height)
    }

    deinit {
        if let scrollObserver {
            NotificationCenter.default.removeObserver(scrollObserver)
        }
    }
}

public final class CodeNSTextView: NSTextView {
    public var indentSpaces: Int = 4

    public override func insertTab(_ sender: Any?) {
        let spaces = String(repeating: " ", count: max(1, indentSpaces))
        insertText(spaces, replacementRange: selectedRange())
    }

    public override func insertNewline(_ sender: Any?) {
        let ns = string as NSString
        let loc = min(selectedRange().location, ns.length)
        let lineRange = ns.lineRange(for: NSRange(location: loc, length: 0))
        let linePrefix = ns.substring(with: NSRange(location: lineRange.location, length: max(0, loc - lineRange.location)))
        var indent = ""
        for ch in linePrefix {
            if ch == " " || ch == "\t" {
                indent.append(ch)
            } else {
                break
            }
        }
        super.insertNewline(sender)
        if !indent.isEmpty {
            insertText(indent, replacementRange: selectedRange())
        }
    }
}

public final class LineNumberGutterView: NSView {
    public weak var textView: NSTextView?
    public weak var scrollView: NSScrollView?
    public var theme: EditorThemePalette = .everforestDark
    public var editorFont: NSFont = CodeTextView.resolvedEditorFont(size: 12.5)
    public var lineStartOffsets: [Int] = [0]

    public override var isFlipped: Bool { true }

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func draw(_ dirtyRect: NSRect) {
        let clip = dirtyRect.intersection(bounds)
        guard !clip.isEmpty else { return }

        theme.nsBgDimColor.setFill()
        clip.fill()

        // Right border separator
        theme.nsBg3Color.withAlphaComponent(0.5).setFill()
        NSRect(x: bounds.width - 1, y: clip.minY, width: 1, height: clip.height).fill()

        guard let tv = textView,
              let layoutManager = tv.layoutManager,
              let textContainer = tv.textContainer,
              let scrollView else { return }

        let visibleRect = scrollView.contentView.bounds
        let textOriginY = tv.textContainerOrigin.y
        let content = tv.string as NSString
        let contentLen = content.length
        let numberFont = NSFont.monospacedDigitSystemFont(ofSize: max(10, editorFont.pointSize - 1.5), weight: .regular)

        let selRange = tv.selectedRange()
        let activeLineRange = content.lineRange(for: NSRange(location: min(selRange.location, contentLen), length: 0))

        // Determine first line number visible in O(log N)
        let visibleGlyphRange = layoutManager.glyphRange(forBoundingRect: visibleRect, in: textContainer)
        let firstVisibleChar = layoutManager.characterRange(forGlyphRange: visibleGlyphRange, actualGlyphRange: nil).location
        var lineNumber = EditorTextMetrics.lineNumber(atUTF16Offset: min(firstVisibleChar, contentLen), inLineStarts: lineStartOffsets)

        var charIdx = firstVisibleChar
        if contentLen == 0 {
            drawNumber(1, rect: NSRect(x: 0, y: textOriginY - visibleRect.minY, width: bounds.width - 10, height: editorFont.pointSize + 4), font: numberFont, isActive: true)
            return
        }

        while charIdx < contentLen {
            let lineRange = content.lineRange(for: NSRange(location: charIdx, length: 0))
            let glyphRange = layoutManager.glyphRange(forCharacterRange: lineRange, actualCharacterRange: nil)
            let lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphRange.location, effectiveRange: nil, withoutAdditionalLayout: true)
            let yPos = lineRect.minY + textOriginY - visibleRect.minY
            if yPos > bounds.height { break }
            if yPos + lineRect.height < 0 {
                lineNumber += 1
                let nextIdx = NSMaxRange(lineRange)
                if nextIdx <= charIdx { break }
                charIdx = nextIdx
                continue
            }

            let isActive = (lineRange.location == activeLineRange.location)
            if isActive {
                theme.nsBg1Color.withAlphaComponent(0.65).setFill()
                NSRect(x: 0, y: yPos, width: bounds.width - 1, height: lineRect.height).fill()
            }
            drawNumber(lineNumber, rect: NSRect(x: 0, y: yPos, width: bounds.width - 10, height: lineRect.height), font: numberFont, isActive: isActive)

            lineNumber += 1
            let nextIdx = NSMaxRange(lineRange)
            if nextIdx <= charIdx { break }
            charIdx = nextIdx
        }

        // Trailing empty line after final newline
        if contentLen > 0 && content.character(at: contentLen - 1) == 10 {
            let extraRect = layoutManager.extraLineFragmentRect
            let yPos = extraRect.minY + textOriginY - visibleRect.minY
            let lineHeight = max(extraRect.height, editorFont.pointSize + 3)
            if yPos + lineHeight >= 0 && yPos <= bounds.height {
                let isActive = (selRange.location == contentLen)
                if isActive {
                    theme.nsBg1Color.withAlphaComponent(0.65).setFill()
                    NSRect(x: 0, y: yPos, width: bounds.width - 1, height: lineHeight).fill()
                }
                drawNumber(lineNumber, rect: NSRect(x: 0, y: yPos, width: bounds.width - 10, height: lineHeight), font: numberFont, isActive: isActive)
            }
        }
    }

    private func drawNumber(_ number: Int, rect: NSRect, font: NSFont, isActive: Bool) {
        let str = "\(number)" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: isActive ? theme.nsFgOnBgDimColor : theme.nsGutterColor
        ]
        let size = str.size(withAttributes: attrs)
        let drawPoint = NSPoint(x: rect.maxX - size.width, y: rect.minY + (rect.height - size.height) / 2.0)
        str.draw(at: drawPoint, withAttributes: attrs)
    }
}
