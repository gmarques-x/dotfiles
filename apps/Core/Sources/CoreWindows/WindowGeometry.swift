import CoreConfig
import CoreGraphics
import Foundation

public struct ScreenFrame: Equatable, Sendable {
    public let fullFrame: CGRect
    public let visibleFrame: CGRect

    public init(fullFrame: CGRect, visibleFrame: CGRect) {
        self.fullFrame = fullFrame
        self.visibleFrame = visibleFrame
    }
}

public enum WindowGeometry {
    public static func appKitToQuartz(rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: rect.origin.x,
            y: primaryScreenHeight - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    public static func quartzToAppKit(rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: rect.origin.x,
            y: primaryScreenHeight - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    public static func targetFrame(
        for action: WindowAction,
        currentFrame: CGRect,
        visibleFrame: CGRect,
        gap: CGFloat
    ) -> CGRect? {
        let maxSafeGap = floor(min(visibleFrame.width, visibleFrame.height) / 6)
        let g = max(0, min(gap, maxSafeGap))
        let inner = visibleFrame.insetBy(dx: g, dy: g)
        let halfW = floor((inner.width - g) / 2)
        let halfH = floor((inner.height - g) / 2)
        let thirdW = floor((inner.width - 2 * g) / 3)
        let twoThirdsW = floor((inner.width - g) * 2 / 3)

        switch action {
        case .leftHalf:
            return CGRect(x: inner.minX, y: inner.minY, width: halfW, height: inner.height)
        case .rightHalf:
            let x = inner.minX + halfW + g
            return CGRect(x: x, y: inner.minY, width: inner.maxX - x, height: inner.height)
        case .topHalf:
            return CGRect(x: inner.minX, y: inner.minY, width: inner.width, height: halfH)
        case .bottomHalf:
            let y = inner.minY + halfH + g
            return CGRect(x: inner.minX, y: y, width: inner.width, height: inner.maxY - y)

        case .topLeft:
            return CGRect(x: inner.minX, y: inner.minY, width: halfW, height: halfH)
        case .topRight:
            let x = inner.minX + halfW + g
            return CGRect(x: x, y: inner.minY, width: inner.maxX - x, height: halfH)
        case .bottomLeft:
            let y = inner.minY + halfH + g
            return CGRect(x: inner.minX, y: y, width: halfW, height: inner.maxY - y)
        case .bottomRight:
            let x = inner.minX + halfW + g
            let y = inner.minY + halfH + g
            return CGRect(x: x, y: y, width: inner.maxX - x, height: inner.maxY - y)

        case .leftThird:
            return CGRect(x: inner.minX, y: inner.minY, width: thirdW, height: inner.height)
        case .centerThird:
            let x = inner.minX + thirdW + g
            return CGRect(x: x, y: inner.minY, width: thirdW, height: inner.height)
        case .rightThird:
            let x = inner.minX + 2 * (thirdW + g)
            return CGRect(x: x, y: inner.minY, width: inner.maxX - x, height: inner.height)
        case .firstTwoThirds:
            return CGRect(x: inner.minX, y: inner.minY, width: twoThirdsW, height: inner.height)
        case .lastTwoThirds:
            let x = inner.maxX - twoThirdsW
            return CGRect(x: x, y: inner.minY, width: twoThirdsW, height: inner.height)

        case .maximize:
            return inner
        case .almostMaximize:
            let w = floor(inner.width * 0.9)
            let h = floor(inner.height * 0.9)
            let x = floor(inner.minX + (inner.width - w) / 2)
            let y = floor(inner.minY + (inner.height - h) / 2)
            return CGRect(x: x, y: y, width: w, height: h)
        case .center:
            let w = min(currentFrame.width, inner.width)
            let h = min(currentFrame.height, inner.height)
            let x = floor(inner.minX + (inner.width - w) / 2)
            let y = floor(inner.minY + (inner.height - h) / 2)
            return CGRect(x: x, y: y, width: w, height: h)

        case .makeLarger, .makeSmaller:
            let stepW = max(60, floor(inner.width * 0.06))
            let stepH = max(48, floor(inner.height * 0.06))
            let growing = (action == .makeLarger)
            let xAxis = resizeAxis(
                currentMin: currentFrame.minX,
                currentSize: currentFrame.width,
                innerMin: inner.minX,
                innerSize: inner.width,
                step: stepW,
                minSize: min(360, inner.width),
                growing: growing
            )
            let yAxis = resizeAxis(
                currentMin: currentFrame.minY,
                currentSize: currentFrame.height,
                innerMin: inner.minY,
                innerSize: inner.height,
                step: stepH,
                minSize: min(240, inner.height),
                growing: growing
            )
            return CGRect(x: xAxis.min, y: yAxis.min, width: xAxis.size, height: yAxis.size)

        case .restore, .nextDisplay, .previousDisplay,
             .previousDesktop, .nextDesktop:
            return nil
        }
    }

    private static func resizeAxis(
        currentMin: CGFloat,
        currentSize: CGFloat,
        innerMin: CGFloat,
        innerSize: CGFloat,
        step: CGFloat,
        minSize: CGFloat,
        growing: Bool,
        edgeTolerance: CGFloat = 4
    ) -> (min: CGFloat, size: CGFloat) {
        let innerMax = innerMin + innerSize
        let clampedMinSize = min(minSize, innerSize)
        let clampedCurrentSize = max(0, currentSize)
        let newSize: CGFloat
        if growing {
            newSize = min(innerSize, clampedCurrentSize + step)
        } else {
            newSize = min(innerSize, max(clampedMinSize, clampedCurrentSize - step))
        }

        let currentMax = currentMin + clampedCurrentSize
        let flushMin = abs(currentMin - innerMin) <= edgeTolerance
        let flushMax = abs(currentMax - innerMax) <= edgeTolerance

        let rawMin: CGFloat
        if flushMin && !flushMax {
            rawMin = innerMin
        } else if flushMax && !flushMin {
            rawMin = innerMax - newSize
        } else {
            let center = currentMin + clampedCurrentSize / 2
            rawMin = floor(center - newSize / 2)
        }

        let finalMin = min(max(rawMin, innerMin), innerMax - newSize)
        return (finalMin, newSize)
    }

    public static func moveFrame(_ frame: CGRect, from source: CGRect, to destination: CGRect) -> CGRect {
        guard source.width > 0, source.height > 0, destination.width > 0, destination.height > 0 else {
            return destination
        }
        let relX = (frame.minX - source.minX) / source.width
        let relY = (frame.minY - source.minY) / source.height
        let relW = min(1.0, frame.width / source.width)
        let relH = min(1.0, frame.height / source.height)

        let newW = max(120, min(destination.width, floor(destination.width * relW)))
        let newH = max(120, min(destination.height, floor(destination.height * relH)))
        let rawX = floor(destination.minX + destination.width * relX)
        let rawY = floor(destination.minY + destination.height * relY)

        let clampedX = min(max(rawX, destination.minX), destination.maxX - newW)
        let clampedY = min(max(rawY, destination.minY), destination.maxY - newH)
        return CGRect(x: clampedX, y: clampedY, width: newW, height: newH)
    }

    /// Finds the screen containing `point`, falling back to a 2pt outer-edge tolerance
    /// when macOS clamps cursor coordinates onto `fullFrame.maxX` or `fullFrame.maxY`.
    public static func screen(containing point: CGPoint, in screens: [ScreenFrame]) -> ScreenFrame? {
        if let exact = screens.first(where: { $0.fullFrame.contains(point) }) {
            return exact
        }
        return screens.first(where: { $0.fullFrame.insetBy(dx: -2, dy: -2).contains(point) })
    }
}
