import CoreGraphics

/// Shared layout, spacing, radius, and hit-target tokens across all Dotfiles desktop apps.
public enum DotfilesDesignTokens {
    public static let toolbarHeight: CGFloat = 40
    public static let subBarHeight: CGFloat = 32
    public static let tableHeaderHeight: CGFloat = 28

    public static let cardRadius: CGFloat = 10
    public static let tileRadius: CGFloat = 7
    public static let controlRadius: CGFloat = 6

    public static let pagePadding: CGFloat = 16
    public static let sectionSpacing: CGFloat = 14
    public static let rowHorizontalPadding: CGFloat = 14

    public static let toolbarIconHitSize: CGSize = CGSize(width: 28, height: 28)
    public static let inlineIconHitSize: CGSize = CGSize(width: 24, height: 24)
    public static let focusRingWidth: CGFloat = 2
}
