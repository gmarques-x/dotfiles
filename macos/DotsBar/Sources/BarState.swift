import Foundation

enum BarState: String, Equatable, Sendable {
    case collapsed // Closed: hides menu bar icons to the left; displays `<`
    case expanded  // Open: reveals menu bar icons to the left; displays `>`

    var toggled: BarState {
        switch self {
        case .collapsed: return .expanded
        case .expanded: return .collapsed
        }
    }

    var chevronSymbolName: String {
        switch self {
        case .collapsed: return "chevron.left"
        case .expanded: return "chevron.right"
        }
    }

    var chevronFallbackTitle: String {
        switch self {
        case .collapsed: return "<"
        case .expanded: return ">"
        }
    }

    var accessibilityDescription: String {
        switch self {
        case .collapsed: return "Show hidden menu bar items"
        case .expanded: return "Hide menu bar items"
        }
    }

    var tooltip: String {
        switch self {
        case .collapsed: return "Dots Bar — Left-click to show hidden icons · Right-click for settings"
        case .expanded: return "Dots Bar — Left-click to hide icons to the left · Right-click for settings"
        }
    }
}

enum BarLayout {
    static let toggleLength: Double = 22.0
    static let expandedSpacerLength: Double = 14.0
    static let minCollapsedSpacerLength: Double = 120.0
    static let fallbackCollapsedSpacerLength: Double = 480.0
    static let nonNotchedMaxSpacerLength: Double = 840.0

    /// Computes a safe curtain length that pushes icons left of the spacer into macOS overflow
    /// without exceeding the right menu-bar tray budget (values like 10,000pt get evicted on macOS 26/27).
    static func collapsedSpacerLength(
        toggleMinX: Double?,
        screenMinX: Double?,
        screenWidth: Double?,
        auxiliaryTopRightMinX: Double?,
        auxiliaryTopRightWidth: Double?
    ) -> Double {
        if let auxMinX = auxiliaryTopRightMinX, let auxWidth = auxiliaryTopRightWidth, auxWidth > 0 {
            let maxSafe = max(minCollapsedSpacerLength, auxWidth - 48.0)
            if let toggleMinX {
                let needed = max(minCollapsedSpacerLength, (toggleMinX - auxMinX) + 36.0)
                return min(needed, maxSafe)
            }
            return maxSafe
        }

        if let sMinX = screenMinX, let sWidth = screenWidth, sWidth > 0 {
            let maxSafe = min(nonNotchedMaxSpacerLength, max(minCollapsedSpacerLength, sWidth * 0.55))
            if let toggleMinX {
                let leftAppMenuEstimate = sMinX + sWidth * 0.35
                let needed = max(minCollapsedSpacerLength, (toggleMinX - leftAppMenuEstimate) + 36.0)
                return min(needed, maxSafe)
            }
            return maxSafe
        }

        return fallbackCollapsedSpacerLength
    }

    /// Only allow collapsing when the spacer sits strictly to the left of the chevron,
    /// preventing the chevron toggle itself from ever being pushed off-screen.
    static func canCollapse(spacerMinX: Double?, toggleMinX: Double?) -> Bool {
        guard let spacerMinX, let toggleMinX else { return false }
        return spacerMinX < toggleMinX
    }
}

enum BarClickAction: Equatable, Sendable {
    case toggle
    case showSettingsMenu
}

enum BarClickRouter {
    static func action(isRightClick: Bool, isControlPressed: Bool) -> BarClickAction {
        if isRightClick || isControlPressed {
            return .showSettingsMenu
        }
        return .toggle
    }
}
