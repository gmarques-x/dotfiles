import CoreFoundation
import Darwin
import Foundation
import IOKit.hid
import os

public struct HIDKeyMappingEntry: Equatable, Codable, Sendable {
    public let src: UInt64
    public let dst: UInt64

    public init(src: UInt64, dst: UInt64) {
        self.src = src
        self.dst = dst
    }
}

public struct DeviceKeyMappingSnapshot: Equatable, Codable, Sendable {
    public let registryID: UInt64
    public let mappings: [HIDKeyMappingEntry]

    public init(registryID: UInt64, mappings: [HIDKeyMappingEntry]) {
        self.registryID = registryID
        self.mappings = mappings
    }
}

public protocol HIDKeyMappingBackend: Sendable {
    func enableCapsLockRemap() -> [DeviceKeyMappingSnapshot]?
    func restoreMappings(_ snapshots: [DeviceKeyMappingSnapshot])
    func reapplyCapsLockRemap(existingSnapshots: [DeviceKeyMappingSnapshot]) -> [DeviceKeyMappingSnapshot]?
    func clearCapsLockState()
    func startKeyboardMonitoring(onChange: @escaping @Sendable () -> Void)
    func stopKeyboardMonitoring()
}

public extension HIDKeyMappingBackend {
    func reapplyCapsLockRemap(existingSnapshots: [DeviceKeyMappingSnapshot]) -> [DeviceKeyMappingSnapshot]? {
        guard let fresh = enableCapsLockRemap() else { return nil }
        var merged = Dictionary(existingSnapshots.map { ($0.registryID, $0.mappings) }, uniquingKeysWith: { first, _ in first })
        for snap in fresh where merged[snap.registryID] == nil {
            merged[snap.registryID] = snap.mappings
        }
        return merged.keys.sorted().map { DeviceKeyMappingSnapshot(registryID: $0, mappings: merged[$0] ?? []) }
    }

    func clearCapsLockState() {}
    func startKeyboardMonitoring(onChange: @escaping @Sendable () -> Void) {}
    func stopKeyboardMonitoring() {}
}

public enum HIDKeyMappingDiff {
    public static let capsLockUsage: UInt64 = 0x700000039
    public static let f18Usage: UInt64 = 0x70000006D
    public static let f18KeyCode: UInt16 = 79

    public static func addingCapsLockToF18(to existing: [HIDKeyMappingEntry]) -> [HIDKeyMappingEntry] {
        var filtered = existing.filter { $0.src != capsLockUsage }
        filtered.append(HIDKeyMappingEntry(src: capsLockUsage, dst: f18Usage))
        return filtered
    }

    public static func removingCapsLockToF18(from existing: [HIDKeyMappingEntry]) -> [HIDKeyMappingEntry] {
        existing.filter { !($0.src == capsLockUsage && $0.dst == f18Usage) }
    }
}

