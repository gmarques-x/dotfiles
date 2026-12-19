import CoreGraphics
import Foundation

public enum EditorSplitAxis: String, Codable, Equatable, Sendable {
    case horizontal
    case vertical
}

public enum EditorNavigationDirection: Sendable {
    case left
    case right
    case up
    case down
}

public indirect enum EditorSplitNode: Identifiable, Equatable, Codable, Sendable {
    case leaf(paneID: UUID)
    case split(id: UUID, axis: EditorSplitAxis, ratio: Double, first: EditorSplitNode, second: EditorSplitNode)

    public static let minRatio: Double = 0.15
    public static let maxRatio: Double = 0.85

    public var id: UUID {
        switch self {
        case let .leaf(paneID): return paneID
        case let .split(id, _, _, _, _): return id
        }
    }

    public var allPaneIDs: [UUID] {
        switch self {
        case let .leaf(paneID): return [paneID]
        case let .split(_, _, _, first, second): return first.allPaneIDs + second.allPaneIDs
        }
    }

    public func contains(paneID: UUID) -> Bool {
        switch self {
        case let .leaf(id): return id == paneID
        case let .split(_, _, _, first, second): return first.contains(paneID: paneID) || second.contains(paneID: paneID)
        }
    }

    public func splitting(
        paneID: UUID,
        axis: EditorSplitAxis,
        newPaneID: UUID,
        splitID: UUID = UUID(),
        ratio: Double = 0.5
    ) -> EditorSplitNode {
        switch self {
        case let .leaf(id):
            guard id == paneID else { return self }
            return .split(
                id: splitID,
                axis: axis,
                ratio: Self.clampRatio(ratio),
                first: .leaf(paneID: id),
                second: .leaf(paneID: newPaneID)
            )
        case let .split(id, nodeAxis, nodeRatio, first, second):
            return .split(
                id: id,
                axis: nodeAxis,
                ratio: nodeRatio,
                first: first.splitting(paneID: paneID, axis: axis, newPaneID: newPaneID, splitID: splitID, ratio: ratio),
                second: second.splitting(paneID: paneID, axis: axis, newPaneID: newPaneID, splitID: splitID, ratio: ratio)
            )
        }
    }

    public func removing(paneID: UUID) -> EditorSplitNode? {
        switch self {
        case let .leaf(id):
            return id == paneID ? nil : self
        case let .split(id, axis, ratio, first, second):
            let newFirst = first.removing(paneID: paneID)
            let newSecond = second.removing(paneID: paneID)
            switch (newFirst, newSecond) {
            case (nil, nil): return nil
            case let (nil, .some(rem)): return rem
            case let (.some(rem), nil): return rem
            case let (.some(f), .some(s)): return .split(id: id, axis: axis, ratio: ratio, first: f, second: s)
            }
        }
    }

    public func swapping(_ a: UUID, _ b: UUID) -> EditorSplitNode {
        guard a != b, contains(paneID: a), contains(paneID: b) else { return self }
        return replacingLeafIDs { id in
            if id == a { return b }
            if id == b { return a }
            return id
        }
    }

    private func replacingLeafIDs(_ transform: (UUID) -> UUID) -> EditorSplitNode {
        switch self {
        case let .leaf(paneID):
            return .leaf(paneID: transform(paneID))
        case let .split(id, axis, ratio, first, second):
            return .split(
                id: id,
                axis: axis,
                ratio: ratio,
                first: first.replacingLeafIDs(transform),
                second: second.replacingLeafIDs(transform)
            )
        }
    }

    public func updatingRatio(splitID: UUID, ratio: Double) -> EditorSplitNode {
        let clamped = Self.clampRatio(ratio)
        switch self {
        case .leaf:
            return self
        case let .split(id, axis, currentRatio, first, second):
            if id == splitID {
                return .split(id: id, axis: axis, ratio: clamped, first: first, second: second)
            }
            return .split(
                id: id,
                axis: axis,
                ratio: currentRatio,
                first: first.updatingRatio(splitID: splitID, ratio: clamped),
                second: second.updatingRatio(splitID: splitID, ratio: clamped)
            )
        }
    }

    public static func quadLayout(
        existingPaneIDs: [UUID],
        makePaneID: () -> UUID = { UUID() },
        makeSplitID: () -> UUID = { UUID() }
    ) -> (node: EditorSplitNode, createdIDs: [UUID]) {
        var slots = Array(existingPaneIDs.prefix(4))
        var created: [UUID] = []
        while slots.count < 4 {
            let newID = makePaneID()
            slots.append(newID)
            created.append(newID)
        }
        let top = EditorSplitNode.split(id: makeSplitID(), axis: .horizontal, ratio: 0.5, first: .leaf(paneID: slots[0]), second: .leaf(paneID: slots[1]))
        let bottom = EditorSplitNode.split(id: makeSplitID(), axis: .horizontal, ratio: 0.5, first: .leaf(paneID: slots[2]), second: .leaf(paneID: slots[3]))
        return (.split(id: makeSplitID(), axis: .vertical, ratio: 0.5, first: top, second: bottom), created)
    }

    public static func balancedLayout(
        paneIDs: [UUID],
        makeSplitID: () -> UUID = { UUID() }
    ) -> EditorSplitNode? {
        guard !paneIDs.isEmpty else { return nil }
        if paneIDs.count == 1 {
            return .leaf(paneID: paneIDs[0])
        }
        if paneIDs.count <= 3 {
            return horizontalRow(paneIDs, makeSplitID: makeSplitID)
        }
        let topCount = (paneIDs.count + 1) / 2
        let topRow = horizontalRow(Array(paneIDs.prefix(topCount)), makeSplitID: makeSplitID)
        let bottomRow = horizontalRow(Array(paneIDs.dropFirst(topCount)), makeSplitID: makeSplitID)
        return .split(id: makeSplitID(), axis: .vertical, ratio: 0.5, first: topRow, second: bottomRow)
    }

    private static func horizontalRow(_ ids: [UUID], makeSplitID: () -> UUID) -> EditorSplitNode {
        precondition(!ids.isEmpty)
        if ids.count == 1 {
            return .leaf(paneID: ids[0])
        }
        let ratio = 1.0 / Double(ids.count)
        let rest = horizontalRow(Array(ids.dropFirst()), makeSplitID: makeSplitID)
        return .split(id: makeSplitID(), axis: .horizontal, ratio: ratio, first: .leaf(paneID: ids[0]), second: rest)
    }

    public static func adjacentPane(
        from paneID: UUID,
        direction: EditorNavigationDirection,
        rects: [UUID: CGRect]
    ) -> UUID? {
        guard let source = rects[paneID] else { return nil }
        let srcCenter = CGPoint(x: source.midX, y: source.midY)
        var bestID: UUID?
        var bestScore: CGFloat = .greatestFiniteMagnitude

        for (candidateID, rect) in rects where candidateID != paneID {
            let dx = rect.midX - srcCenter.x
            let dy = rect.midY - srcCenter.y
            let primary: CGFloat
            let secondary: CGFloat
            switch direction {
            case .left:
                guard dx < -1 else { continue }
                primary = -dx; secondary = abs(dy)
            case .right:
                guard dx > 1 else { continue }
                primary = dx; secondary = abs(dy)
            case .up:
                guard dy < -1 else { continue }
                primary = -dy; secondary = abs(dx)
            case .down:
                guard dy > 1 else { continue }
                primary = dy; secondary = abs(dx)
            }
            let score = primary + secondary * 2.2
            if score < bestScore {
                bestScore = score
                bestID = candidateID
            }
        }
        return bestID
    }

    public static func clampRatio(_ ratio: Double) -> Double {
        guard ratio.isFinite else { return 0.5 }
        return min(max(ratio, minRatio), maxRatio)
    }
}

