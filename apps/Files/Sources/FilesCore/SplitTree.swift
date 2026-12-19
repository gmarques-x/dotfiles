import CoreGraphics
import Foundation

public enum SplitAxis: String, Codable, Equatable, Sendable {
    /// Left / right side-by-side panes.
    case horizontal
    /// Top / bottom stacked panes.
    case vertical
}

public enum NavigationDirection: Sendable {
    case left
    case right
    case up
    case down
}

public indirect enum SplitNode: Identifiable, Equatable, Codable, Sendable {
    case leaf(paneID: UUID)
    case split(id: UUID, axis: SplitAxis, ratio: Double, first: SplitNode, second: SplitNode)

    public static let minRatio: Double = 0.15
    public static let maxRatio: Double = 0.85

    public var id: UUID {
        switch self {
        case let .leaf(paneID):
            return paneID
        case let .split(id, _, _, _, _):
            return id
        }
    }

    public var allPaneIDs: [UUID] {
        switch self {
        case let .leaf(paneID):
            return [paneID]
        case let .split(_, _, _, first, second):
            return first.allPaneIDs + second.allPaneIDs
        }
    }

    public func contains(paneID: UUID) -> Bool {
        switch self {
        case let .leaf(id):
            return id == paneID
        case let .split(_, _, _, first, second):
            return first.contains(paneID: paneID) || second.contains(paneID: paneID)
        }
    }

    public func splitting(
        paneID: UUID,
        axis: SplitAxis,
        newPaneID: UUID,
        splitID: UUID = UUID(),
        ratio: Double = 0.5
    ) -> SplitNode {
        switch self {
        case let .leaf(id):
            guard id == paneID else { return self }
            let clamped = Self.clampRatio(ratio)
            return .split(
                id: splitID,
                axis: axis,
                ratio: clamped,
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

    public func removing(paneID: UUID) -> SplitNode? {
        switch self {
        case let .leaf(id):
            return id == paneID ? nil : self
        case let .split(id, axis, ratio, first, second):
            let newFirst = first.removing(paneID: paneID)
            let newSecond = second.removing(paneID: paneID)
            switch (newFirst, newSecond) {
            case (nil, nil):
                return nil
            case let (nil, .some(remaining)):
                return remaining
            case let (.some(remaining), nil):
                return remaining
            case let (.some(f), .some(s)):
                return .split(id: id, axis: axis, ratio: ratio, first: f, second: s)
            }
        }
    }

    public func swapping(_ a: UUID, _ b: UUID) -> SplitNode {
        guard a != b, contains(paneID: a), contains(paneID: b) else {
            return self
        }
        return replacingLeafIDs { id in
            if id == a { return b }
            if id == b { return a }
            return id
        }
    }

    private func replacingLeafIDs(_ transform: (UUID) -> UUID) -> SplitNode {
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

    public func updatingRatio(splitID: UUID, ratio: Double) -> SplitNode {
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
    ) -> (node: SplitNode, createdIDs: [UUID]) {
        var slots: [UUID] = Array(existingPaneIDs.prefix(4))
        var created: [UUID] = []
        while slots.count < 4 {
            let newID = makePaneID()
            slots.append(newID)
            created.append(newID)
        }
        let topRow = SplitNode.split(
            id: makeSplitID(),
            axis: .horizontal,
            ratio: 0.5,
            first: .leaf(paneID: slots[0]),
            second: .leaf(paneID: slots[1])
        )
        let bottomRow = SplitNode.split(
            id: makeSplitID(),
            axis: .horizontal,
            ratio: 0.5,
            first: .leaf(paneID: slots[2]),
            second: .leaf(paneID: slots[3])
        )
        let root = SplitNode.split(
            id: makeSplitID(),
            axis: .vertical,
            ratio: 0.5,
            first: topRow,
            second: bottomRow
        )
        return (root, created)
    }

    public static func adjacentPane(
        from paneID: UUID,
        direction: NavigationDirection,
        rects: [UUID: CGRect]
    ) -> UUID? {
        guard let source = rects[paneID] else { return nil }
        let sourceCenter = CGPoint(x: source.midX, y: source.midY)

        var bestID: UUID?
        var bestScore: CGFloat = .greatestFiniteMagnitude

        for (candidateID, rect) in rects where candidateID != paneID {
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let dx = center.x - sourceCenter.x
            let dy = center.y - sourceCenter.y

            let primary: CGFloat
            let secondary: CGFloat
            switch direction {
            case .left:
                guard dx < -1 else { continue }
                primary = -dx
                secondary = abs(dy)
            case .right:
                guard dx > 1 else { continue }
                primary = dx
                secondary = abs(dy)
            case .up:
                guard dy < -1 else { continue }
                primary = -dy
                secondary = abs(dx)
            case .down:
                guard dy > 1 else { continue }
                primary = dy
                secondary = abs(dx)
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