private enum IOHIDSystemAPI {
    typealias CreateSimpleClientFn = @convention(c) (CFAllocator?) -> Unmanaged<CFTypeRef>?
    typealias CreateFullClientFn = @convention(c) (CFAllocator?) -> Unmanaged<CFTypeRef>?
    typealias CopyServicesFn = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
    typealias ConformsToFn = @convention(c) (CFTypeRef, UInt32, UInt32) -> DarwinBoolean
    typealias GetRegistryIDFn = @convention(c) (CFTypeRef) -> Unmanaged<CFTypeRef>?
    typealias CopyPropertyFn = @convention(c) (CFTypeRef, CFString) -> Unmanaged<CFTypeRef>?
    typealias SetPropertyFn = @convention(c) (CFTypeRef, CFString, CFTypeRef) -> DarwinBoolean
    typealias SetMatchingFn = @convention(c) (CFTypeRef, CFDictionary?) -> Void
    typealias DeviceMatchingCallbackFn = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, CFTypeRef) -> Void
    typealias RegisterDeviceMatchingFn = @convention(c) (CFTypeRef, DeviceMatchingCallbackFn?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Void
    typealias SetDispatchQueueFn = @convention(c) (CFTypeRef, DispatchQueue) -> Void
    typealias SetCancelHandlerFn = @convention(c) (CFTypeRef, @escaping @convention(block) () -> Void) -> Void
    typealias ActivateCancelFn = @convention(c) (CFTypeRef) -> Void

    nonisolated(unsafe) static let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY)

    static func loadSymbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let handle, let sym = dlsym(handle, name) else { return nil }
        return unsafeBitCast(sym, to: type)
    }

    // Prefer public IOHIDEventSystemClientCreateSimpleClient; fall back to IOHIDEventSystemClientCreate if unavailable.
    static let createClient: CreateSimpleClientFn? =
        loadSymbol("IOHIDEventSystemClientCreateSimpleClient", as: CreateSimpleClientFn.self)
        ?? loadSymbol("IOHIDEventSystemClientCreate", as: CreateSimpleClientFn.self)
    static let createFullClient: CreateFullClientFn? = loadSymbol("IOHIDEventSystemClientCreate", as: CreateFullClientFn.self)
    static let copyServices: CopyServicesFn? = loadSymbol("IOHIDEventSystemClientCopyServices", as: CopyServicesFn.self)
    static let conformsTo: ConformsToFn? = loadSymbol("IOHIDServiceClientConformsTo", as: ConformsToFn.self)
    static let getRegistryID: GetRegistryIDFn? = loadSymbol("IOHIDServiceClientGetRegistryID", as: GetRegistryIDFn.self)
    static let copyProperty: CopyPropertyFn? = loadSymbol("IOHIDServiceClientCopyProperty", as: CopyPropertyFn.self)
    static let setProperty: SetPropertyFn? = loadSymbol("IOHIDServiceClientSetProperty", as: SetPropertyFn.self)
    static let setMatching: SetMatchingFn? = loadSymbol("IOHIDEventSystemClientSetMatching", as: SetMatchingFn.self)
    static let registerDeviceMatching: RegisterDeviceMatchingFn? = loadSymbol("IOHIDEventSystemClientRegisterDeviceMatchingCallback", as: RegisterDeviceMatchingFn.self)
    static let setDispatchQueue: SetDispatchQueueFn? = loadSymbol("IOHIDEventSystemClientSetDispatchQueue", as: SetDispatchQueueFn.self)
    static let setCancelHandler: SetCancelHandlerFn? = loadSymbol("IOHIDEventSystemClientSetCancelHandler", as: SetCancelHandlerFn.self)
    static let activate: ActivateCancelFn? = loadSymbol("IOHIDEventSystemClientActivate", as: ActivateCancelFn.self)
    static let cancel: ActivateCancelFn? = loadSymbol("IOHIDEventSystemClientCancel", as: ActivateCancelFn.self)
}

private final class HIDHotPlugBox: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private let onChange: @Sendable () -> Void

    init(onChange: @escaping @Sendable () -> Void) {
        self.onChange = onChange
    }

    func cancel() {
        lock.withLock { cancelled = true }
    }

    func fire() {
        let active = lock.withLock { !cancelled }
        guard active else { return }
        onChange()
    }
}

public final class HIDKeyMapper: HIDKeyMappingBackend, @unchecked Sendable {
    private static let logger = Logger(subsystem: "com.dotfiles.core", category: "CoreHyperkey")
    private static let mappingKey = "UserKeyMapping"
    private static let srcKey = "HIDKeyboardModifierMappingSrc"
    private static let dstKey = "HIDKeyboardModifierMappingDst"

    private let monitorLock = NSLock()
    private let monitorQueue = DispatchQueue(label: "com.dotfiles.core.hyperkey.hotplug")
    private var monitorClient: CFTypeRef?
    private var monitorBox: HIDHotPlugBox?

    public init() {}

    deinit {
        stopKeyboardMonitoring()
    }

