import Darwin
import Foundation
import os

public protocol HIDSnapshotStoring: Sendable {
    func load() -> [DeviceKeyMappingSnapshot]?
    func save(_ snapshots: [DeviceKeyMappingSnapshot]) throws
    func clear()
}

public final class FileHIDSnapshotStore: HIDSnapshotStoring, @unchecked Sendable {
    private static let logger = Logger(subsystem: "com.dotfiles.core", category: "CoreHyperkey")

    public static var defaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base
            .appendingPathComponent("Core", isDirectory: true)
            .appendingPathComponent("hid-snapshot.json", isDirectory: false)
    }

    public let url: URL
    private let lock = NSLock()

    public init(url: URL = FileHIDSnapshotStore.defaultURL) {
        self.url = url
    }

    public func load() -> [DeviceKeyMappingSnapshot]? {
        lock.withLock {
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            do {
                let data = try Data(contentsOf: url)
                return try JSONDecoder().decode([DeviceKeyMappingSnapshot].self, from: data)
            } catch {
                Self.logger.error("Failed to read persisted HID snapshot at \(self.url.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
                return nil
            }
        }
    }

    public func save(_ snapshots: [DeviceKeyMappingSnapshot]) throws {
        try lock.withLock {
            let dir = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(snapshots)
            try data.write(to: url, options: .atomic)
        }
    }

    public func clear() {
        lock.withLock {
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            try? FileManager.default.removeItem(at: url)
        }
    }
}

public protocol HIDGuardProcessHandle: AnyObject, Sendable {
    var isRunning: Bool { get }
    func updateSnapshots(_ snapshots: [DeviceKeyMappingSnapshot])
    func shutdownCleanly()
}

public protocol HIDGuardLaunching: Sendable {
    func canLaunch(executableURL: URL) -> Bool
    func launch(
        executableURL: URL,
        originalSnapshots: [DeviceKeyMappingSnapshot],
        onUnexpectedExit: @escaping @Sendable () -> Void
    ) -> (any HIDGuardProcessHandle)?
}

internal final class SpawnedHIDGuardProcessHandle: HIDGuardProcessHandle, @unchecked Sendable {
    private static let logger = Logger(subsystem: "com.dotfiles.core", category: "CoreHyperkey")
    private static let monitorQueue = DispatchQueue(label: "com.dotfiles.core.hyperkey.guard-monitor")

    internal let pid: pid_t
    private let lock = NSLock()
    private let ioLock = NSLock()
    private let reapLock = NSLock()
    private var writeFD: Int32
    private var cleanShutdownInitiated = false
    private var exited = false
    private var reaped = false
    private var exitSource: (any DispatchSourceProcess)?

    var isRunning: Bool {
        lock.withLock { !exited }
    }

    init(pid: pid_t, writeFD: Int32, onUnexpectedExit: @escaping @Sendable () -> Void) {
        self.pid = pid
        self.writeFD = writeFD

        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: Self.monitorQueue)
        source.setEventHandler { [weak self] in
            self?.handleProcessExit(onUnexpectedExit: onUnexpectedExit)
        }
        self.exitSource = source
        source.resume()
    }

    deinit {
        let source = lock.withLock { () -> (any DispatchSourceProcess)? in
            let s = exitSource
            exitSource = nil
            return s
        }
        source?.cancel()
        ioLock.withLock {
            if writeFD >= 0 {
                Darwin.close(writeFD)
                writeFD = -1
            }
        }
    }

    private func handleProcessExit(onUnexpectedExit: @escaping @Sendable () -> Void) {
        reap(blocking: false)
        let shouldNotify = lock.withLock { () -> Bool in
            exited = true
            exitSource?.cancel()
            exitSource = nil
            return !cleanShutdownInitiated
        }
        ioLock.withLock {
            if writeFD >= 0 {
                Darwin.close(writeFD)
                writeFD = -1
            }
        }
        if shouldNotify {
            onUnexpectedExit()
        }
    }

    func updateSnapshots(_ snapshots: [DeviceKeyMappingSnapshot]) {
        guard let data = try? JSONEncoder().encode(snapshots),
              let json = String(data: data, encoding: .utf8) else {
            return
        }
        let payload = Data("SNAPSHOT \(json)\n".utf8)
        let wrote: Bool = ioLock.withLock {
            let canWrite = lock.withLock { !cleanShutdownInitiated && !exited }
            guard canWrite, writeFD >= 0 else { return true }
            return Self.writeAll(payload, to: writeFD)
        }
        if !wrote {
            Self.logger.warning("Failed to push updated HID snapshot to CoreHIDGuard (pid \(self.pid))")
        }
    }

    func shutdownCleanly() {
        let (alreadyShuttingDown, source) = lock.withLock { () -> (Bool, (any DispatchSourceProcess)?) in
            if cleanShutdownInitiated { return (true, nil) }
            cleanShutdownInitiated = true
            let currentSource = exitSource
            exitSource = nil
            return (false, currentSource)
        }
        guard !alreadyShuttingDown else { return }

        source?.cancel()

        ioLock.withLock {
            if writeFD >= 0 {
                _ = Self.writeAll(Data("CLEAN\n".utf8), to: writeFD)
                Darwin.close(writeFD)
                writeFD = -1
            }
        }

        reap(blocking: true)
        lock.withLock {
            exited = true
        }
    }

    private func reap(blocking: Bool) {
        reapLock.withLock {
            guard !reaped else { return }
            var status: Int32 = 0
            let options: Int32 = blocking ? 0 : WNOHANG
            while true {
                let res = waitpid(pid, &status, options)
                if res == pid {
                    reaped = true
                    break
                }
                if res == 0 {
                    // Non-blocking poll and child has not exited yet.
                    break
                }
                if errno == EINTR {
                    continue
                }
                // ECHILD or already reaped.
                reaped = true
                break
            }
        }
    }

    private static func writeAll(_ data: Data, to fd: Int32) -> Bool {
        data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return true }
            var remaining = rawBuffer.count
            var offset = 0
            while remaining > 0 {
                let written = Darwin.write(fd, base.advanced(by: offset), remaining)
                if written > 0 {
                    offset += written
                    remaining -= written
                } else if written < 0 && errno == EINTR {
                    continue
                } else {
                    return false
                }
            }
            return true
        }
    }
}

