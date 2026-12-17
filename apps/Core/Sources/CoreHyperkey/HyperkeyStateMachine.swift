import CoreConfig
import CoreEventEngine
import Foundation

public struct HyperkeyOutput: Equatable, Sendable {
    public let disposition: EventDisposition
    public let quickTapToEmit: QuickTapAction?

    public init(disposition: EventDisposition, quickTapToEmit: QuickTapAction?) {
        self.disposition = disposition
        self.quickTapToEmit = quickTapToEmit
    }
}

public final class HyperkeyStateMachine: @unchecked Sendable {
    private let lock = NSLock()
    private var config: HyperkeyConfig
    private var hyperHeld = false
    private var pressTimestampNs: UInt64 = 0
    private var usedWithOtherInput = false

    public var isHyperHeld: Bool {
        lock.withLock { hyperHeld }
    }

    public init(config: HyperkeyConfig) {
        self.config = config
    }

    public func reset() {
        lock.withLock {
            self.hyperHeld = false
            self.usedWithOtherInput = false
            self.pressTimestampNs = 0
        }
    }

    public func updateConfig(_ newConfig: HyperkeyConfig) {
        lock.withLock {
            self.config = newConfig
            if !newConfig.enabled {
                self.hyperHeld = false
                self.usedWithOtherInput = false
                self.pressTimestampNs = 0
            }
        }
    }

    public func processKeyEvent(_ event: KeyEvent) -> HyperkeyOutput {
        lock.lock()
        defer { lock.unlock() }

        guard config.enabled else {
            return HyperkeyOutput(disposition: .passThrough, quickTapToEmit: nil)
        }

        if event.keyCode == HIDKeyMappingDiff.f18KeyCode {
            switch event.kind {
            case .keyDown:
                if !hyperHeld {
                    hyperHeld = true
                    pressTimestampNs = event.timestampNs
                    usedWithOtherInput = false
                }
                return HyperkeyOutput(disposition: .consume, quickTapToEmit: nil)

            case .keyUp:
                let wasHeld = hyperHeld
                let wasUsed = usedWithOtherInput
                let elapsedNs = event.timestampNs >= pressTimestampNs ? (event.timestampNs - pressTimestampNs) : 0
                let thresholdNs = UInt64(max(0, config.quickTapThresholdMs)) * 1_000_000

                hyperHeld = false
                usedWithOtherInput = false
                pressTimestampNs = 0

                if wasHeld && !wasUsed && elapsedNs <= thresholdNs && config.quickTapAction != .none {
                    return HyperkeyOutput(disposition: .consume, quickTapToEmit: config.quickTapAction)
                }
                return HyperkeyOutput(disposition: .consume, quickTapToEmit: nil)

            case .flagsChanged:
                return HyperkeyOutput(disposition: .passThrough, quickTapToEmit: nil)
            }
        }

        if hyperHeld {
            if event.kind == .keyDown {
                usedWithOtherInput = true
            }
            let injected = event.modifiers.union(.hyper)
            return HyperkeyOutput(disposition: .replaceModifiers(injected), quickTapToEmit: nil)
        }

        return HyperkeyOutput(disposition: .passThrough, quickTapToEmit: nil)
    }

    public func observeMouseEvent(_ event: MouseEvent) {
        lock.withLock {
            if hyperHeld && event.kind == .leftMouseDown {
                usedWithOtherInput = true
            }
        }
    }

    public func observeAuxiliaryMouseEvent(_ event: AuxiliaryMouseEvent) {
        lock.withLock {
            if hyperHeld && event.kind.isButtonDown {
                usedWithOtherInput = true
            }
        }
    }
}
