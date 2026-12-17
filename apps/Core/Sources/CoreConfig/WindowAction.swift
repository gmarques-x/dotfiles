import Foundation

public enum WindowActionCategory: String, CaseIterable, Identifiable, Sendable {
    case halves
    case quarters
    case thirds
    case sizing
    case displays
    case desktops

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .halves: return "Halves"
        case .quarters: return "Quarters"
        case .thirds: return "Thirds"
        case .sizing: return "Sizing & Position"
        case .displays: return "Displays"
        case .desktops: return "macOS Desktops"
        }
    }

    public var actions: [WindowAction] {
        switch self {
        case .halves:
            return [.leftHalf, .rightHalf, .topHalf, .bottomHalf]
        case .quarters:
            return [.topLeft, .topRight, .bottomLeft, .bottomRight]
        case .thirds:
            return [.leftThird, .centerThird, .rightThird, .firstTwoThirds, .lastTwoThirds]
        case .sizing:
            return [.maximize, .almostMaximize, .center, .makeSmaller, .makeLarger, .restore]
        case .displays:
            return [.nextDisplay, .previousDisplay]
        case .desktops:
            return [.previousDesktop, .nextDesktop]
        }
    }
}

public enum WindowAction: String, CaseIterable, Codable, CodingKeyRepresentable, Hashable, Sendable {
    // Halves
    case leftHalf
    case rightHalf
    case topHalf
    case bottomHalf

    // Quarters
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight

    // Thirds
    case leftThird
    case centerThird
    case rightThird
    case firstTwoThirds
    case lastTwoThirds

    // Sizing & position
    case maximize
    case almostMaximize
    case center
    case makeSmaller
    case makeLarger
    case restore

    // Multi-display
    case nextDisplay
    case previousDisplay

    // macOS Desktops (Spaces)
    case previousDesktop
    case nextDesktop

    public var displayName: String {
        switch self {
        case .leftHalf: return "Left Half"
        case .rightHalf: return "Right Half"
        case .topHalf: return "Top Half"
        case .bottomHalf: return "Bottom Half"
        case .topLeft: return "Top Left Quarter"
        case .topRight: return "Top Right Quarter"
        case .bottomLeft: return "Bottom Left Quarter"
        case .bottomRight: return "Bottom Right Quarter"
        case .leftThird: return "Left Third"
        case .centerThird: return "Center Third"
        case .rightThird: return "Right Third"
        case .firstTwoThirds: return "First Two Thirds"
        case .lastTwoThirds: return "Last Two Thirds"
        case .maximize: return "Maximize"
        case .almostMaximize: return "Almost Maximize"
        case .center: return "Center"
        case .makeSmaller: return "Make Smaller"
        case .makeLarger: return "Make Larger"
        case .restore: return "Restore / Undo"
        case .nextDisplay: return "Next Display"
        case .previousDisplay: return "Previous Display"
        case .previousDesktop: return "Move Window to Previous Desktop"
        case .nextDesktop: return "Move Window to Next Desktop"
        }
    }

    public var category: WindowActionCategory {
        switch self {
        case .leftHalf, .rightHalf, .topHalf, .bottomHalf:
            return .halves
        case .topLeft, .topRight, .bottomLeft, .bottomRight:
            return .quarters
        case .leftThird, .centerThird, .rightThird, .firstTwoThirds, .lastTwoThirds:
            return .thirds
        case .maximize, .almostMaximize, .center, .makeSmaller, .makeLarger, .restore:
            return .sizing
        case .nextDisplay, .previousDisplay:
            return .displays
        case .previousDesktop, .nextDesktop:
            return .desktops
        }
    }

    public var isDesktopAction: Bool {
        self == .previousDesktop || self == .nextDesktop
    }
}
