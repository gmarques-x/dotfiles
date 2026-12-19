import Foundation

@MainActor
public final class DirectoryWatcher {
    private var sources: [String: DispatchSourceFileSystemObject] = [:]
    private var pendingPaths = Set<String>()
    private var debounceTask: Task<Void, Never>?
    public var onChange: ((Set<String>) -> Void)?

    public init() {}

    public func updateWatchedPaths(_ paths: Set<String>) {
        let toRemove = sources.keys.filter { !paths.contains($0) }
        for path in toRemove {
            sources.removeValue(forKey: path)?.cancel()
        }
        for path in paths where sources[path] == nil {
            let watchPath = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
            let fd = open(watchPath, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .rename, .delete, .extend, .attrib],
                queue: .main
            )
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated {
                    self?.scheduleNotify(path: path)
                }
            }
            source.setCancelHandler {
                close(fd)
            }
            sources[path] = source
            source.resume()
        }
    }

    public func stopAll() {
        debounceTask?.cancel()
        debounceTask = nil
        pendingPaths.removeAll()
        for source in sources.values {
            source.cancel()
        }
        sources.removeAll()
    }

    private func scheduleNotify(path: String) {
        pendingPaths.insert(path)
        debounceTask?.cancel()
        debounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, let self else { return }
            let changed = self.pendingPaths
            self.pendingPaths.removeAll()
            guard !changed.isEmpty else { return }
            self.onChange?(changed)
        }
    }
}
