import Carbon.HIToolbox
import Foundation

public struct KeyboardLayoutSnapshot: Equatable, Sendable {
    public let inputSourceID: String
    public let localizedName: String
    public let symbolsByKeyCode: [UInt16: String]
    public let revision: Int

    public init(
        inputSourceID: String,
        localizedName: String,
        symbolsByKeyCode: [UInt16: String],
        revision: Int
    ) {
        self.inputSourceID = inputSourceID
        self.localizedName = localizedName
        self.symbolsByKeyCode = symbolsByKeyCode
        self.revision = revision
    }

    public static let fallback = KeyboardLayoutSnapshot(
        inputSourceID: "fallback",
        localizedName: "Default",
        symbolsByKeyCode: [:],
        revision: 0
    )
}

public final class KeyboardLayoutResolver: @unchecked Sendable {
    public static let shared = KeyboardLayoutResolver()

    private let lock = NSLock()
    private var _snapshot: KeyboardLayoutSnapshot = .fallback
    private var _hasLoaded = false
    private var _observer: NSObjectProtocol?
    private var _onChange: (@Sendable (KeyboardLayoutSnapshot) -> Void)?

    public init() {}

    deinit {
        stopObserving()
    }

    public var currentSnapshot: KeyboardLayoutSnapshot {
        let (cached, loaded) = lock.withLock { (_snapshot, _hasLoaded) }
        if !loaded && Thread.isMainThread {
            return MainActor.assumeIsolated {
                refreshOnMainThread()
            }
        }
        return cached
    }

    public var currentLayoutName: String {
        currentSnapshot.localizedName
    }

    public var currentRevision: Int {
        currentSnapshot.revision
    }

    public func startObserving(onChange: (@Sendable (KeyboardLayoutSnapshot) -> Void)? = nil) {
        stopObserving()

        lock.withLock {
            _onChange = onChange
        }

        let notificationName = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
        let observer = DistributedNotificationCenter.default().addObserver(
            forName: notificationName,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleInputSourceNotificationOnMainThread()
            }
        }

        lock.withLock {
            _observer = observer
        }

        if Thread.isMainThread {
            MainActor.assumeIsolated {
                let snapshot = refreshOnMainThread()
                let callback = lock.withLock { _onChange }
                callback?(snapshot)
            }
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                MainActor.assumeIsolated {
                    let snapshot = self.refreshOnMainThread()
                    let callback = self.lock.withLock { self._onChange }
                    callback?(snapshot)
                }
            }
        }
    }

    public func stopObserving() {
        let observer = lock.withLock { () -> NSObjectProtocol? in
            let existing = _observer
            _observer = nil
            _onChange = nil
            return existing
        }
        if let observer {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
    }

    @MainActor
    @discardableResult
    public func refreshOnMainThread() -> KeyboardLayoutSnapshot {
        guard let source = currentLayoutInputSource(),
              let layoutDataPtr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return lock.withLock {
                _hasLoaded = true
                return _snapshot
            }
        }

        let inputSourceID = stringProperty(kTISPropertyInputSourceID, from: source) ?? "unknown"
        let localizedName = stringProperty(kTISPropertyLocalizedName, from: source) ?? "Default"

        let cfData = Unmanaged<CFData>.fromOpaque(layoutDataPtr).takeUnretainedValue()
        guard let bytePtr = CFDataGetBytePtr(cfData) else {
            return lock.withLock {
                _hasLoaded = true
                return _snapshot
            }
        }

        let layoutPtr = UnsafeRawPointer(bytePtr).assumingMemoryBound(to: UCKeyboardLayout.self)
        let keyboardType = UInt32(LMGetKbdType())

        var symbols: [UInt16: String] = [:]
        symbols.reserveCapacity(64)

        for rawCode in UInt16(0)...UInt16(127) {
            if KeyShortcut.fixedDisplaySymbol(forKeyCode: rawCode) != nil || Self.modifierKeyCodes.contains(rawCode) {
                continue
            }

            var deadKeyState: UInt32 = 0
            var chars = [UniChar](repeating: 0, count: 8)
            var actualLength = 0

            let status = UCKeyTranslate(
                layoutPtr,
                rawCode,
                UInt16(kUCKeyActionDisplay),
                0,
                keyboardType,
                OptionBits(kUCKeyTranslateNoDeadKeysBit),
                &deadKeyState,
                chars.count,
                &actualLength,
                &chars
            )

            guard status == noErr, actualLength > 0 else { continue }
            let rawString = String(utf16CodeUnits: chars, count: actualLength)
            let trimmed = rawString.trimmingCharacters(in: .controlCharacters.union(.whitespacesAndNewlines))
            guard !trimmed.isEmpty else { continue }
            if trimmed.unicodeScalars.contains(where: { $0.value >= 0xF700 && $0.value <= 0xF8FF }) {
                continue
            }

            symbols[rawCode] = trimmed.localizedUppercase
        }

        return lock.withLock {
            if _hasLoaded,
               _snapshot.inputSourceID == inputSourceID,
               _snapshot.localizedName == localizedName,
               _snapshot.symbolsByKeyCode == symbols {
                return _snapshot
            }

            let nextRevision = _snapshot.revision + 1
            let updated = KeyboardLayoutSnapshot(
                inputSourceID: inputSourceID,
                localizedName: localizedName,
                symbolsByKeyCode: symbols,
                revision: nextRevision
            )
            _snapshot = updated
            _hasLoaded = true
            return updated
        }
    }

    public func displaySymbol(forKeyCode keyCode: UInt16, snapshot: KeyboardLayoutSnapshot? = nil) -> String? {
        if let fixed = KeyShortcut.fixedDisplaySymbol(forKeyCode: keyCode) {
            return fixed
        }
        let active = snapshot ?? currentSnapshot
        return active.symbolsByKeyCode[keyCode]
    }

    // MARK: - Private Helpers

    private static let modifierKeyCodes: Set<UInt16> = [
        54, 55, 56, 57, 58, 59, 60, 61, 62, 63, 114
    ]

    @MainActor
    private func handleInputSourceNotificationOnMainThread() {
        let previous = lock.withLock { _snapshot }
        let updated = refreshOnMainThread()
        guard updated.inputSourceID != previous.inputSourceID ||
              updated.symbolsByKeyCode != previous.symbolsByKeyCode else {
            return
        }
        let callback = lock.withLock { _onChange }
        callback?(updated)
    }

    @MainActor
    private func currentLayoutInputSource() -> TISInputSource? {
        if let current = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
           TISGetInputSourceProperty(current, kTISPropertyUnicodeKeyLayoutData) != nil {
            return current
        }
        return TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue()
    }

    @MainActor
    private func stringProperty(_ key: CFString, from source: TISInputSource) -> String? {
        guard let rawPtr = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(rawPtr).takeUnretainedValue() as String
    }
}
