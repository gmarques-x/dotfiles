import SwiftUI

/// Unified layout tokens for Command Center matching Files.app & Editor.app.
public enum CCDesign {
    public static let cardRadius: CGFloat = 10
    public static let tileRadius: CGFloat = 7
    public static let controlRadius: CGFloat = 6
    public static let toolbarHeight: CGFloat = 40
    public static let tableHeaderHeight: CGFloat = 28
    public static let pagePadding: CGFloat = 16
    public static let sectionSpacing: CGFloat = 14
    public static let rowHorizontalPadding: CGFloat = 14
}

public struct CCSectionLabel: View {
    let text: String
    let theme: DotfilesThemePalette

    public init(_ text: String, theme: DotfilesThemePalette) {
        self.text = text
        self.theme = theme
    }

    public var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(theme.grey2Color)
    }
}

public struct CCStatusPill: View {
    let text: String
    let color: Color
    let monospaced: Bool

    public init(_ text: String, color: Color, monospaced: Bool = false) {
        self.text = text
        self.color = color
        self.monospaced = monospaced
    }

    public var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold, design: monospaced ? .monospaced : .default))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.15)))
            .overlay(Capsule().strokeBorder(color.opacity(0.32), lineWidth: 1))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }
}

public struct CCFilterChip: View {
    @Bindable var store: CommandCenterStore
    let id: String
    let title: String
    let active: Bool
    let tint: Color
    let dotColor: Color?
    let count: Int?
    let theme: DotfilesThemePalette
    let action: () -> Void

    public init(
        store: CommandCenterStore,
        id: String,
        title: String,
        active: Bool,
        tint: Color,
        dotColor: Color? = nil,
        count: Int? = nil,
        theme: DotfilesThemePalette,
        action: @escaping () -> Void
    ) {
        self.store = store
        self.id = id
        self.title = title
        self.active = active
        self.tint = tint
        self.dotColor = dotColor
        self.count = count
        self.theme = theme
        self.action = action
    }

    public var body: some View {
        let hoverKey = "chip-\(id)"
        let isHovered = store.hoveredID == hoverKey
        return Button(action: action) {
            HStack(spacing: 5) {
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 6.5, height: 6.5)
                }
                Text(title)
                    .font(.system(size: 11, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? theme.fgColor : theme.grey2Color)
                if let count {
                    Text("\(count)")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(active ? tint : theme.grey2Color)
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(
                Capsule().fill(
                    active
                        ? tint.opacity(0.16)
                        : (isHovered ? theme.bg2Color.opacity(0.65) : Color.clear)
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
        .buttonStyle(.plain)
        .onHover { h in
            if h { store.hoveredID = hoverKey } else if store.hoveredID == hoverKey { store.hoveredID = nil }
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
    case compact // height 24
    case regular // height 28

    var height: CGFloat {
        switch self {
        case .compact: return 24
        case .regular: return 28
        }
    }

    var horizontalPadding: CGFloat {
        switch self {
        case .compact: return 9
        case .regular: return 12
        }
    }

    var fontSize: CGFloat {
        switch self {
        case .compact: return 11
        case .regular: return 11.5
        }
    }
}

public struct CCActionButton: View {
    @Bindable var store: CommandCenterStore
    let id: String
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
        store: CommandCenterStore,
        id: String,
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
        self.store = store
        self.id = id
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

    public var body: some View {
        let hoverKey = "btn-\(id)"
        let isHovered = store.hoveredID == hoverKey && !isDisabled

        let bg: Color = {
            switch style {
            case .primary:
                return isHovered ? theme.accentColor.opacity(0.88) : theme.accentColor
            case .destructive:
                return isHovered ? theme.redColor.opacity(0.24) : theme.redColor.opacity(0.15)
            case .subtleAccent:
                return isHovered ? theme.accentColor.opacity(0.24) : theme.accentColor.opacity(0.15)
            case .secondary:
                if isActive {
                    return isHovered ? theme.accentColor.opacity(0.22) : theme.accentColor.opacity(0.16)
                }
                return isHovered ? theme.bg2Color.opacity(0.95) : theme.bg1Color
            }
        }()

        let fg: Color = {
            switch style {
            case .primary:
                return theme.onAccentColor
            case .destructive:
                return theme.redColor
            case .subtleAccent:
                return theme.accentColor
            case .secondary:
                return isActive ? theme.fgColor : theme.fgColor.opacity(0.92)
            }
        }()

        let border: Color = {
            switch style {
            case .primary:
                return Color.clear
            case .destructive:
                return theme.redColor.opacity(isHovered ? 0.65 : 0.42)
            case .subtleAccent:
                return theme.accentColor.opacity(isHovered ? 0.65 : 0.36)
            case .secondary:
                return isActive ? theme.accentColor.opacity(0.55) : theme.cardBorderColor
            }
        }()

        return Button(action: action) {
            HStack(spacing: 5) {
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 6.5, height: 6.5)
                }
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: size.fontSize, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: size.fontSize, weight: (style == .secondary && !isActive) ? .medium : .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(fg)
            .padding(.horizontal, size.horizontalPadding)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .frame(height: size.height)
            .background(
                RoundedRectangle(cornerRadius: CCDesign.controlRadius, style: .continuous)
                    .fill(bg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: CCDesign.controlRadius, style: .continuous)
                    .strokeBorder(border, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: CCDesign.controlRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.42 : 1.0)
        .onHover { h in
            if h { store.hoveredID = hoverKey } else if store.hoveredID == hoverKey { store.hoveredID = nil }
        }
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
        .foregroundStyle(theme.grey2Color)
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

    public init(
        systemImage: String,
        title: String,
        subtitle: String? = nil,
        theme: DotfilesThemePalette
    ) {
        self.systemImage = systemImage
        self.title = title
        self.subtitle = subtitle
        self.theme = theme
    }

    public var body: some View {
        VStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(theme.greyColor.opacity(0.65))
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.grey2Color)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.greyColor)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 16)
    }
}
