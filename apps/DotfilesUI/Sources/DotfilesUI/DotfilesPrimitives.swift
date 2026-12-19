import AppKit
import SwiftUI

// MARK: - Zero-@State Interaction State Holder

/// Lightweight `ObservableObject` for per-control hover and focus state without SwiftUI `@State` macros.
@MainActor
public final class DotfilesHoverModel: ObservableObject {
    @Published public var isHovered: Bool = false
    @Published public var isFocused: Bool = false

    public init() {}
}

// MARK: - Window Drag Area

/// Transparent AppKit drag surface for custom full-bleed titlebars.
/// Double-click zooms the window; mouse drag moves the window.
public struct DotfilesWindowDragArea: NSViewRepresentable {
    public init() {}

    public func makeNSView(context: Context) -> DraggableWindowView {
        DraggableWindowView()
    }

    public func updateNSView(_ nsView: DraggableWindowView, context: Context) {}

    public final class DraggableWindowView: NSView {
        public override var mouseDownCanMoveWindow: Bool { true }

        public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        public override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                window?.performZoom(nil)
            } else {
                window?.performDrag(with: event)
            }
        }
    }
}

// MARK: - 40pt Full-Bleed Top Bar

public struct DotfilesTopBar<Leading: View, Center: View, Trailing: View>: View {
    private let theme: DotfilesThemePalette
    private let leadingTrafficLightInset: CGFloat
    private let leading: Leading
    private let center: Center
    private let trailing: Trailing

    public init(
        theme: DotfilesThemePalette,
        leadingTrafficLightInset: CGFloat = 68,
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder center: () -> Center,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.theme = theme
        self.leadingTrafficLightInset = leadingTrafficLightInset
        self.leading = leading()
        self.center = center()
        self.trailing = trailing()
    }

    public var body: some View {
        ZStack {
            DotfilesWindowDragArea()

            HStack(spacing: 8) {
                if leadingTrafficLightInset > 0 {
                    Color.clear
                        .frame(width: leadingTrafficLightInset, height: 1)
                }

                leading

                Spacer(minLength: 8)

                center

                Spacer(minLength: 8)

                trailing
            }
            .padding(.trailing, 12)
        }
        .frame(height: DotfilesDesignTokens.toolbarHeight)
        .background(theme.bgDimColor)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(theme.dividerColor)
                .frame(height: 1)
        }
    }
}

public extension DotfilesTopBar where Center == EmptyView {
    init(
        theme: DotfilesThemePalette,
        leadingTrafficLightInset: CGFloat = 68,
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.init(
            theme: theme,
            leadingTrafficLightInset: leadingTrafficLightInset,
            leading: leading,
            center: { EmptyView() },
            trailing: trailing
        )
    }
}

public extension DotfilesTopBar where Center == EmptyView, Trailing == EmptyView {
    init(
        theme: DotfilesThemePalette,
        leadingTrafficLightInset: CGFloat = 68,
        @ViewBuilder leading: () -> Leading
    ) {
        self.init(
            theme: theme,
            leadingTrafficLightInset: leadingTrafficLightInset,
            leading: leading,
            center: { EmptyView() },
            trailing: { EmptyView() }
        )
    }
}

// MARK: - Card Surface & Section Header

public struct DotfilesCardSurface<Content: View>: View {
    private let theme: DotfilesThemePalette
    private let padding: CGFloat
    private let cornerRadius: CGFloat
    private let content: Content

    public init(
        theme: DotfilesThemePalette,
        padding: CGFloat = 14,
        cornerRadius: CGFloat = DotfilesDesignTokens.cardRadius,
        @ViewBuilder content: () -> Content
    ) {
        self.theme = theme
        self.padding = padding
        self.cornerRadius = cornerRadius
        self.content = content()
    }

    public var body: some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(theme.bg1Color)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(theme.cardBorderColor, lineWidth: 1)
            )
    }
}

