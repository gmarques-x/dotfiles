import AppKit
import CoreGraphics
import Foundation
import os
@preconcurrency import ScreenCaptureKit

@MainActor
@Observable
public final class WindowThumbnailCache {
    private nonisolated static let logger = Logger(subsystem: "com.dotfiles.core", category: "CoreSwitcher")
    public private(set) var thumbnails: [UInt32: NSImage] = [:]
    public private(set) var loadingWindowIDs: Set<UInt32> = []

    private var bulkRefreshTask: Task<Void, Never>?
    private var refreshGeneration: UInt64 = 0

    public init() {}

    public func thumbnail(for windowID: UInt32) -> NSImage? {
        thumbnails[windowID]
    }

    public func isLoading(windowID: UInt32) -> Bool {
        loadingWindowIDs.contains(windowID)
    }

    public func prune(keeping activeIDs: Set<UInt32>) {
        thumbnails = thumbnails.filter { activeIDs.contains($0.key) }
        loadingWindowIDs = loadingWindowIDs.intersection(activeIDs)
    }

    public func cancelAll() {
        bulkRefreshTask?.cancel()
        bulkRefreshTask = nil
        refreshGeneration &+= 1
        loadingWindowIDs.removeAll()
    }

    public func refresh(windowIDs: [UInt32], targetWidth: Int) {
        guard CGPreflightScreenCaptureAccess(), !windowIDs.isEmpty else {
            loadingWindowIDs.removeAll()
            return
        }

        bulkRefreshTask?.cancel()
        refreshGeneration &+= 1
        let generation = refreshGeneration

        let wanted = Set(windowIDs)
        let scale = NSScreen.main?.backingScaleFactor ?? 2.0
        let pixelWidth = max(200, Int(CGFloat(targetWidth) * scale))

        // Mark uncached windows as loading so cards display a subtle shimmer until streamed in
        loadingWindowIDs = wanted.filter { thumbnails[$0] == nil }

        bulkRefreshTask = Task { [weak self] in
            await Self.streamCapture(
                wanted: wanted,
                pixelWidth: pixelWidth,
                onMatched: { [weak self] matchedIDs in
                    await MainActor.run {
                        guard let self, self.refreshGeneration == generation else { return }
                        self.loadingWindowIDs = self.loadingWindowIDs.intersection(matchedIDs)
                    }
                },
                onCaptured: { [weak self] wid, cgImage in
                    await MainActor.run {
                        guard let self, self.refreshGeneration == generation else { return }
                        self.loadingWindowIDs.remove(wid)
                        if let cgImage {
                            self.storeImage(cgImage, for: wid, scale: scale)
                        }
                    }
                }
            )
            await MainActor.run { [weak self] in
                guard let self, self.refreshGeneration == generation else { return }
                self.loadingWindowIDs.subtract(wanted)
            }
        }
    }

    /// Opportunistically captures and caches a single window thumbnail (e.g. on focus change).
    public func refreshSingle(windowID: UInt32, targetWidth: Int) {
        guard CGPreflightScreenCaptureAccess() else { return }
        let scale = NSScreen.main?.backingScaleFactor ?? 2.0
        let pixelWidth = max(200, Int(CGFloat(targetWidth) * scale))

        Task { [weak self] in
            guard let cgImage = await Self.captureSingle(windowID: windowID, pixelWidth: pixelWidth) else {
                return
            }
            guard let self else { return }
            self.loadingWindowIDs.remove(windowID)
            self.storeImage(cgImage, for: windowID, scale: scale)
        }
    }

    private func storeImage(_ cgImage: CGImage, for windowID: UInt32, scale: CGFloat) {
        let nsImage = NSImage(
            cgImage: cgImage,
            size: NSSize(width: CGFloat(cgImage.width) / scale, height: CGFloat(cgImage.height) / scale)
        )
        thumbnails[windowID] = nsImage
    }

    private nonisolated static func captureWindow(
        _ scWindow: SCWindow,
        pixelWidth: Int
    ) async -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let filter = SCContentFilter(desktopIndependentWindow: scWindow)
        let config = SCStreamConfiguration()
        let aspect = scWindow.frame.height / max(1, scWindow.frame.width)
        config.width = pixelWidth
        config.height = max(120, Int(CGFloat(pixelWidth) * aspect))
        config.scalesToFit = true
        config.showsCursor = false

        do {
            return try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: config
            )
        } catch {
            Self.logger.debug("Thumbnail capture failed for window \(scWindow.windowID): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private nonisolated static func captureSingle(
        windowID: UInt32,
        pixelWidth: Int
    ) async -> CGImage? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(
            true,
            onScreenWindowsOnly: false
        ) else {
            return nil
        }
        guard let scWindow = content.windows.first(where: {
            $0.windowID == windowID && $0.frame.width >= 60 && $0.frame.height >= 60
        }) else {
            return nil
        }
        return await captureWindow(scWindow, pixelWidth: pixelWidth)
    }

    private nonisolated static func streamCapture(
        wanted: Set<UInt32>,
        pixelWidth: Int,
        onMatched: @escaping @Sendable (Set<UInt32>) async -> Void,
        onCaptured: @escaping @Sendable (UInt32, CGImage?) async -> Void
    ) async {
        guard !Task.isCancelled else { return }
        guard let content = try? await SCShareableContent.excludingDesktopWindows(
            true,
            onScreenWindowsOnly: false
        ) else {
            await onMatched([])
            return
        }

        let matching = content.windows.filter {
            wanted.contains($0.windowID) && $0.frame.width >= 60 && $0.frame.height >= 60
        }
        await onMatched(Set(matching.map(\.windowID)))

        guard !matching.isEmpty, !Task.isCancelled else { return }

        let maxConcurrency = 6
        await withTaskGroup(of: (UInt32, CGImage?).self) { group in
            var iterator = matching.makeIterator()

            for _ in 0..<min(maxConcurrency, matching.count) {
                if let scWindow = iterator.next() {
                    let wid = scWindow.windowID
                    group.addTask {
                        let image = await captureWindow(scWindow, pixelWidth: pixelWidth)
                        return (wid, image)
                    }
                }
            }

            for await (wid, cgImage) in group {
                if Task.isCancelled {
                    group.cancelAll()
                    break
                }
                await onCaptured(wid, cgImage)
                if let nextWindow = iterator.next() {
                    let nextWID = nextWindow.windowID
                    group.addTask {
                        let image = await captureWindow(nextWindow, pixelWidth: pixelWidth)
                        return (nextWID, image)
                    }
                }
            }
        }
    }
}