    private func keyboardServices(client: CFTypeRef) -> [(service: AnyObject, registryID: UInt64)] {
        guard let copyServices = IOHIDSystemAPI.copyServices,
              let services = copyServices(client)?.takeRetainedValue() as? [AnyObject] else {
            return []
        }

        let conformsTo = IOHIDSystemAPI.conformsTo
        let getRegID = IOHIDSystemAPI.getRegistryID

        var result: [(AnyObject, UInt64)] = []
        for service in services {
            if let conformsTo {
                let isKeyboard = conformsTo(service, UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_Keyboard)).boolValue
                if !isKeyboard { continue }
            }
            let regID: UInt64
            if let getRegID, let num = getRegID(service)?.takeUnretainedValue() as? NSNumber {
                regID = num.uint64Value
            } else {
                regID = stableFallbackRegistryID(for: service)
            }
            result.append((service, regID))
        }
        return result
    }

    private static let fallbackIdentityPropertyKeys = [
        "VendorID",
        "ProductID",
        "LocationID",
        "SerialNumber",
        "Transport",
        "Product"
    ]

    private func stableFallbackRegistryID(for service: AnyObject) -> UInt64 {
        var props: [String: String] = [:]
        if let copyProp = IOHIDSystemAPI.copyProperty {
            for key in Self.fallbackIdentityPropertyKeys {
                if let value = copyProp(service, key as CFString)?.takeRetainedValue() {
                    props[key] = String(describing: value)
                }
            }
        }
        return Self.stableFallbackRegistryID(properties: props)
    }

    /// Computes a deterministic cross-process fallback ID from stable HID device properties (FNV-1a 64-bit, high bit set).
    internal static func stableFallbackRegistryID(properties: [String: String]) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        let prime: UInt64 = 0x0000_0100_0000_01b3
        for key in fallbackIdentityPropertyKeys {
            guard let val = properties[key], !val.isEmpty else { continue }
            for byte in key.utf8 {
                hash ^= UInt64(byte)
                hash = hash &* prime
            }
            hash ^= UInt64(0x3D) // '='
            hash = hash &* prime
            for byte in val.utf8 {
                hash ^= UInt64(byte)
                hash = hash &* prime
            }
            hash ^= UInt64(0x0A) // '\n'
            hash = hash &* prime
        }
        // Tag with MSB so synthetic fallback IDs cannot collide with kernel IORegistryEntryIDs.
        return hash | 0x8000_0000_0000_0000
    }

    private func readMappings(from service: AnyObject) -> [HIDKeyMappingEntry] {
        guard let copyProp = IOHIDSystemAPI.copyProperty,
              let prop = copyProp(service, Self.mappingKey as CFString)?.takeRetainedValue() as? [[String: Any]] else {
            return []
        }
        return prop.compactMap { dict in
            guard let srcNum = dict[Self.srcKey] as? NSNumber,
                  let dstNum = dict[Self.dstKey] as? NSNumber else {
                return nil
            }
            return HIDKeyMappingEntry(src: srcNum.uint64Value, dst: dstNum.uint64Value)
        }
    }

    private func writeMappings(_ mappings: [HIDKeyMappingEntry], to service: AnyObject) -> Bool {
        guard let setProp = IOHIDSystemAPI.setProperty else { return false }
        let payload: [[String: NSNumber]] = mappings.map {
            [
                Self.srcKey: NSNumber(value: $0.src),
                Self.dstKey: NSNumber(value: $0.dst)
            ]
        }
        return setProp(service, Self.mappingKey as CFString, payload as CFArray).boolValue
    }

    public func enableCapsLockRemap() -> [DeviceKeyMappingSnapshot]? {
        guard let create = IOHIDSystemAPI.createClient,
              let client = create(kCFAllocatorDefault)?.takeRetainedValue() else {
            return nil
        }

        let keyboards = keyboardServices(client: client)
        guard !keyboards.isEmpty else { return nil }

        var snapshots: [DeviceKeyMappingSnapshot] = []
        var anyApplied = false

        for (service, regID) in keyboards {
            let prior = HIDKeyMappingDiff.removingCapsLockToF18(from: readMappings(from: service))
            let updated = HIDKeyMappingDiff.addingCapsLockToF18(to: prior)
            if writeMappings(updated, to: service) {
                snapshots.append(DeviceKeyMappingSnapshot(registryID: regID, mappings: prior))
                anyApplied = true
            }
        }
        return anyApplied ? snapshots : nil
    }

    public func reapplyCapsLockRemap(existingSnapshots: [DeviceKeyMappingSnapshot]) -> [DeviceKeyMappingSnapshot]? {
        guard let create = IOHIDSystemAPI.createClient,
              let client = create(kCFAllocatorDefault)?.takeRetainedValue() else {
            return nil
        }

        let keyboards = keyboardServices(client: client)
        guard !keyboards.isEmpty else { return nil }

        var merged = Dictionary(existingSnapshots.map { ($0.registryID, $0.mappings) }, uniquingKeysWith: { first, _ in first })
        var anyActive = false

        for (service, regID) in keyboards {
            let current = readMappings(from: service)
            let prior = merged[regID] ?? HIDKeyMappingDiff.removingCapsLockToF18(from: current)
            let updated = HIDKeyMappingDiff.addingCapsLockToF18(to: prior)

            if current == updated {
                merged[regID] = prior
                anyActive = true
            } else if writeMappings(updated, to: service) {
                merged[regID] = prior
                anyActive = true
            }
        }

        guard anyActive else { return nil }
        return merged.keys.sorted().map { DeviceKeyMappingSnapshot(registryID: $0, mappings: merged[$0] ?? []) }
    }

    public func startKeyboardMonitoring(onChange: @escaping @Sendable () -> Void) {
        stopKeyboardMonitoring()

        guard let createFull = IOHIDSystemAPI.createFullClient,
              let setMatching = IOHIDSystemAPI.setMatching,
              let registerMatching = IOHIDSystemAPI.registerDeviceMatching,
              let setQueue = IOHIDSystemAPI.setDispatchQueue,
              let setCancel = IOHIDSystemAPI.setCancelHandler,
              let activate = IOHIDSystemAPI.activate,
              IOHIDSystemAPI.cancel != nil else {
            Self.logger.warning("IOHIDEventSystemClient hot-plug symbols unavailable; keyboard hot-plug monitoring disabled")
            return
        }

        guard let client = createFull(kCFAllocatorDefault)?.takeRetainedValue() else {
            Self.logger.warning("Failed to create IOHIDEventSystemClient for keyboard hot-plug monitoring")
            return
        }

        let box = HIDHotPlugBox(onChange: onChange)
        let rawBox = Unmanaged.passRetained(box).toOpaque()
        let matching: CFDictionary = [
            "PrimaryUsagePage": Int(kHIDPage_GenericDesktop),
            "PrimaryUsage": Int(kHIDUsage_GD_Keyboard)
        ] as CFDictionary

        setMatching(client, matching)
        let callback: IOHIDSystemAPI.DeviceMatchingCallbackFn = { _, refcon, _ in
            guard let refcon else { return }
            let box = Unmanaged<HIDHotPlugBox>.fromOpaque(refcon).takeUnretainedValue()
            box.fire()
        }
        registerMatching(client, callback, nil, rawBox)
        setQueue(client, monitorQueue)
        let cancelHandler: @convention(block) () -> Void = {
            Unmanaged<HIDHotPlugBox>.fromOpaque(rawBox).release()
        }
        setCancel(client, cancelHandler)
        activate(client)

        // Prime initial service enumeration so subsequent hot-plug callbacks fire.
        if let copyServices = IOHIDSystemAPI.copyServices {
            _ = copyServices(client)?.takeRetainedValue()
        }

        monitorLock.withLock {
            monitorClient = client
            monitorBox = box
        }
        Self.logger.info("Started IOHIDEventSystemClient keyboard hot-plug monitoring")
    }

    public func stopKeyboardMonitoring() {
        let (client, box) = monitorLock.withLock { () -> (CFTypeRef?, HIDHotPlugBox?) in
            let currentClient = monitorClient
            let currentBox = monitorBox
            monitorClient = nil
            monitorBox = nil
            return (currentClient, currentBox)
        }

        box?.cancel()
        if let client, let cancel = IOHIDSystemAPI.cancel {
            cancel(client)
        }
    }

    public func restoreMappings(_ snapshots: [DeviceKeyMappingSnapshot]) {
        guard let create = IOHIDSystemAPI.createClient,
              let client = create(kCFAllocatorDefault)?.takeRetainedValue() else {
            return
        }

        let byID = Dictionary(snapshots.map { ($0.registryID, $0.mappings) }, uniquingKeysWith: { first, _ in first })
        let keyboards = keyboardServices(client: client)

        for (service, regID) in keyboards {
            if let original = byID[regID] {
                _ = writeMappings(original, to: service)
            } else {
                // Clean up CapsLock -> F18 on any hot-plugged keyboard as well
                let cleaned = HIDKeyMappingDiff.removingCapsLockToF18(from: readMappings(from: service))
                _ = writeMappings(cleaned, to: service)
            }
        }
    }

    public func clearCapsLockState() {
        Self.setCapsLockState(false)
    }

    public static func setCapsLockState(_ enabled: Bool) {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(kIOHIDSystemClass))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }

        var connect: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &connect) == KERN_SUCCESS else {
            return
        }
        defer { IOServiceClose(connect) }

        let status = IOHIDSetModifierLockState(connect, Int32(kIOHIDCapsLockState), enabled)
        if status != KERN_SUCCESS {
            Self.logger.warning("IOHIDSetModifierLockState(\(enabled)) failed with status \(status)")
        }
    }

    public static func toggleCapsLockState() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(kIOHIDSystemClass))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }

        var connect: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &connect) == KERN_SUCCESS else {
            return
        }
        defer { IOServiceClose(connect) }

        var state = false
        guard IOHIDGetModifierLockState(connect, Int32(kIOHIDCapsLockState), &state) == KERN_SUCCESS else {
            return
        }
        _ = IOHIDSetModifierLockState(connect, Int32(kIOHIDCapsLockState), !state)
    }
}