public struct DotfilesSectionHeader: View {
    private let title: String
    private let theme: DotfilesThemePalette

    public init(_ title: String, theme: DotfilesThemePalette) {
        self.title = title
        self.theme = theme
    }

    public var body: some View {
        Text(title.uppercased())
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(theme.fgMutedColor)
    }
}

// MARK: - Wrapping Flow Layout

/// Wrapping horizontal layout for footer target chips, tags, and filter pills.
public struct DotfilesFlowLayout: Layout {
    public let spacing: CGFloat
    public let lineSpacing: CGFloat

    public init(spacing: CGFloat = 6, lineSpacing: CGFloat = 6) {
        self.spacing = spacing
        self.lineSpacing = lineSpacing
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let rows = arrangeRows(maxWidth: maxWidth, subviews: subviews)
        guard !rows.isEmpty else { return .zero }

        var totalHeight: CGFloat = 0
        var maxRowWidth: CGFloat = 0
        for (index, row) in rows.enumerated() {
            totalHeight += row.height
            if index > 0 {
                totalHeight += lineSpacing
            }
            maxRowWidth = max(maxRowWidth, row.width)
        }
        return CGSize(width: proposal.width ?? maxRowWidth, height: totalHeight)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrangeRows(maxWidth: bounds.width, subviews: subviews)
        var y = bounds.minY
        for row in rows {
            var x = bounds.minX
            for item in row.items {
                let size = item.size
                let yOffset = y + (row.height - size.height) * 0.5
                item.subview.place(
                    at: CGPoint(x: x, y: yOffset),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(size)
                )
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct RowItem {
        let subview: LayoutSubview
        let size: CGSize
    }

    private struct Row {
        var items: [RowItem] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrangeRows(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            let neededWidth = current.items.isEmpty ? size.width : (current.width + spacing + size.width)
            if !current.items.isEmpty && neededWidth > maxWidth {
                rows.append(current)
                current = Row(items: [RowItem(subview: subview, size: size)], width: size.width, height: size.height)
            } else {
                current.items.append(RowItem(subview: subview, size: size))
                current.width = neededWidth
                current.height = max(current.height, size.height)
            }
        }

        if !current.items.isEmpty {
            rows.append(current)
        }
        return rows
    }
}

// MARK: - Suite Button Style

public struct SuiteButtonStyle: ButtonStyle {
    public enum Kind: Equatable, Sendable {
        case primary
        case secondary
        case danger
        case dangerSubtle
        case ghost
    }

    public enum Size: Equatable, Sendable {
        case compact
        case regular

        public var minHeight: CGFloat {
            switch self {
            case .compact: return 24
            case .regular: return 28
            }
        }

        public var horizontalPadding: CGFloat {
            switch self {
            case .compact: return 9
            case .regular: return 12
            }
        }

        public var fontSize: CGFloat {
            switch self {
            case .compact: return 11
            case .regular: return 12
            }
        }
    }

    public let kind: Kind
    public let size: Size
    public let theme: DotfilesThemePalette
    public let isActive: Bool
    public let fullWidth: Bool

    public init(
        _ kind: Kind = .secondary,
        size: Size = .regular,
        theme: DotfilesThemePalette,
        isActive: Bool = false,
        fullWidth: Bool = false
    ) {
        self.kind = kind
        self.size = size
        self.theme = theme
        self.isActive = isActive
        self.fullWidth = fullWidth
    }

    public func makeBody(configuration: Configuration) -> some View {
        SuiteButtonBody(
            configuration: configuration,
            kind: kind,
            size: size,
            theme: theme,
            isActive: isActive,
            fullWidth: fullWidth
        )
    }
}

private struct SuiteButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let kind: SuiteButtonStyle.Kind
    let size: SuiteButtonStyle.Size
    let theme: DotfilesThemePalette
    let isActive: Bool
    let fullWidth: Bool

    @StateObject private var hoverModel = DotfilesHoverModel()
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let hovered = hoverModel.isHovered && isEnabled
        let pressed = configuration.isPressed && isEnabled
        let state: DotfilesButtonState = pressed ? .pressed : (hovered ? .hovered : .idle)

        configuration.label
            .font(.system(size: size.fontSize, weight: labelWeight))
            .foregroundStyle(foregroundColor(state: state))
            .padding(.horizontal, size.horizontalPadding)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .frame(minHeight: size.minHeight)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                    .fill(backgroundColor(state: state))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                    .strokeBorder(borderColor(hovered: hovered), lineWidth: 1)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                    .strokeBorder(
                        isFocused && isEnabled ? theme.accentColor : Color.clear,
                        lineWidth: DotfilesDesignTokens.focusRingWidth
                    )
                    .allowsHitTesting(false)
            )
            .contentShape(RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous))
            .opacity(isEnabled ? 1.0 : 0.45)
            .animation(
                DotfilesMotion.animation(.easeOut(duration: DotfilesMotion.quickDuration), reduceMotion: reduceMotion),
                value: hovered
            )
            .animation(
                DotfilesMotion.animation(.easeOut(duration: DotfilesMotion.quickDuration), reduceMotion: reduceMotion),
                value: pressed
            )
            .onHover { hovering in
                hoverModel.isHovered = hovering
            }
    }

    private var labelWeight: Font.Weight {
        switch kind {
        case .primary, .danger, .dangerSubtle:
            return .semibold
        case .secondary, .ghost:
            return isActive ? .semibold : .medium
        }
    }

    private func foregroundColor(state: DotfilesButtonState) -> Color {
        switch kind {
        case .primary:
            return theme.primaryButtonForegroundColor(state: state)
        case .secondary:
            return theme.secondaryButtonForegroundColor(isActive: isActive)
        case .danger:
            return theme.dangerButtonForegroundColor(state: state)
        case .dangerSubtle:
            return theme.dangerSubtleForegroundColor
        case .ghost:
            return theme.ghostButtonForegroundColor(isActive: isActive)
        }
    }

    private func backgroundColor(state: DotfilesButtonState) -> Color {
        switch kind {
        case .primary:
            return theme.primaryButtonFillColor(state: state)
        case .secondary:
            return theme.secondaryButtonFillColor(state: state, isActive: isActive)
        case .danger:
            return theme.dangerButtonFillColor(state: state)
        case .dangerSubtle:
            return theme.dangerSubtleFillColor(state: state)
        case .ghost:
            return theme.ghostButtonFillColor(state: state, isActive: isActive)
        }
    }

    private func borderColor(hovered: Bool) -> Color {
        switch kind {
        case .primary, .danger:
            return Color.clear
        case .secondary:
            if isActive {
                return theme.accentColor.opacity(0.55)
            }
            return theme.cardBorderColor
        case .dangerSubtle:
            return theme.redColor.opacity(hovered ? 0.65 : 0.42)
        case .ghost:
            return Color.clear
        }
    }
}

