import Foundation
import os

private let configLogger = Logger(subsystem: "com.dotfiles.core", category: "CoreConfig")

public struct ShortcutConflict: Equatable, Sendable {
    public let shortcut: KeyShortcut
    public let owners: [String]

    public init(shortcut: KeyShortcut, owners: [String]) {
        self.shortcut = shortcut
        self.owners = owners
    }
}

public enum CoreDefaultsKeys {
    public static let disabledMacOSShortcutsKey = "com.dotfiles.core.disabledMacOSShortcuts"
}

public final class ConfigStore: @unchecked Sendable {
    public let fileURL: URL

    private let lock = NSLock()
    private var _configuration: CoreConfiguration = .default
    private var _lastLoadError: String?
    private var watchSource: DispatchSourceFileSystemObject?
    private var debounceWorkItem: DispatchWorkItem?
    private var pendingRearm = false
    private let watchQueue = DispatchQueue(label: "com.dotfiles.core.config.watch", qos: .utility)
    private var onChangeCallback: (@Sendable (CoreConfiguration) -> Void)?
    private var ignoreWatchUntil: Date = .distantPast

    public var configuration: CoreConfiguration {
        lock.withLock { _configuration }
    }

    public var lastLoadError: String? {
        lock.withLock { _lastLoadError }
    }

    public convenience init() {
        self.init(fileURL: ConfigStore.defaultConfigURL())
    }

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    deinit {
        cancelWatchLocked()
    }

    public static func defaultConfigURL(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        configBaseDirectory(environment: environment, homeDirectory: homeDirectory)
            .appendingPathComponent("core", isDirectory: true)
            .appendingPathComponent("config.json", isDirectory: false)
    }

