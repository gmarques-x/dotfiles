import SwiftUI

/// Unified layout tokens for Command Center delegated to `DotfilesDesignTokens`.
public enum CCDesign {
    public static let cardRadius: CGFloat = DotfilesDesignTokens.cardRadius
    public static let tileRadius: CGFloat = DotfilesDesignTokens.tileRadius
    public static let controlRadius: CGFloat = DotfilesDesignTokens.controlRadius
    public static let toolbarHeight: CGFloat = DotfilesDesignTokens.toolbarHeight
    public static let tableHeaderHeight: CGFloat = DotfilesDesignTokens.tableHeaderHeight
    public static let pagePadding: CGFloat = DotfilesDesignTokens.pagePadding
    public static let sectionSpacing: CGFloat = DotfilesDesignTokens.sectionSpacing
    public static let rowHorizontalPadding: CGFloat = DotfilesDesignTokens.rowHorizontalPadding
}

public struct CCSectionLabel: View {
    let text: String
    let theme: DotfilesThemePalette

    public init(_ text: String, theme: DotfilesThemePalette) {
        self.text = text
        self.theme = theme
    }

    public var body: some View {
        DotfilesSectionHeader(text, theme: theme)
    }
}

public struct CCStatusPill: View {
    let text: String
    let semantic: DotfilesSemanticColor?
    let fallbackColor: Color?
    let systemImage: String?
    let monospaced: Bool
    let theme: DotfilesThemePalette?

    public init(
        _ text: String,
        semantic: DotfilesSemanticColor,
        systemImage: String? = nil,
        monospaced: Bool = false,
        theme: DotfilesThemePalette
    ) {
        self.text = text
        self.semantic = semantic
        self.fallbackColor = nil
        self.systemImage = systemImage
        self.monospaced = monospaced
        self.theme = theme
    }

    public init(
        _ text: String,
        color: Color,
        systemImage: String? = nil,
        monospaced: Bool = false,
        theme: DotfilesThemePalette = .everforestDark
    ) {
        self.text = text
        self.semantic = nil
        self.fallbackColor = color
        self.systemImage = systemImage
        self.monospaced = monospaced
        self.theme = theme
    }

    public var body: some View {
        if let semantic, let theme {
            DotfilesStatusPill(
                text,
                semantic: semantic,
                systemImage: systemImage,
                monospaced: monospaced,
                theme: theme
            )
        } else {
            let base = fallbackColor ?? Color.accentColor
            HStack(spacing: 4) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 9.5, weight: .semibold))
                }
                Text(text)
                    .font(.system(size: 10, weight: .semibold, design: monospaced ? .monospaced : .default))
                    .monospacedDigit()
            }
            .foregroundStyle(base)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(base.opacity(0.15)))
            .overlay(Capsule().strokeBorder(base.opacity(0.34), lineWidth: 1))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
        }
    }
}

public struct CCFilterChip: View {
    let title: String
    let active: Bool
    let tint: Color
    let activeForeground: Color?
    let dotColor: Color?
    let count: Int?
    let theme: DotfilesThemePalette
    let accessibilityHintText: String?
    let action: () -> Void

    @StateObject private var hoverModel = DotfilesHoverModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        title: String,
        active: Bool,
        tint: Color,
        activeForeground: Color? = nil,
        dotColor: Color? = nil,
        count: Int? = nil,
        theme: DotfilesThemePalette,
        accessibilityHintText: String? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.active = active
        self.tint = tint
        self.activeForeground = activeForeground
        self.dotColor = dotColor
        self.count = count
        self.theme = theme
        self.accessibilityHintText = accessibilityHintText
        self.action = action
    }

    public var body: some View {
        let isHovered = hoverModel.isHovered

        Button(action: action) {
            HStack(spacing: 5) {
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 6.5, height: 6.5)
                }
                Text(title)
                    .font(.system(size: 11, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? theme.fgOnBg1Color : theme.fgMutedColor)
                if let count {
                    Text("\(count)")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(active ? (activeForeground ?? theme.fgOnBg1Color) : theme.fgSubtleColor)
                }
            }
            .padding(.horizontal, 9)
            .frame(minHeight: 24)
            .background(
                Capsule().fill(
                    active
                        ? tint.opacity(0.16)
                        : (isHovered ? theme.bg2Color.opacity(0.75) : Color.clear)
                )
            )
            .overlay(
                Capsule().strokeBorder(
                    active
                        ? tint.opacity(0.52)
                        : theme.cardBorderColor.opacity(isHovered ? 0.9 : 0.65),
                    lineWidth: 1
                )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(
            DotfilesPlainFocusButtonStyle(
                theme: theme,
                cornerRadius: 12,
                hoverTint: nil
            )
        )
        .accessibilityLabel(count.map { "\(title), \($0)" } ?? title)
        .accessibilityValue(active ? "Selected" : "Not selected")
        .accessibilityHint(accessibilityHintText ?? "")
        .animation(
            DotfilesMotion.animation(.easeOut(duration: DotfilesMotion.quickDuration), reduceMotion: reduceMotion),
            value: isHovered
        )
        .onHover { hovering in
            hoverModel.isHovered = hovering
        }
    }
}