// MARK: - Focus Ring Helpers for Plain & Custom Interactive Controls

/// Drop-in replacement for `.buttonStyle(.plain)` on custom card, row, and toolbar buttons
/// that paints a `2pt` `theme.accentColor` keyboard focus ring when focused.
public struct DotfilesPlainFocusButtonStyle: ButtonStyle {
    public let theme: DotfilesThemePalette
    public let cornerRadius: CGFloat
    public let hoverTint: Color?

    public init(
        theme: DotfilesThemePalette,
        cornerRadius: CGFloat = DotfilesDesignTokens.controlRadius,
        hoverTint: Color? = nil
    ) {
        self.theme = theme
        self.cornerRadius = cornerRadius
        self.hoverTint = hoverTint
    }

    public func makeBody(configuration: Configuration) -> some View {
        DotfilesPlainFocusButtonBody(
            configuration: configuration,
            theme: theme,
            cornerRadius: cornerRadius,
            hoverTint: hoverTint
        )
    }
}

private struct DotfilesPlainFocusButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let theme: DotfilesThemePalette
    let cornerRadius: CGFloat
    let hoverTint: Color?

    @StateObject private var hoverModel = DotfilesHoverModel()
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused

    var body: some View {
        let hovered = hoverModel.isHovered && isEnabled

        configuration.label
            .background {
                if let hoverTint, hovered {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(hoverTint)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        isFocused && isEnabled ? theme.accentColor : Color.clear,
                        lineWidth: DotfilesDesignTokens.focusRingWidth
                    )
                    .allowsHitTesting(false)
            )
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .opacity(configuration.isPressed && isEnabled ? 0.85 : 1.0)
            .onHover { hovering in
                hoverModel.isHovered = hovering
            }
    }
}