    private static func configBaseDirectory(
        environment: [String: String],
        homeDirectory: URL
    ) -> URL {
        if let raw = environment["XDG_CONFIG_HOME"] {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty {
                return URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath, isDirectory: true)
            }
        }
        return homeDirectory
            .appendingPathComponent(".config", isDirectory: true)
    }

    @discardableResult
    public func load() -> CoreConfiguration {
        let fm = FileManager.default

        if !fm.fileExists(atPath: fileURL.path) {
            let defaults = CoreConfiguration.default
            do {
                try save(defaults)
                lock.withLock {
                    _configuration = defaults
                    _lastLoadError = nil
                }
            } catch {
                configLogger.error("Failed to create default config at \(self.fileURL.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
                lock.withLock {
                    _configuration = defaults
                    _lastLoadError = "Couldn’t create \(fileURL.lastPathComponent): \(error.localizedDescription)"
                }
            }
            return defaults
        }

        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            let decoded = try decoder.decode(CoreConfiguration.self, from: data)
            lock.withLock {
                _configuration = decoded
                _lastLoadError = nil
            }
            return decoded
        } catch {
            configLogger.error("Failed to decode config at \(self.fileURL.path, privacy: .public); retaining last good config: \(error.localizedDescription, privacy: .public)")
            let lastGood = lock.withLock { () -> CoreConfiguration in
                _lastLoadError = "Couldn’t read \(fileURL.lastPathComponent): \(error.localizedDescription)"
                return _configuration
            }
            return lastGood
        }
    }

    public func save(_ config: CoreConfiguration) throws {
        let fm = FileManager.default
        let dir = fileURL.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(config)

        let tempURL = dir.appendingPathComponent(".config.json.tmp.\(UUID().uuidString)")
        try data.write(to: tempURL, options: .atomic)

        lock.withLock {
            ignoreWatchUntil = Date().addingTimeInterval(0.35)
        }

        if fm.fileExists(atPath: fileURL.path) {
            _ = try fm.replaceItemAt(fileURL, withItemAt: tempURL)
        } else {
            try fm.moveItem(at: tempURL, to: fileURL)
        }

        lock.withLock {
            _configuration = config
            _lastLoadError = nil
        }

        // Re-arm watcher since replaceItemAt swaps inode
        if lock.withLock({ onChangeCallback != nil }) {
            armWatcher(retryAttempt: 0)
        }
    }

    @discardableResult
    public func backupCurrentFile() -> URL? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else {
            return nil
        }

        let dir = fileURL.deletingLastPathComponent()
        let backupURL = dir.appendingPathComponent("config.json.bak", isDirectory: false)
        let tempURL = dir.appendingPathComponent(".config.json.bak.tmp.\(UUID().uuidString)", isDirectory: false)

        do {
            try fm.copyItem(at: fileURL, to: tempURL)
            if fm.fileExists(atPath: backupURL.path) {
                _ = try fm.replaceItemAt(backupURL, withItemAt: tempURL)
            } else {
                try fm.moveItem(at: tempURL, to: backupURL)
            }
            return backupURL
        } catch {
            try? fm.removeItem(at: tempURL)
            configLogger.error("Failed to back up config file: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    public func startWatching(onChange: @escaping @Sendable (CoreConfiguration) -> Void) {
        stopWatching()
        lock.withLock {
            onChangeCallback = onChange
            pendingRearm = false
        }
        armWatcher(retryAttempt: 0)
    }

    public func stopWatching() {
        lock.withLock {
            onChangeCallback = nil
        }
        cancelWatchLocked()
    }

    private func cancelWatchLocked() {
        let (source, workItem) = lock.withLock { () -> (DispatchSourceFileSystemObject?, DispatchWorkItem?) in
            let s = watchSource
            let w = debounceWorkItem
            watchSource = nil
            debounceWorkItem = nil
            pendingRearm = false
            return (s, w)
        }
        workItem?.cancel()
        source?.cancel()
    }

    private func armWatcher(retryAttempt: Int) {
        watchQueue.async { [weak self] in
            guard let self else { return }
            guard self.lock.withLock({ self.onChangeCallback != nil }) else { return }

            let oldSource = self.lock.withLock { () -> DispatchSourceFileSystemObject? in
                let s = self.watchSource
                self.watchSource = nil
                return s
            }
            oldSource?.cancel()

            let fd = open(self.fileURL.path, O_EVTONLY)
            if fd < 0 {
                if retryAttempt < 6 {
                    self.watchQueue.asyncAfter(deadline: .now() + .milliseconds(80)) { [weak self] in
                        self?.armWatcher(retryAttempt: retryAttempt + 1)
                    }
                } else {
                    configLogger.warning("Config watcher could not open \(self.fileURL.path, privacy: .public) after retries")
                }
                return
            }

            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .rename, .delete, .attrib],
                queue: self.watchQueue
            )

            source.setEventHandler { [weak self] in
                guard let self else { return }
                let flags = source.data
                let needsRearm = flags.contains(.rename) || flags.contains(.delete)
                self.scheduleReload(rearm: needsRearm)
            }

            source.setCancelHandler {
                close(fd)
            }

            self.lock.withLock {
                self.watchSource = source
            }
            source.resume()
        }
    }

    private func scheduleReload(rearm: Bool) {
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let shouldRearm = self.lock.withLock { () -> Bool in
                let r = self.pendingRearm
                self.pendingRearm = false
                return r
            }
            if shouldRearm {
                self.armWatcher(retryAttempt: 0)
            }
            let shouldIgnore = self.lock.withLock { Date() < self.ignoreWatchUntil }
            if shouldIgnore { return }

            let updated = self.load()
            let callback = self.lock.withLock { self.onChangeCallback }
            callback?(updated)
        }

        let previous = lock.withLock { () -> DispatchWorkItem? in
            if rearm {
                pendingRearm = true
            }
            let prev = debounceWorkItem
            debounceWorkItem = item
            return prev
        }
        previous?.cancel()
        watchQueue.asyncAfter(deadline: .now() + .milliseconds(150), execute: item)
    }

    public static func detectConflicts(in config: CoreConfiguration) -> [ShortcutConflict] {
        var ownersByShortcut: [KeyShortcut: [String]] = [:]

        for (action, shortcut) in config.windows.shortcuts {
            ownersByShortcut[shortcut, default: []].append("Window: \(action.displayName)")
        }

        for binding in config.launcher.bindings {
            guard let shortcut = binding.shortcut else { continue }
            ownersByShortcut[shortcut, default: []].append("Launcher: \(binding.appName)")
        }

        if config.switcher.enabled {
            ownersByShortcut[KeyShortcut(keyCode: 48, modifiers: [.command]), default: []].append("Window Switcher")
            ownersByShortcut[KeyShortcut(keyCode: 48, modifiers: [.command, .shift]), default: []].append("Window Switcher")
        }

        return ownersByShortcut
            .filter { $0.value.count > 1 }
            .map { ShortcutConflict(shortcut: $0.key, owners: $0.value.sorted()) }
            .sorted { $0.shortcut.configString < $1.shortcut.configString }
    }
}
