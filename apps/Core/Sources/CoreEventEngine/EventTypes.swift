import CoreConfig
import CoreGraphics
import Foundation

public enum CoreEventConstants {
    public static let syntheticUserData: Int64 = 0x434F5245 // "CORE"
}

public struct KeyEvent: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case keyDown
        case keyUp
        case flagsChanged
    }

    public let kind: Kind
    public let keyCode: UInt16
    public var modifiers: ModifierFlags
    public let isAutoRepeat: Bool
    public let timestampNs: UInt64
    public let userData: Int64

    public init(
        kind: Kind,
        keyCode: UInt16,
        modifiers: ModifierFlags,
        isAutoRepeat: Bool,
        timestampNs: UInt64,
        userData: Int64
    ) {
        self.kind = kind
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.isAutoRepeat = isAutoRepeat
        self.timestampNs = timestampNs
        self.userData = userData
    }
}

public struct MouseEvent: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case leftMouseDown
        case leftMouseDragged
        case leftMouseUp
    }

    public let kind: Kind
    public let location: CGPoint
    public var modifiers: ModifierFlags
    public let userData: Int64

    public init(
        kind: Kind,
        location: CGPoint,
        modifiers: ModifierFlags,
        userData: Int64
    ) {
        self.kind = kind
        self.location = location
        self.modifiers = modifiers
        self.userData = userData
    }
}

public struct AuxiliaryMouseEvent: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case rightMouseDown
        case rightMouseDragged
        case rightMouseUp
        case otherMouseDown
        case otherMouseDragged
        case otherMouseUp
        case mouseMoved
        case scrollWheel

        public var isButtonDown: Bool {
            switch self {
            case .rightMouseDown, .otherMouseDown:
                return true
            default:
                return false
            }
        }
    }

    public let kind: Kind
    public let location: CGPoint
    public var modifiers: ModifierFlags
    public let userData: Int64

    public init(
        kind: Kind,
        location: CGPoint,
        modifiers: ModifierFlags,
        userData: Int64
    ) {
        self.kind = kind
        self.location = location
        self.modifiers = modifiers
        self.userData = userData
    }
}

public enum EventDisposition: Equatable, Sendable {
    case passThrough
    case consume
    case replaceModifiers(ModifierFlags)
}

public protocol HyperkeyEventFilter: AnyObject, Sendable {
    var isHyperHeld: Bool { get }
    func handleKeyEvent(_ event: KeyEvent) -> EventDisposition
    func observeMouseEvent(_ event: MouseEvent)
    func observeAuxiliaryMouseEvent(_ event: AuxiliaryMouseEvent)
    func resetTransientState()
    func reconcileModifiers(_ liveModifiers: ModifierFlags)
}

public extension HyperkeyEventFilter {
    func observeAuxiliaryMouseEvent(_ event: AuxiliaryMouseEvent) {}
    func resetTransientState() {}
    func reconcileModifiers(_ liveModifiers: ModifierFlags) {}
}

public protocol ModalKeyInterceptor: AnyObject, Sendable {
    func handleKeyEvent(_ event: KeyEvent) -> Bool
    func resetTransientState()
    func reconcileModifiers(_ liveModifiers: ModifierFlags)
}

public extension ModalKeyInterceptor {
    func resetTransientState() {}
    func reconcileModifiers(_ liveModifiers: ModifierFlags) {}
}

public protocol HotkeyHandler: AnyObject, Sendable {
    func handleKeyDown(_ event: KeyEvent) -> Bool
}

public protocol MouseDragObserver: AnyObject, Sendable {
    func observeMouseEvent(_ event: MouseEvent)
    func resetTransientState()
}

public extension MouseDragObserver {
    func resetTransientState() {}
}

public extension ModifierFlags {
    init(cgEventFlags flags: CGEventFlags) {
        var result: ModifierFlags = []
        if flags.contains(.maskControl)   { result.insert(.control) }
        if flags.contains(.maskAlternate) { result.insert(.option) }
        if flags.contains(.maskShift)     { result.insert(.shift) }
        if flags.contains(.maskCommand)   { result.insert(.command) }
        self = result
    }

    var cgEventFlags: CGEventFlags {
        var flags: CGEventFlags = []
        if contains(.control) { flags.insert(.maskControl) }
        if contains(.option)  { flags.insert(.maskAlternate) }
        if contains(.shift)   { flags.insert(.maskShift) }
        if contains(.command) { flags.insert(.maskCommand) }
        return flags
    }
}