/// Focus ring modifier for custom `.focusable()` controls or views with explicit focus state.
public struct DotfilesFocusRingModifier: ViewModifier {
    private let theme: DotfilesThemePalette
    private let cornerRadius: CGFloat
    private let isFocusedOverride: Bool?

    @FocusState private var isFocused: Bool
    @Environment(\.isEnabled) private var isEnabled

    public init(
        theme: DotfilesThemePalette,
        cornerRadius: CGFloat = DotfilesDesignTokens.controlRadius,
        isFocused: Bool? = nil
    ) {
        self.theme = theme
        self.cornerRadius = cornerRadius
        self.isFocusedOverride = isFocused
    }

    public func body(content: Content) -> some View {
        let active = (isFocusedOverride ?? isFocused) && isEnabled
        if isFocusedOverride == nil {
            content
                .focused($isFocused)
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            active ? theme.accentColor : Color.clear,
                            lineWidth: DotfilesDesignTokens.focusRingWidth
                        )
                        .allowsHitTesting(false)
                )
        } else {
            content
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            active ? theme.accentColor : Color.clear,
                            lineWidth: DotfilesDesignTokens.focusRingWidth
                        )
                        .allowsHitTesting(false)
                )
        }
    }
}

public extension View {
    func dotfilesFocusRing(
        theme: DotfilesThemePalette,
        cornerRadius: CGFloat = DotfilesDesignTokens.controlRadius,
        isFocused: Bool? = nil
    ) -> some View {
        modifier(DotfilesFocusRingModifier(theme: theme, cornerRadius: cornerRadius, isFocused: isFocused))
    }
}

// MARK: - Status Pill

public struct DotfilesStatusPill: View {
    private let text: String
    private let semantic: DotfilesSemanticColor
    private let systemImage: String?
    private let monospaced: Bool
    private let theme: DotfilesThemePalette

    public init(
        _ text: String,
        semantic: DotfilesSemanticColor,
        systemImage: String? = nil,
        monospaced: Bool = false,
        theme: DotfilesThemePalette
    ) {
        self.text = text
        self.semantic = semantic
        self.systemImage = systemImage
        self.monospaced = monospaced
        self.theme = theme
    }

    public var body: some View {
        let base = theme.semanticColor(for: semantic)
        let fg = theme.statusForegroundColor(for: semantic)

        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 9.5, weight: .semibold))
                    .accessibilityHidden(true)
            }
            Text(text)
                .font(.system(size: 10, weight: .semibold, design: monospaced ? .monospaced : .default))
                .monospacedDigit()
        }
        .foregroundStyle(fg)
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(Capsule().fill(base.opacity(0.15)))
        .overlay(Capsule().strokeBorder(base.opacity(0.34), lineWidth: 1))
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
    }
}

// MARK: - Search Field & Container

public final class DotfilesSearchNSTextField: NSTextField {
    public var onCancel: (() -> Void)?
    public var onFocusChange: ((Bool) -> Void)?

