import CoreConfig
import CoreGraphics
import Foundation

public enum DragSnapDetector {
    public static func detectAction(
        at point: CGPoint,
        in visibleFrame: CGRect,
        fullFrame: CGRect? = nil,
        edgeThreshold: CGFloat = 14,
        cornerThreshold: CGFloat = 64
    ) -> WindowAction? {
        let outerBounds = (fullFrame ?? visibleFrame).insetBy(dx: -edgeThreshold, dy: -edgeThreshold)
        guard outerBounds.contains(point) else {
            return nil
        }

        // Guard bottom-edge snapping against accidental Dock collisions:
        // when the Dock sits at the bottom, ignore points inside the Dock strip and
        // tighten the bottom-edge threshold just above the Dock.
        let hasBottomDock: Bool
        if let fullFrame {
            hasBottomDock = (fullFrame.maxY - visibleFrame.maxY) > 4
        } else {
            hasBottomDock = false
        }

        if hasBottomDock && point.y > visibleFrame.maxY {
            return nil
        }

        let bottomEdgeThreshold = hasBottomDock ? min(edgeThreshold, 8) : edgeThreshold

        let nearLeft = point.x <= visibleFrame.minX + edgeThreshold
        let nearRight = point.x >= visibleFrame.maxX - edgeThreshold
        let nearTop = point.y <= visibleFrame.minY + edgeThreshold
        let nearBottom = point.y >= visibleFrame.maxY - bottomEdgeThreshold && (!hasBottomDock || point.y <= visibleFrame.maxY)

        let inTopZone = point.y <= visibleFrame.minY + cornerThreshold
        let inBottomZone = point.y >= visibleFrame.maxY - cornerThreshold && (!hasBottomDock || point.y <= visibleFrame.maxY)
        let inLeftZone = point.x <= visibleFrame.minX + cornerThreshold
        let inRightZone = point.x >= visibleFrame.maxX - cornerThreshold

        if (nearLeft && inTopZone) || (nearTop && inLeftZone) {
            return .topLeft
        }
        if (nearRight && inTopZone) || (nearTop && inRightZone) {
            return .topRight
        }
        if (nearLeft && inBottomZone) || (nearBottom && inLeftZone) {
            return .bottomLeft
        }
        if (nearRight && inBottomZone) || (nearBottom && inRightZone) {
            return .bottomRight
        }

        if nearLeft { return .leftHalf }
        if nearRight { return .rightHalf }
        if nearTop { return .maximize }
        if nearBottom { return .bottomHalf }

        return nil
    }
}

public enum WindowMoveGuard {
    public static func canManipulate(isFullScreen: Bool, isPositionSettable: Bool) -> Bool {
        !isFullScreen && isPositionSettable
    }
}