public struct EditorDividerGeometry: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let axis: EditorSplitAxis
    public let frame: CGRect
    public let containerBounds: CGRect
    public let ratio: Double

    public init(id: UUID, axis: EditorSplitAxis, frame: CGRect, containerBounds: CGRect, ratio: Double) {
        self.id = id
        self.axis = axis
        self.frame = frame
        self.containerBounds = containerBounds
        self.ratio = ratio
    }
}

public struct EditorLayoutResult: Equatable, Sendable {
    public let paneRects: [UUID: CGRect]
    public let dividers: [EditorDividerGeometry]
}

public enum EditorLayoutGeometry {
    public static func compute(
        node: EditorSplitNode,
        in bounds: CGRect,
        gap: CGFloat = 6,
        zoomedPaneID: UUID? = nil
    ) -> EditorLayoutResult {
        var rects: [UUID: CGRect] = [:]
        var dividers: [EditorDividerGeometry] = []
        let safe = CGRect(x: bounds.origin.x, y: bounds.origin.y, width: max(0, bounds.width), height: max(0, bounds.height))
        layout(node: node, in: safe, gap: max(0, gap), rects: &rects, dividers: &dividers)
        if let zoomedPaneID, rects[zoomedPaneID] != nil {
            rects[zoomedPaneID] = safe
            return EditorLayoutResult(paneRects: rects, dividers: [])
        }
        return EditorLayoutResult(paneRects: rects, dividers: dividers)
    }

    private static func layout(
        node: EditorSplitNode,
        in rect: CGRect,
        gap: CGFloat,
        rects: inout [UUID: CGRect],
        dividers: inout [EditorDividerGeometry]
    ) {
        switch node {
        case let .leaf(paneID):
            rects[paneID] = rect
        case let .split(id, axis, ratio, first, second):
            let clamped = CGFloat(EditorSplitNode.clampRatio(ratio))
            switch axis {
            case .horizontal:
                let available = max(0, rect.width - gap)
                let firstW = (available * clamped).rounded(.toNearestOrAwayFromZero)
                let secondW = max(0, available - firstW)
                dividers.append(EditorDividerGeometry(id: id, axis: axis, frame: CGRect(x: rect.minX + firstW, y: rect.minY, width: gap, height: rect.height), containerBounds: rect, ratio: Double(clamped)))
                layout(node: first, in: CGRect(x: rect.minX, y: rect.minY, width: firstW, height: rect.height), gap: gap, rects: &rects, dividers: &dividers)
                layout(node: second, in: CGRect(x: rect.minX + firstW + gap, y: rect.minY, width: secondW, height: rect.height), gap: gap, rects: &rects, dividers: &dividers)
            case .vertical:
                let available = max(0, rect.height - gap)
                let firstH = (available * clamped).rounded(.toNearestOrAwayFromZero)
                let secondH = max(0, available - firstH)
                dividers.append(EditorDividerGeometry(id: id, axis: axis, frame: CGRect(x: rect.minX, y: rect.minY + firstH, width: rect.width, height: gap), containerBounds: rect, ratio: Double(clamped)))
                layout(node: first, in: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: firstH), gap: gap, rects: &rects, dividers: &dividers)
                layout(node: second, in: CGRect(x: rect.minX, y: rect.minY + firstH + gap, width: rect.width, height: secondH), gap: gap, rects: &rects, dividers: &dividers)
            }
        }
    }

    public static func hitTestPane(at point: CGPoint, in rects: [UUID: CGRect], excluding: UUID? = nil) -> UUID? {
        for (id, rect) in rects where id != excluding && rect.contains(point) {
            return id
        }
        return nil
    }
}