public enum CCButtonStyleKind {
    case primary
    case secondary
    case destructive
    case subtleAccent
}

public enum CCButtonSize {
    case compact
    case regular

    var suiteSize: SuiteButtonStyle.Size {
        switch self {
        case .compact: return .compact
        case .regular: return .regular
        }
    }
}

public struct CCActionButton: View {
    let title: String
    let style: CCButtonStyleKind
    let size: CCButtonSize
    let systemImage: String?
    let dotColor: Color?
    let isActive: Bool
    let isDisabled: Bool
    let fullWidth: Bool
    let theme: DotfilesThemePalette
    let action: () -> Void

    public init(
        title: String,
        style: CCButtonStyleKind = .secondary,
        size: CCButtonSize = .compact,
        systemImage: String? = nil,
        dotColor: Color? = nil,
        isActive: Bool = false,
        isDisabled: Bool = false,
        fullWidth: Bool = false,
        theme: DotfilesThemePalette,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.style = style
        self.size = size
        self.systemImage = systemImage
        self.dotColor = dotColor
        self.isActive = isActive
        self.isDisabled = isDisabled
        self.fullWidth = fullWidth
        self.theme = theme
        self.action = action
    }

    private var suiteKind: SuiteButtonStyle.Kind {
        switch style {
        case .primary: return .primary
        case .secondary: return .secondary
        case .destructive: return .dangerSubtle
        case .subtleAccent: return .ghost
        }
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 6.5, height: 6.5)
                }
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: size.suiteSize.fontSize, weight: .semibold))
                }
                Text(title)
                    .lineLimit(1)
            }
        }
        .buttonStyle(
            SuiteButtonStyle(
                suiteKind,
                size: size.suiteSize,
                theme: theme,
                isActive: style == .subtleAccent ? true : isActive,
                fullWidth: fullWidth
            )
        )
        .disabled(isDisabled)
    }
}

public struct CCToolbarBar<Content: View>: View {
    let theme: DotfilesThemePalette
    let content: Content

    public init(theme: DotfilesThemePalette, @ViewBuilder content: () -> Content) {
        self.theme = theme
        self.content = content()
    }

    public var body: some View {
        HStack(spacing: 8) {
            content
        }
        .padding(.horizontal, CCDesign.rowHorizontalPadding)
        .frame(height: CCDesign.toolbarHeight)
        .background(theme.bgDimColor)
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.dividerColor).frame(height: 1)
        }
    }
}

public struct CCTableHeaderRow<Content: View>: View {
    let theme: DotfilesThemePalette
    let content: Content

    public init(theme: DotfilesThemePalette, @ViewBuilder content: () -> Content) {
        self.theme = theme
        self.content = content()
    }

    public var body: some View {
        HStack(spacing: 8) {
            content
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(theme.fgMutedColor)
        .padding(.horizontal, CCDesign.rowHorizontalPadding)
        .frame(height: CCDesign.tableHeaderHeight)
        .background(theme.tableHeaderBgColor)
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.dividerColor).frame(height: 1)
        }
    }
}

public struct CCEmptyState: View {
    let systemImage: String
    let title: String
    let subtitle: String?
    let theme: DotfilesThemePalette
    let actionTitle: String?
    let action: (() -> Void)?

    public init(
        systemImage: String,
        title: String,
        subtitle: String? = nil,
        theme: DotfilesThemePalette,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) {
        self.systemImage = systemImage
        self.title = title
        self.subtitle = subtitle
        self.theme = theme
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        VStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(theme.fgSubtleColor)
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.fgOnBg1Color)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.fgMutedColor)
                    .multilineTextAlignment(.center)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 16)
    }
}
