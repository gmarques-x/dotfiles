import AppKit
import SwiftUI

/// Motion timing and accessibility Reduced Motion / Reduce Transparency helpers.
public enum DotfilesMotion {
    public static let quickDuration: Double = 0.12
    public static let standardDuration: Double = 0.18
    public static let springStandard: Animation = .spring(response: 0.26, dampingFraction: 0.86)
    public static let springQuick: Animation = .spring(response: 0.18, dampingFraction: 0.88)

    @MainActor
    public static var systemReduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    @MainActor
    public static var systemReduceTransparency: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }

    public static func animation(_ anim: Animation, reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : anim
    }

    public static func withReducedMotion(
        _ reduceMotion: Bool,
        animation: Animation = .easeOut(duration: standardDuration),
        _ body: () -> Void
    ) {
        if reduceMotion {
            body()
        } else {
            withAnimation(animation, body)
        }
    }
}