public final class LiveHIDGuardLauncher: HIDGuardLaunching, @unchecked Sendable {
    private static let logger = Logger(subsystem: "com.dotfiles.core", category: "CoreHyperkey")

    public init() {}

    public func canLaunch(executableURL: URL) -> Bool {
        FileManager.default.isExecutableFile(atPath: executableURL.path)
    }

    public func launch(
        executableURL: URL,
        originalSnapshots: [DeviceKeyMappingSnapshot],
        onUnexpectedExit: @escaping @Sendable () -> Void
    ) -> (any HIDGuardProcessHandle)? {
        guard canLaunch(executableURL: executableURL) else {
            return nil
        }
        guard let jsonData = try? JSONEncoder().encode(originalSnapshots),
              let jsonArg = String(data: jsonData, encoding: .utf8) else {
            return nil
        }

        return spawnGuard(executablePath: executableURL.path, arguments: [executableURL.path, jsonArg], onUnexpectedExit: onUnexpectedExit)
    }

    internal func spawnGuard(
        executablePath: String,
        arguments: [String],
        onUnexpectedExit: @escaping @Sendable () -> Void
    ) -> SpawnedHIDGuardProcessHandle? {
        var pipeFDs: [Int32] = [-1, -1]
        guard Darwin.pipe(&pipeFDs) == 0 else {
            Self.logger.error("pipe() failed while launching CoreHIDGuard: errno \(errno)")
            return nil
        }
        let readFD = pipeFDs[0]
        let writeFD = pipeFDs[1]

        _ = fcntl(readFD, F_SETFD, FD_CLOEXEC)
        _ = fcntl(writeFD, F_SETFD, FD_CLOEXEC)
        _ = fcntl(writeFD, F_SETNOSIGPIPE, 1)

        var fileActions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&fileActions) == 0 else {
            Darwin.close(readFD)
            Darwin.close(writeFD)
            return nil
        }
        defer { posix_spawn_file_actions_destroy(&fileActions) }

        posix_spawn_file_actions_adddup2(&fileActions, readFD, STDIN_FILENO)
        posix_spawn_file_actions_addopen(&fileActions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addopen(&fileActions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)

        var attr: posix_spawnattr_t?
        guard posix_spawnattr_init(&attr) == 0 else {
            Darwin.close(readFD)
            Darwin.close(writeFD)
            return nil
        }
        defer { posix_spawnattr_destroy(&attr) }

        // Place CoreHIDGuard in its own process group from birth and close any other inherited FDs.
        let flags = Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT)
        posix_spawnattr_setflags(&attr, flags)
        posix_spawnattr_setpgroup(&attr, 0)

        var cArgs: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) }
        cArgs.append(nil)
        defer {
            for ptr in cArgs {
                free(ptr)
            }
        }

        var childPID: pid_t = 0
        let spawnErr = posix_spawn(&childPID, executablePath, &fileActions, &attr, &cArgs, Darwin.environ)
        Darwin.close(readFD)

        guard spawnErr == 0, childPID > 0 else {
            Darwin.close(writeFD)
            Self.logger.error("posix_spawn failed for CoreHIDGuard at \(executablePath, privacy: .public): errno \(spawnErr)")
            return nil
        }

        return SpawnedHIDGuardProcessHandle(pid: childPID, writeFD: writeFD, onUnexpectedExit: onUnexpectedExit)
    }
}
