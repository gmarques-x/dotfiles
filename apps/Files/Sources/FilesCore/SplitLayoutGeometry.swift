import CoreGraphics
import Foundation

public struct DividerGeometry: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let axis: SplitAxis
    public let frame: CGRect
    public let containerBounds: CGRect
    public let ratio: Double

    public init(id: UUID, axis: SplitAxis, frame: CGRect, containerBounds: CGRect, ratio: Double) {
        self.id = id
        self.axis = axis
        self.frame = frame
        self.containerBounds = containerBounds
        self.ratio = ratio
    }
}

public struct SplitLayoutResult: Equatable, Sendable {
    public let paneRects: [UUID: CGRect]
    public let dividers: [DividerGeometry]

    public init(paneRects: [UUID: CGRect], dividers: [DividerGeometry]) {
        self.paneRects = paneRects
        self.dividers = dividers
    }
}

public enum SplitLayoutGeometry {
    public static func compute(
        node: SplitNode,
        in bounds: CGRect,
        gap: CGFloat = 6,
        zoomedPaneID: UUID? = nil
    ) -> SplitLayoutResult {
        var rects: [UUID: CGRect] = [:]
        var dividers: [DividerGeometry] = []

        let safeBounds = CGRect(
            x: bounds.origin.x,
            y: bounds.origin.y,
            width: max(0, bounds.width),
            height: max(0, bounds.height)
        )

        layout(node: node, in: safeBounds, gap: max(0, gap), rects: &rects, dividers: &dividers)

        if let zoomedPaneID, rects[zoomedPaneID] != nil {
            rects[zoomedPaneID] = safeBounds
            return SplitLayoutResult(paneRects: rects, dividers: [])
        }

        return SplitLayoutResult(paneRects: rects, dividers: dividers)
    }

    private static func layout(
        node: SplitNode,
        in rect: CGRect,
        gap: CGFloat,
        rects: inout [UUID: CGRect],
        dividers: inout [DividerGeometry]
    ) {
        switch node {
        case let .leaf(paneID):
            rects[paneID] = rect
        case let .split(id, axis, ratio, first, second):
            let clamped = CGFloat(SplitNode.clampRatio(ratio))
            switch axis {
            case .horizontal:
                let available = max(0, rect.width - gap)
                let firstW = (available * clamped).rounded(.toNearestOrAwayFromZero)
                let secondW = max(0, available - firstW)
                let firstRect = CGRect(x: rect.minX, y: rect.minY, width: firstW, height: rect.height)
                let dividerRect = CGRect(x: rect.minX + firstW, y: rect.minY, width: gap, height: rect.height)
                let secondRect = CGRect(x: rect.minX + firstW + gap, y: rect.minY, width: secondW, height: rect.height)
                dividers.append(DividerGeometry(id: id, axis: axis, frame: dividerRect, containerBounds: rect, ratio: Double(clamped)))
                layout(node: first, in: firstRect, gap: gap, rects: &rects, dividers: &dividers)
                layout(node: second, in: secondRect, gap: gap, rects: &rects, dividers: &dividers)

            case .vertical:
                let available = max(0, rect.height - gap)
                let firstH = (available * clamped).rounded(.toNearestOrAwayFromZero)
                let secondH = max(0, available - firstH)
                let firstRect = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: firstH)
                let dividerRect = CGRect(x: rect.minX, y: rect.minY + firstH, width: rect.width, height: gap)
                let secondRect = CGRect(x: rect.minX, y: rect.minY + firstH + gap, width: rect.width, height: secondH)
                dividers.append(DividerGeometry(id: id, axis: axis, frame: dividerRect, containerBounds: rect, ratio: Double(clamped)))
                layout(node: first, in: firstRect, gap: gap, rects: &rects, dividers: &dividers)
                layout(node: second, in: secondRect, gap: gap, rects: &rects, dividers: &dividers)
            }
        }
    }

    public static func hitTestPane(
        at point: CGPoint,
        in rects: [UUID: CGRect],
        excluding: UUID? = nil
    ) -> UUID? {
        for (id, rect) in rects where id != excluding {
            if rect.contains(point) {
                return id
            }
        }
        return nil
    }
}
