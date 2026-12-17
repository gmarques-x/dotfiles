import CoreGraphics
import Foundation

public struct WindowUndoStack: Sendable {
    private var stacks: [String: [CGRect]] = [:]
    private var accessOrder: [String] = []
    private let maxDepth: Int
    private let maxWindows: Int

    public init(maxDepth: Int = 20, maxWindows: Int = 128) {
        self.maxDepth = max(1, maxDepth)
        self.maxWindows = max(1, maxWindows)
    }

    public var trackedWindowCount: Int {
        stacks.count
    }

    public mutating func record(windowKey: String, frame: CGRect) {
        var list = stacks[windowKey] ?? []
        if list.last == frame {
            touch(windowKey)
            return
        }
        list.append(frame)
        if list.count > maxDepth {
            list.removeFirst(list.count - maxDepth)
        }
        stacks[windowKey] = list
        touch(windowKey)
        evictIfNeeded()
    }

    public mutating func pop(windowKey: String) -> CGRect? {
        guard var list = stacks[windowKey], let last = list.popLast() else {
            return nil
        }
        if list.isEmpty {
            stacks.removeValue(forKey: windowKey)
            accessOrder.removeAll { $0 == windowKey }
        } else {
            stacks[windowKey] = list
            touch(windowKey)
        }
        return last
    }

    public mutating func evict(windowKey: String) {
        stacks.removeValue(forKey: windowKey)
        accessOrder.removeAll { $0 == windowKey }
    }

    /// Removes all undo entries belonging to a terminated process (`"\(pid)-..."` keys).
    public mutating func evict(pid: pid_t) {
        let prefix = "\(pid)-"
        let removedKeys = stacks.keys.filter { $0.hasPrefix(prefix) }
        guard !removedKeys.isEmpty else { return }
        for key in removedKeys {
            stacks.removeValue(forKey: key)
        }
        let removedSet = Set(removedKeys)
        accessOrder.removeAll { removedSet.contains($0) }
    }

    private mutating func touch(_ windowKey: String) {
        accessOrder.removeAll { $0 == windowKey }
        accessOrder.append(windowKey)
    }

    private mutating func evictIfNeeded() {
        while stacks.count > maxWindows, !accessOrder.isEmpty {
            let oldest = accessOrder.removeFirst()
            stacks.removeValue(forKey: oldest)
        }
    }
}