    public override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    public override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            onFocusChange?(true)
        }
        return accepted
    }
}

public struct DotfilesSearchField: NSViewRepresentable {
    @Binding private var text: String
    private let placeholder: String
    private let theme: DotfilesThemePalette
    private let focusTrigger: Int
    private let onFocusChange: ((Bool) -> Void)?
    private let onSubmit: (() -> Void)?

    public init(
        text: Binding<String>,
        placeholder: String = "Search",
        theme: DotfilesThemePalette,
        focusTrigger: Int = 0,
        onFocusChange: ((Bool) -> Void)? = nil,
        onSubmit: (() -> Void)? = nil
    ) {
        self._text = text
        self.placeholder = placeholder
        self.theme = theme
        self.focusTrigger = focusTrigger
        self.onFocusChange = onFocusChange
        self.onSubmit = onSubmit
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeNSView(context: Context) -> DotfilesSearchNSTextField {
        let field = DotfilesSearchNSTextField()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        field.textColor = theme.nsFgOnBg1Color
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.placeholderAttributedString = placeholderString()
        field.stringValue = text
        field.delegate = context.coordinator
        field.onFocusChange = { focused in
            context.coordinator.parent.onFocusChange?(focused)
        }
        field.onCancel = {
            let coord = context.coordinator
            if !coord.parent.text.isEmpty {
                coord.parent.text = ""
                field.stringValue = ""
            } else {
                field.window?.makeFirstResponder(nil)
            }
        }
        return field
    }

    public func updateNSView(_ nsView: DotfilesSearchNSTextField, context: Context) {
        context.coordinator.parent = self
        nsView.textColor = theme.nsFgOnBg1Color
        nsView.placeholderAttributedString = placeholderString()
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

    private func placeholderString() -> NSAttributedString {
        NSAttributedString(
            string: placeholder,
            attributes: [
                .foregroundColor: theme.nsFgMutedColor,
                .font: NSFont.systemFont(ofSize: 12, weight: .regular)
            ]
        )
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: DotfilesSearchField
        var lastFocusTrigger: Int

        init(parent: DotfilesSearchField) {
            self.parent = parent
            self.lastFocusTrigger = parent.focusTrigger
        }

        public func controlTextDidBeginEditing(_ obj: Notification) {
            parent.onFocusChange?(true)
        }

        public func controlTextDidEndEditing(_ obj: Notification) {
            parent.onFocusChange?(false)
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

public struct DotfilesSearchContainer: View {
    @Binding private var text: String
    private let placeholder: String
    private let theme: DotfilesThemePalette
    private let focusTrigger: Int
    private let onSubmit: (() -> Void)?

    @StateObject private var focusModel = DotfilesHoverModel()

    public init(
        text: Binding<String>,
        placeholder: String = "Search",
        theme: DotfilesThemePalette,
        focusTrigger: Int = 0,
        onSubmit: (() -> Void)? = nil
    ) {
        self._text = text
        self.placeholder = placeholder
        self.theme = theme
        self.focusTrigger = focusTrigger
        self.onSubmit = onSubmit
    }

    public var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(theme.fgMutedColor)

            DotfilesSearchField(
                text: $text,
                placeholder: placeholder,
                theme: theme,
                focusTrigger: focusTrigger,
                onFocusChange: { focused in
                    focusModel.isFocused = focused
                },
                onSubmit: onSubmit
            )
            .frame(height: 18)

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.fgMutedColor)
                        .frame(
                            minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                            minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
                .help("Clear search")
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, text.isEmpty ? 9 : 4)
        .frame(minHeight: 26)
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                .fill(theme.bg1Color)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                .strokeBorder(
                    focusModel.isFocused ? theme.accentColor : theme.cardBorderColor,
                    lineWidth: focusModel.isFocused ? DotfilesDesignTokens.focusRingWidth : 1
                )
        )
    }
}
