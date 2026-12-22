import AppKit
import EditorUI
import FilesCore
import Foundation
import SwiftUI

public enum TabLocation: Equatable, Sendable {
    case directory(URL)
    case network

    public var url: URL? {
        if case let .directory(url) = self { return url }
        return nil
    }

    public var isNetwork: Bool {
        if case .network = self { return true }
        return false
    }

    public func isTrash(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        guard let url else { return false }
        let trashPath = FileEntry.standardize(homeDirectory.appendingPathComponent(".Trash")).path
        return FileEntry.standardize(url).path == trashPath
    }

    public func title(bootVolumeName: String = "Macintosh HD", homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        switch self {
        case .network:
            return "Network"
        case let .directory(url):
            let std = FileEntry.standardize(url)
            if std.path == "/" { return bootVolumeName }
            let trashPath = FileEntry.standardize(homeDirectory.appendingPathComponent(".Trash")).path
            if std.path == trashPath { return "Trash" }
            let last = std.lastPathComponent
            return last.isEmpty ? std.path : last
        }
    }

    public func symbolName(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        switch self {
        case .network:
            return "network"
        case let .directory(url):
            let path = FileEntry.standardize(url).path
            let homePath = FileEntry.standardize(homeDirectory).path
            if path == "/" { return "internaldrive" }
            if path == homePath + "/.Trash" { return "trash" }
            if path == homePath { return "house" }
            if path.contains("com~apple~CloudDocs") { return "icloud" }
            if path.contains("/CloudStorage/") { return "cloud" }
            return "folder"
        }
    }
}

@MainActor
@Observable
public final class TabModel: Identifiable {
    public let id: UUID
    public var location: TabLocation
    public private(set) var history: [TabLocation]
    public private(set) var historyIndex: Int

    public var rootEntries: [FileEntry] = []
    public var childrenByPath: [String: [FileEntry]] = [:]
    public var expandedPaths: Set<String> = []
    public var loadingPaths: Set<String> = []
    public var visibleRows: [VisibleTreeRow] = []

    public var selectedIDs: Set<String> = []
    public var lastSelectedID: String?
    public var selectionAnchorID: String?
    public var scrollTargetID: String?
    public var scrollTargetToken: Int = 0
    public var errorMessage: String?
    public var isLoadingRoot = false
    public var isSearching = false
    public var searchResults: [FileEntry] = []
    public var searchReachedLimit = false
    public var isSearchActive: Bool {
        !filterQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    public var filterQuery: String = "" {
        didSet {
            if filterQuery != oldValue {
                scheduleRecursiveSearch()
            }
        }
    }

    @ObservationIgnored private weak var store: WorkspaceStore?
    @ObservationIgnored private weak var pane: PaneModel?
    @ObservationIgnored private var rootLoadGeneration: Int = 0
    @ObservationIgnored private var searchGeneration: Int = 0
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private let watcher = DirectoryWatcher()

    public init(id: UUID = UUID(), location: TabLocation, store: WorkspaceStore?, pane: PaneModel? = nil) {
        self.id = id
        self.location = location
        self.history = [location]
        self.historyIndex = 0
        self.store = store
        self.pane = pane
        self.watcher.onChange = { [weak self] changedPaths in
            guard let self else { return }
            self.handleDirectoryChange(paths: changedPaths)
        }
    }

    public func attach(store: WorkspaceStore?, pane: PaneModel) {
        self.store = store
        self.pane = pane
    }

    public var canGoBack: Bool { historyIndex > 0 }
    public var canGoForward: Bool { historyIndex + 1 < history.count }

    public var selectedEntries: [FileEntry] {
        visibleRows.filter { selectedIDs.contains($0.id) }.map(\.entry)
    }

    public var selectedURLs: [URL] {
        selectedEntries.map(\.url)
    }

    public var watchedPaths: Set<String> {
        var paths = expandedPaths
        if case let .directory(url) = location {
            paths.insert(FileEntry.standardize(url).path)
        }
        return paths
    }

    public func startInitialLoad() {
        reload()
    }

    public func navigate(to newLocation: TabLocation, recordHistory: Bool = true) {
        let normalized: TabLocation
        switch newLocation {
        case let .directory(url):
            normalized = .directory(FileEntry.standardize(url))
        case .network:
            normalized = .network
        }

        if recordHistory {
            if normalized != location {
                if historyIndex + 1 < history.count {
                    history.removeSubrange((historyIndex + 1)...)
                }
                history.append(normalized)
                historyIndex = history.count - 1
            }
        }
        location = normalized
        expandedPaths.removeAll()
        childrenByPath.removeAll()
        loadingPaths.removeAll()
        selectedIDs.removeAll()
        lastSelectedID = nil
        selectionAnchorID = nil
        errorMessage = nil
        searchTask?.cancel()
        searchTask = nil
        isSearching = false
        searchResults.removeAll()
        searchReachedLimit = false
        if !filterQuery.isEmpty {
            filterQuery = ""
        }
        reload()
    }

    public func goBack() {
        guard canGoBack else { return }
        historyIndex -= 1
        navigate(to: history[historyIndex], recordHistory: false)
    }

    public func goForward() {
        guard canGoForward else { return }
        historyIndex += 1
        navigate(to: history[historyIndex], recordHistory: false)
    }

    public func revealParent() {
        guard case let .directory(url) = location else { return }
        let parent = url.deletingLastPathComponent()
        if FileEntry.standardize(parent).path != FileEntry.standardize(url).path {
            navigate(to: .directory(parent))
        }
    }

    public func reload() {
        watcher.updateWatchedPaths(watchedPaths)
        switch location {
        case .network:
            rootLoadGeneration += 1
            isLoadingRoot = false
            errorMessage = nil
            rootEntries = []
            childrenByPath.removeAll()
            loadingPaths.removeAll()
            visibleRows = []
            store?.networkMonitor.startScanning()

        case let .directory(url):
            let gen = rootLoadGeneration + 1
            rootLoadGeneration = gen
            isLoadingRoot = true
            errorMessage = nil

            let includeHidden = pane?.showHiddenFiles ?? store?.showHiddenFiles ?? false
            let sortKey = store?.sortKey ?? .name
            let ascending = store?.sortAscending ?? true
            let foldersFirst = store?.foldersFirst ?? true
            let currentExpanded = Array(expandedPaths)

            Task.detached(priority: .userInitiated) {
                let result = Result {
                    try FileTreeService.listDirectory(
                        url,
                        includeHidden: includeHidden,
                        sortKey: sortKey,
                        ascending: ascending,
                        foldersFirst: foldersFirst
                    )
                }

                var refreshedChildren: [String: [FileEntry]] = [:]
                if case .success = result {
                    for path in currentExpanded {
                        let childURL = URL(fileURLWithPath: path, isDirectory: true)
                        if let listed = try? FileTreeService.listDirectory(
                            childURL,
                            includeHidden: includeHidden,
                            sortKey: sortKey,
                            ascending: ascending,
                            foldersFirst: foldersFirst
                        ) {
                            refreshedChildren[path] = listed
                        }
                    }
                }

                await MainActor.run { [weak self] in
                    guard let self, self.rootLoadGeneration == gen else { return }
                    self.isLoadingRoot = false
                    switch result {
                    case let .success(entries):
                        self.errorMessage = nil
                        self.rootEntries = entries
                        self.childrenByPath = refreshedChildren
                        self.expandedPaths = self.expandedPaths.intersection(Set(refreshedChildren.keys))
                        let validIDs = Set(FileTreeService.flattenTree(
                            rootEntries: entries,
                            childrenByPath: refreshedChildren,
                            expandedPaths: self.expandedPaths,
                            loadingPaths: self.loadingPaths
                        ).map(\.id))
                        self.selectedIDs.formIntersection(validIDs)
                        if let last = self.lastSelectedID, !validIDs.contains(last) {
                            self.lastSelectedID = nil
                        }
                        if let anchor = self.selectionAnchorID, !validIDs.contains(anchor) {
                            self.selectionAnchorID = nil
                        }
                        self.recomputeVisibleRows()
                        self.watcher.updateWatchedPaths(self.watchedPaths)
                        if self.isSearchActive {
                            self.scheduleRecursiveSearch(immediate: true)
                        }
                    case let .failure(error):
                        self.rootEntries = []
                        self.childrenByPath.removeAll()
                        self.visibleRows = []
                        self.errorMessage = error.localizedDescription
                    }
                }
            }
        }
    }

    public func toggleExpand(path: String) {
        if expandedPaths.contains(path) {
            collapse(path: path)
        } else {
            expand(path: path)
        }
    }

    public func expand(path: String) {
        let stdPath = FileEntry.standardize(URL(fileURLWithPath: path)).path
        guard !expandedPaths.contains(stdPath) else { return }
        expandedPaths.insert(stdPath)
        loadingPaths.insert(stdPath)
        recomputeVisibleRows()
        watcher.updateWatchedPaths(watchedPaths)

        let includeHidden = pane?.showHiddenFiles ?? store?.showHiddenFiles ?? false
        let sortKey = store?.sortKey ?? .name
        let ascending = store?.sortAscending ?? true
        let foldersFirst = store?.foldersFirst ?? true
        let gen = rootLoadGeneration

        Task.detached(priority: .userInitiated) {
            let folderURL = URL(fileURLWithPath: stdPath, isDirectory: true)
            let listed = try? FileTreeService.listDirectory(
                folderURL,
                includeHidden: includeHidden,
                sortKey: sortKey,
                ascending: ascending,
                foldersFirst: foldersFirst
            )
            await MainActor.run { [weak self] in
                guard let self, self.rootLoadGeneration == gen else { return }
                self.loadingPaths.remove(stdPath)
                if let listed {
                    self.childrenByPath[stdPath] = listed
                } else {
                    self.childrenByPath[stdPath] = []
                }
                self.recomputeVisibleRows()
            }
        }
    }

    public func collapse(path: String) {
        let stdPath = FileEntry.standardize(URL(fileURLWithPath: path)).path
        expandedPaths.remove(stdPath)
        loadingPaths.remove(stdPath)
        recomputeVisibleRows()
        watcher.updateWatchedPaths(watchedPaths)
    }

    public func reloadDirectory(path: String) {
        let stdPath = FileEntry.standardize(URL(fileURLWithPath: path)).path
        if case let .directory(url) = location, FileEntry.standardize(url).path == stdPath {
            reload()
            return
        }
        guard expandedPaths.contains(stdPath) else { return }
        let includeHidden = pane?.showHiddenFiles ?? store?.showHiddenFiles ?? false
        let sortKey = store?.sortKey ?? .name
        let ascending = store?.sortAscending ?? true
        let foldersFirst = store?.foldersFirst ?? true
        let gen = rootLoadGeneration

        Task.detached(priority: .userInitiated) {
            let folderURL = URL(fileURLWithPath: stdPath, isDirectory: true)
            if let listed = try? FileTreeService.listDirectory(
                folderURL,
                includeHidden: includeHidden,
                sortKey: sortKey,
                ascending: ascending,
                foldersFirst: foldersFirst
            ) {
                await MainActor.run { [weak self] in
                    guard let self, self.rootLoadGeneration == gen else { return }
                    self.childrenByPath[stdPath] = listed
                    self.recomputeVisibleRows()
                }
            }
        }
    }

    public func applySort(sortKey: FileSortKey, ascending: Bool, foldersFirst: Bool) {
        rootEntries = FileTreeService.sortEntries(rootEntries, sortKey: sortKey, ascending: ascending, foldersFirst: foldersFirst)
        for key in childrenByPath.keys {
            if let items = childrenByPath[key] {
                childrenByPath[key] = FileTreeService.sortEntries(items, sortKey: sortKey, ascending: ascending, foldersFirst: foldersFirst)
            }
        }
        recomputeVisibleRows()
    }

    public func recomputeVisibleRows() {
        if isSearchActive {
            visibleRows = searchResults.map {
                VisibleTreeRow(
                    entry: $0,
                    depth: 0,
                    isExpanded: false,
                    isLoading: false,
                    ancestorHasMoreSiblings: []
                )
            }
            return
        }
        visibleRows = FileTreeService.flattenTree(
            rootEntries: rootEntries,
            childrenByPath: childrenByPath,
            expandedPaths: expandedPaths,
            loadingPaths: loadingPaths
        )
    }

    private func scheduleRecursiveSearch(immediate: Bool = false) {
        searchTask?.cancel()
        searchTask = nil
        let query = filterQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            searchGeneration += 1
            isSearching = false
            searchResults = []
            searchReachedLimit = false
            recomputeVisibleRows()
            return
        }
        guard case let .directory(rootURL) = location else {
            searchGeneration += 1
            isSearching = false
            searchResults = []
            searchReachedLimit = false
            recomputeVisibleRows()
            return
        }

        let gen = searchGeneration + 1
        searchGeneration = gen
        isSearching = true
        let includeHidden = pane?.showHiddenFiles ?? store?.showHiddenFiles ?? false

        searchTask = Task { @MainActor [weak self] in
            if !immediate {
                try? await Task.sleep(for: .milliseconds(140))
            }
            guard !Task.isCancelled, let self, self.searchGeneration == gen else { return }

            let outcome = await Task.detached(priority: .userInitiated) {
                FileTreeService.searchRecursive(
                    in: rootURL,
                    query: query,
                    includeHidden: includeHidden,
                    maxResults: 500,
                    isCancelled: { Task.isCancelled }
                )
            }.value

            guard !Task.isCancelled, self.searchGeneration == gen else { return }
            self.isSearching = false
            self.searchResults = outcome.entries
            self.searchReachedLimit = outcome.reachedLimit
            self.recomputeVisibleRows()
        }
    }

    public func select(id: String, extending: Bool, range: Bool) {
        if range {
            let anchorID: String? = {
                if let a = selectionAnchorID, visibleRows.contains(where: { $0.id == a }) {
                    return a
                }
                if let last = lastSelectedID, visibleRows.contains(where: { $0.id == last }) {
                    return last
                }
                return visibleRows.first(where: { selectedIDs.contains($0.id) })?.id
            }()

            if let anchorID,
               let anchorIndex = visibleRows.firstIndex(where: { $0.id == anchorID }),
               let targetIndex = visibleRows.firstIndex(where: { $0.id == id }) {
                let low = min(anchorIndex, targetIndex)
                let high = max(anchorIndex, targetIndex)
                let rangeIDs = Set(visibleRows[low...high].map(\.id))
                if extending {
                    selectedIDs.formUnion(rangeIDs)
                } else {
                    selectedIDs = rangeIDs
                }
                selectionAnchorID = anchorID
                lastSelectedID = id
            } else {
                if extending {
                    selectedIDs.insert(id)
                } else {
                    selectedIDs = [id]
                }
                selectionAnchorID = id
                lastSelectedID = id
            }
        } else if extending {
            if selectedIDs.contains(id) {
                selectedIDs.remove(id)
            } else {
                selectedIDs.insert(id)
            }
            selectionAnchorID = id
            lastSelectedID = id
        } else {
            selectedIDs = [id]
            selectionAnchorID = id
            lastSelectedID = id
        }
    }

    public func moveSelection(delta: Int, extending: Bool) {
        guard !visibleRows.isEmpty, delta != 0 else { return }
        let currentIndex: Int? = {
            if let cur = lastSelectedID, let idx = visibleRows.firstIndex(where: { $0.id == cur }) {
                return idx
            }
            if let anchor = selectionAnchorID, let idx = visibleRows.firstIndex(where: { $0.id == anchor }) {
                return idx
            }
            return visibleRows.firstIndex(where: { selectedIDs.contains($0.id) })
        }()

        let targetIndex: Int
        if let currentIndex {
            targetIndex = min(max(0, currentIndex + delta), visibleRows.count - 1)
        } else {
            targetIndex = delta > 0 ? 0 : (visibleRows.count - 1)
        }
        let targetID = visibleRows[targetIndex].id

        if extending {
            let anchorID: String
            if let existingAnchor = selectionAnchorID, visibleRows.contains(where: { $0.id == existingAnchor }) {
                anchorID = existingAnchor
            } else if let currentIndex {
                anchorID = visibleRows[currentIndex].id
            } else {
                anchorID = targetID
            }

            if let anchorIndex = visibleRows.firstIndex(where: { $0.id == anchorID }) {
                let low = min(anchorIndex, targetIndex)
                let high = max(anchorIndex, targetIndex)
                selectedIDs = Set(visibleRows[low...high].map(\.id))
                selectionAnchorID = anchorID
                lastSelectedID = targetID
            } else {
                selectedIDs = [targetID]
                selectionAnchorID = targetID
                lastSelectedID = targetID
            }
        } else {
            selectedIDs = [targetID]
            selectionAnchorID = targetID
            lastSelectedID = targetID
        }

        requestScroll(to: targetID)
    }

    public func selectAndReveal(id: String) {
        selectedIDs = [id]
        selectionAnchorID = id
        lastSelectedID = id
        requestScroll(to: id)
    }

    public func requestScroll(to id: String) {
        scrollTargetID = id
        scrollTargetToken &+= 1
    }

    public func selectAll() {
        selectedIDs = Set(visibleRows.map(\.id))
        if let first = visibleRows.first?.id, let last = visibleRows.last?.id {
            selectionAnchorID = first
            lastSelectedID = last
        } else {
            selectionAnchorID = nil
            lastSelectedID = nil
        }
    }

    public func clearSelection() {
        selectedIDs.removeAll()
        lastSelectedID = nil
        selectionAnchorID = nil
    }

    public func stopWatching() {
        searchTask?.cancel()
        searchTask = nil
        watcher.stopAll()
    }

    private func handleDirectoryChange(paths: Set<String>) {
        guard case let .directory(rootURL) = location else { return }
        let rootPath = FileEntry.standardize(rootURL).path
        if paths.contains(rootPath) {
            reload()
            store?.sidebar.refreshTrashCount()
            return
        }
        for path in paths where expandedPaths.contains(path) {
            reloadDirectory(path: path)
        }
        store?.sidebar.refreshTrashCount()
    }
}

@MainActor
@Observable
public final class PaneModel: Identifiable {
    public let id: UUID
    public var tabs: [TabModel]
    public var activeTabID: UUID
    public var showHiddenFiles: Bool

    // Path bar state
    public var isEditingPath = false
    public var pathDraft = "" {
        didSet {
            if pathDraft != oldValue && (pathError || pathErrorMessage != nil) {
                pathError = false
                pathErrorMessage = nil
            }
        }
    }
    public var pathError = false
    public var pathErrorMessage: String?
    public var copiedPathFeedback = false

    // Transient UI state (zero SwiftUI @State!)
    public var hoveredTabID: UUID?
    public var hoveredBreadcrumbID: String?
    public var hoveredRowID: String?
    public var isPathEmptySpaceHovered = false
    public var isHeaderDragHovered = false
    public var isCopyButtonHovered = false
    public var isBackButtonHovered = false
    public var isForwardButtonHovered = false
    public var isNewTabButtonHovered = false
    public var isClosePaneButtonHovered = false
    public var dropTargetFolderPath: String?
    public var isDropTargetedOnPaneBackground = false
    public var renamingItemPath: String?
    public var renameDraft = ""

    @ObservationIgnored private var feedbackTask: Task<Void, Never>?
    @ObservationIgnored private var pathErrorTask: Task<Void, Never>?
    @ObservationIgnored private weak var store: WorkspaceStore?
    @ObservationIgnored public let rowRegistry = TreeRowFrameRegistry()

    public init(id: UUID = UUID(), initialLocation: TabLocation, store: WorkspaceStore?, showHiddenFiles: Bool = false) {
        self.id = id
        self.store = store
        self.showHiddenFiles = showHiddenFiles
        let firstTab = TabModel(location: initialLocation, store: store, pane: nil)
        self.tabs = [firstTab]
        self.activeTabID = firstTab.id
        firstTab.attach(store: store, pane: self)
    }

    public func attach(store: WorkspaceStore) {
        self.store = store
        for tab in tabs {
            tab.attach(store: store, pane: self)
        }
    }

    public var activeTab: TabModel {
        tabs.first(where: { $0.id == activeTabID }) ?? tabs[0]
    }

    public func addTab(location: TabLocation? = nil) {
        let target = location ?? activeTab.location
        let tab = TabModel(location: target, store: store, pane: self)
        tabs.append(tab)
        activeTabID = tab.id
        isEditingPath = false
        tab.startInitialLoad()
    }

    public func selectTab(id: UUID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        activeTabID = id
        isEditingPath = false
        pathError = false
        pathErrorMessage = nil
        renamingItemPath = nil
    }

    /// Returns `true` if the tab was closed; `false` if this was the last tab in the pane.
    @discardableResult
    public func closeTab(id: UUID) -> Bool {
        guard tabs.count > 1, let idx = tabs.firstIndex(where: { $0.id == id }) else {
            return false
        }
        let closing = tabs.remove(at: idx)
        closing.stopWatching()
        if activeTabID == id {
            let nextIdx = min(idx, tabs.count - 1)
            activeTabID = tabs[nextIdx].id
        }
        isEditingPath = false
        return true
    }

    public func beginPathEditing() {
        guard case let .directory(url) = activeTab.location else { return }
        pathDraft = FileEntry.standardize(url).path
        pathError = false
        pathErrorMessage = nil
        isEditingPath = true
    }

    public func commitPathEditing() {
        let trimmed = pathDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            pathError = true
            pathErrorMessage = "Enter a valid folder path."
            return
        }
        let currentURL = activeTab.location.url ?? FileManager.default.homeDirectoryForCurrentUser
        let resolved = PathResolver.resolve(input: trimmed, relativeTo: currentURL)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: resolved.path, isDirectory: &isDir), isDir.boolValue {
            pathError = false
            pathErrorMessage = nil
            isEditingPath = false
            activeTab.navigate(to: .directory(resolved))
        } else {
            pathError = true
            pathErrorMessage = "Folder not found: “\(resolved.path)”"
        }
    }

    public func cancelPathEditing() {
        isEditingPath = false
        pathError = false
        pathErrorMessage = nil
    }

    public func copyActivePathToClipboard() {
        guard case let .directory(url) = activeTab.location else { return }
        let path = FileEntry.standardize(url).path
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(path, forType: .string)
        copiedPathFeedback = true
        feedbackTask?.cancel()
        feedbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            self?.copiedPathFeedback = false
        }
    }

    public func beginRename(entry: FileEntry) {
        renamingItemPath = entry.id
        renameDraft = entry.name
    }

    public func cancelRename() {
        renamingItemPath = nil
        renameDraft = ""
    }

    public func commitRename() {
        guard let targetPath = renamingItemPath else { return }
        let newName = renameDraft
        renamingItemPath = nil
        renameDraft = ""
        let targetURL = URL(fileURLWithPath: targetPath)
        guard !newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              newName != targetURL.lastPathComponent else {
            return
        }
        do {
            _ = try FileTreeService.renameItem(at: targetURL, to: newName)
            activeTab.reloadDirectory(path: targetURL.deletingLastPathComponent().path)
        } catch {
            store?.alertErrorMessage = error.localizedDescription
        }
    }

    public func stopAllWatchers() {
        for tab in tabs {
            tab.stopWatching()
        }
    }
}

@MainActor
@Observable
public final class PaneDragController {
    public private(set) var draggingPaneID: UUID?
    public private(set) var baseTree: SplitNode?
    public private(set) var baseRects: [UUID: CGRect] = [:]
    public var dragTranslation: CGSize = .zero
    public private(set) var hoveredTargetPaneID: UUID?

    public var isDragging: Bool {
        draggingPaneID != nil
    }

    public var previewTree: SplitNode? {
        guard let draggingPaneID, let baseTree else { return nil }
        guard let target = hoveredTargetPaneID, target != draggingPaneID else {
            return baseTree
        }
        return baseTree.swapping(draggingPaneID, target)
    }

    public init() {}

    public func startDrag(paneID: UUID, tree: SplitNode, rects: [UUID: CGRect]) {
        guard draggingPaneID == nil, tree.allPaneIDs.count > 1 else { return }
        draggingPaneID = paneID
        baseTree = tree
        baseRects = rects
        dragTranslation = .zero
        hoveredTargetPaneID = nil
        NSCursor.closedHand.push()
    }

    public func updateDrag(cursorInWorkspace: CGPoint, translation: CGSize) {
        guard let draggingPaneID else { return }
        dragTranslation = translation
        let target = SplitLayoutGeometry.hitTestPane(at: cursorInWorkspace, in: baseRects, excluding: draggingPaneID)
        if target != hoveredTargetPaneID {
            DotfilesMotion.withReducedMotion(
                DotfilesMotion.systemReduceMotion,
                animation: .spring(response: 0.24, dampingFraction: 0.86)
            ) {
                hoveredTargetPaneID = target
            }
        }
    }

    public func endDrag() -> SplitNode? {
        guard draggingPaneID != nil else { return nil }
        let finalTree = previewTree
        clearAfterCommit()
        return finalTree
    }

    public func clearAfterCommit() {
        guard draggingPaneID != nil else { return }
        NSCursor.pop()
        draggingPaneID = nil
        baseTree = nil
        baseRects = [:]
        dragTranslation = .zero
        hoveredTargetPaneID = nil
    }

    public func cancelDrag() {
        guard draggingPaneID != nil else { return }
        NSCursor.pop()
        draggingPaneID = nil
        baseTree = nil
        baseRects = [:]
        dragTranslation = .zero
        hoveredTargetPaneID = nil
    }
}

@MainActor
@Observable
public final class SidebarModel {
    public var favorites: [FavoriteItem]
    public var savedNetworkShares: [SavedNetworkShare]
    public private(set) var cloudProviders: [CloudStorageProvider] = []
    public private(set) var systemLocations: [SystemLocation] = []
    public private(set) var trashCount: Int = 0

    // Transient UI state
    public var hoveredFavoriteID: UUID?
    public var hoveredCloudID: String?
    public var hoveredNetworkShareID: String?
    public var hoveredSystemID: String?
    public var hoveredAddFavoriteButton = false
    public var hoveredAddNetworkShareButton = false
    public var mountingShareID: String?
    public var draggingFavoriteID: UUID?
    public var favoriteDragGrabOffsetInRow: CGFloat = 0
    public var favoriteDragPointerY: CGFloat = 0
    public var dropTargetFavoriteID: UUID?
    public var dropTargetFileFavoriteID: UUID?
    public var isDropTargetedOnFavoritesSection = false

    @ObservationIgnored private weak var store: WorkspaceStore?

    public init(favorites: [FavoriteItem], savedNetworkShares: [SavedNetworkShare] = [], store: WorkspaceStore?) {
        self.favorites = favorites
        self.savedNetworkShares = savedNetworkShares
        self.store = store
        refreshDiscovery()
    }

    public func attach(store: WorkspaceStore) {
        self.store = store
    }

    public func refreshDiscovery() {
        cloudProviders = CloudStorageDiscovery.discover()
        systemLocations = SystemLocationDiscovery.discover()
        refreshTrashCount()
    }

    public func refreshTrashCount() {
        Task.detached(priority: .utility) {
            let count = FileTreeService.trashItemCount()
            await MainActor.run { [weak self] in
                self?.trashCount = count
            }
        }
    }

    @discardableResult
    public func addFavorite(url: URL, customName: String? = nil) -> Bool {
        let normalized = FavoriteItem.normalizePath(url.path)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: normalized, isDirectory: &isDir), isDir.boolValue else {
            return false
        }
        guard !favorites.contains(where: { FavoriteItem.normalizePath($0.path) == normalized }) else {
            return false
        }
        favorites.append(FavoriteItem(path: normalized, customName: customName))
        store?.persistState()
        return true
    }

    public func removeFavorite(id: UUID) {
        favorites.removeAll { $0.id == id }
        store?.persistState()
    }

    public func moveFavorite(id: UUID, before targetID: UUID?) {
        guard let sourceIndex = favorites.firstIndex(where: { $0.id == id }) else { return }
        if sourceIndex < favorites.count, targetID == id { return }
        let moved = favorites.remove(at: sourceIndex)
        if let targetID, let targetIndex = favorites.firstIndex(where: { $0.id == targetID }) {
            favorites.insert(moved, at: targetIndex)
        } else {
            favorites.append(moved)
        }
        store?.persistState()
    }

    public func moveFavorite(from sourceIndex: Int, to targetIndex: Int) {
        guard sourceIndex != targetIndex,
              favorites.indices.contains(sourceIndex),
              favorites.indices.contains(targetIndex) else { return }
        let moved = favorites.remove(at: sourceIndex)
        favorites.insert(moved, at: targetIndex)
    }

    public func presentAddFavoritePanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add to Favorites"
        panel.message = "Choose one or more folders to add to Favorites."
        if panel.runModal() == .OK {
            for url in panel.urls {
                _ = addFavorite(url: url)
            }
        }
    }

    public func ejectVolume(_ location: SystemLocation) {
        guard let url = location.url, location.isEjectable else { return }
        do {
            try NSWorkspace.shared.unmountAndEjectDevice(at: url)
            refreshDiscovery()
        } catch {
            store?.alertErrorMessage = error.localizedDescription
        }
    }

    public func ejectMountedShare(url: URL) {
        do {
            try NSWorkspace.shared.unmountAndEjectDevice(at: url)
            refreshDiscovery()
            store?.networkMonitor.refreshMountedShares()
        } catch {
            store?.alertErrorMessage = error.localizedDescription
        }
    }

    @discardableResult
    public func addSavedNetworkShare(name: String, address: String) -> Bool {
        let normalized = SavedNetworkShare.normalizeAddress(address)
        guard !normalized.isEmpty else { return false }
        guard !savedNetworkShares.contains(where: { SavedNetworkShare.normalizeAddress($0.address).lowercased() == normalized.lowercased() }) else {
            return false
        }
        savedNetworkShares.append(SavedNetworkShare(name: name, address: normalized))
        store?.persistState()
        return true
    }

    public func removeSavedNetworkShare(id: UUID) {
        savedNetworkShares.removeAll { $0.id == id }
        store?.persistState()
    }
}

@MainActor
@Observable
public final class FilesClipboard {
    public static let shared = FilesClipboard()

    public private(set) var items: [URL] = []
    public private(set) var itemPaths: Set<String> = []
    public private(set) var isCut = false
    @ObservationIgnored private var pasteboardChangeCount: Int = -1

    private init() {}

    public func copy(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let std = urls.map(FileEntry.standardize)
        items = std
        itemPaths = Set(std.map(\.path))
        isCut = false
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(std as [NSURL])
        pasteboardChangeCount = pb.changeCount
    }

    public func cut(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let std = urls.map(FileEntry.standardize)
        items = std
        itemPaths = Set(std.map(\.path))
        isCut = true
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(std as [NSURL])
        pasteboardChangeCount = pb.changeCount
    }

    public func clear() {
        items.removeAll()
        itemPaths.removeAll()
        isCut = false
    }

    public func resolveForPaste() -> (urls: [URL], isCut: Bool) {
        let pb = NSPasteboard.general
        if pb.changeCount == pasteboardChangeCount && !items.isEmpty {
            return (items, isCut)
        }
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            return (urls, false)
        }
        return ([], false)
    }
}

@MainActor
public final class EmbeddedEditorSession: Identifiable {
    public let id = UUID()
    public let sourcePaneID: UUID
    public let targetDirectory: URL
    public let model: EmbeddedEditorModel
    public let previousZoomedPaneID: UUID?

    public init(
        sourcePaneID: UUID,
        targetDirectory: URL,
        model: EmbeddedEditorModel,
        previousZoomedPaneID: UUID?
    ) {
        self.sourcePaneID = sourcePaneID
        self.targetDirectory = targetDirectory
        self.model = model
        self.previousZoomedPaneID = previousZoomedPaneID
    }
}

@MainActor
@Observable
public final class WorkspaceStore {
    public var rootNode: SplitNode
    public var panes: [PaneModel]
    public var activePaneID: UUID
    public var zoomedPaneID: UUID?
    public var settlingPaneID: UUID?
    @ObservationIgnored private var settlingResetTask: Task<Void, Never>?

    public var embeddedEditorSession: EmbeddedEditorSession?
    public var embeddedEditorSplitRatio: Double = 0.5
    public var hoveredEmbeddedDivider = false
    public var isDraggingEmbeddedDivider = false
    public var activeEmbeddedDividerDragStartRatio: Double = 0.5

    public let sidebar: SidebarModel
    public let dragController = PaneDragController()
    public let networkMonitor = NetworkDiscoveryMonitor()

    public var sidebarVisible: Bool
    public var sidebarWidth: CGFloat
    public var showHiddenFiles: Bool
    public var sortKey: FileSortKey
    public var sortAscending: Bool
    public var foldersFirst: Bool

    public var workspaceSize: CGSize = CGSize(width: 900, height: 600)

    // Transient UI state (zero SwiftUI @State!)
    public var hoveredTopBarButton: String?
    public var hoveredDividerID: UUID?
    public var activeDividerDragSplitID: UUID?
    public var activeDividerDragStartRatio: Double = 0.5
    public var isResizingSidebar = false
    public var sidebarResizeStartWidth: CGFloat = 220

    public var clipboardItems: [URL] = []
    public var clipboardIsCut = false

    public var alertErrorMessage: String?
    public var searchFocusTrigger: Int = 0
    public var newFolderPromptPaneID: UUID?
    public var newFolderDraft: String = "Untitled Folder"
    public var connectToServerPromptOpen = false
    public var connectToServerDraft = "smb://"
    public var mountShareNameDraft = ""
    public var mountShareUsernameDraft = ""
    public var mountSharePasswordDraft = ""
    public var mountShareUseGuest = false
    public var mountShareSaveBookmark = true
    public var isMountingShare = false
    public var mountShareError: String?
    public var emptyTrashConfirmOpen = false

    public let bootVolumeName: String
    @ObservationIgnored private let stateStore: FilesStateStore
    @ObservationIgnored public var onRequestQuickLook: (([URL]) -> Void)?
    @ObservationIgnored public var workspaceWindowFrameProvider: (() -> CGRect)?

    public init(
        initialLocation: URL? = nil,
        stateStore: FilesStateStore = FilesStateStore()
    ) {
        self.stateStore = stateStore
        self.bootVolumeName = SystemLocationDiscovery.bootVolumeName()

        let persisted = stateStore.load()
        self.sidebarVisible = persisted.sidebarVisible
        self.sidebarWidth = CGFloat(min(max(persisted.sidebarWidth, 170), 340))
        self.showHiddenFiles = persisted.showHiddenFiles
        self.sortKey = persisted.sortKey
        self.sortAscending = persisted.sortAscending
        self.foldersFirst = persisted.foldersFirst

        let startURL = initialLocation ?? FileManager.default.homeDirectoryForCurrentUser
        let firstPane = PaneModel(
            initialLocation: .directory(startURL),
            store: nil,
            showHiddenFiles: persisted.showHiddenFiles
        )
        self.panes = [firstPane]
        self.activePaneID = firstPane.id
        self.rootNode = .leaf(paneID: firstPane.id)
        self.sidebar = SidebarModel(
            favorites: persisted.favorites,
            savedNetworkShares: persisted.savedNetworkShares,
            store: nil
        )

        firstPane.attach(store: self)
        self.sidebar.attach(store: self)
        firstPane.activeTab.startInitialLoad()
    }

    public var activePane: PaneModel {
        panes.first(where: { $0.id == activePaneID }) ?? panes[0]
    }

    public var isZoomed: Bool {
        zoomedPaneID != nil && panes.count > 1
    }

    public func persistState() {
        let state = FilesPersistedState(
            favorites: sidebar.favorites,
            savedNetworkShares: sidebar.savedNetworkShares,
            showHiddenFiles: showHiddenFiles,
            sortKey: sortKey,
            sortAscending: sortAscending,
            foldersFirst: foldersFirst,
            sidebarVisible: sidebarVisible,
            sidebarWidth: Double(sidebarWidth)
        )
        try? stateStore.save(state)
    }

    // MARK: - Pane Layout Operations

    public func currentLayout(in size: CGSize? = nil) -> SplitLayoutResult {
        let targetSize = size ?? workspaceSize
        return SplitLayoutGeometry.compute(
            node: rootNode,
            in: CGRect(origin: .zero, size: targetSize),
            gap: 6,
            zoomedPaneID: isZoomed ? zoomedPaneID : nil
        )
    }

    public func splitActivePane(axis: SplitAxis, location: TabLocation? = nil) {
        guard embeddedEditorSession == nil else { return }
        let sourcePane = activePane
        let newLocation = location ?? sourcePane.activeTab.location
        let newPane = PaneModel(initialLocation: newLocation, store: self, showHiddenFiles: sourcePane.showHiddenFiles)
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: .spring(response: 0.34, dampingFraction: 0.84)
        ) {
            zoomedPaneID = nil
            panes.append(newPane)
            rootNode = rootNode.splitting(paneID: sourcePane.id, axis: axis, newPaneID: newPane.id)
            activePaneID = newPane.id
        }
        newPane.activeTab.startInitialLoad()
    }

    public func activateQuadPane() {
        guard embeddedEditorSession == nil else { return }
        let cloneLocation = activePane.activeTab.location
        let cloneHidden = activePane.showHiddenFiles
        let existingOrdered = rootNode.allPaneIDs
        let quad = SplitNode.quadLayout(existingPaneIDs: existingOrdered)
        var newPanes: [PaneModel] = []
        for newID in quad.createdIDs {
            let pane = PaneModel(id: newID, initialLocation: cloneLocation, store: self, showHiddenFiles: cloneHidden)
            newPanes.append(pane)
        }
        let keptIDs = Set(quad.node.allPaneIDs)
        let removedPanes = panes.filter { !keptIDs.contains($0.id) }
        for removed in removedPanes {
            removed.stopAllWatchers()
        }

        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: .spring(response: 0.36, dampingFraction: 0.84)
        ) {
            zoomedPaneID = nil
            panes = panes.filter { keptIDs.contains($0.id) } + newPanes
            rootNode = quad.node
            if !keptIDs.contains(activePaneID), let first = panes.first {
                activePaneID = first.id
            }
        }
        for pane in newPanes {
            pane.activeTab.startInitialLoad()
        }
    }

    public func toggleZoomActivePane() {
        guard embeddedEditorSession == nil else { return }
        guard panes.count > 1 else {
            zoomedPaneID = nil
            return
        }
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: .spring(response: 0.32, dampingFraction: 0.86)
        ) {
            if zoomedPaneID == activePaneID {
                zoomedPaneID = nil
            } else {
                zoomedPaneID = activePaneID
            }
        }
    }

    public func restoreZoomIfNeeded() {
        guard zoomedPaneID != nil else { return }
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: .spring(response: 0.30, dampingFraction: 0.86)
        ) {
            zoomedPaneID = nil
        }
    }

    public func commitPaneSwap(_ newTree: SplitNode) {
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: .spring(response: 0.20, dampingFraction: 0.90)
        ) {
            rootNode = newTree
        }
    }

    public func finishPaneDrag() {
        guard let draggedID = dragController.draggingPaneID else { return }
        let finalTree = dragController.previewTree ?? rootNode
        settlingPaneID = draggedID
        settlingResetTask?.cancel()
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: .spring(response: 0.20, dampingFraction: 0.90)
        ) {
            rootNode = finalTree
            dragController.clearAfterCommit()
        }
        settlingResetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            if self?.settlingPaneID == draggedID {
                self?.settlingPaneID = nil
            }
        }
    }

    public func focusAdjacentPane(direction: NavigationDirection) {
        guard !isZoomed, panes.count > 1 else { return }
        let rects = currentLayout().paneRects
        if let target = SplitNode.adjacentPane(from: activePaneID, direction: direction, rects: rects) {
            activePaneID = target
        }
    }

    public func closePane(id: UUID) {
        guard panes.count > 1, let nextTree = rootNode.removing(paneID: id) else { return }
        if let idx = panes.firstIndex(where: { $0.id == id }) {
            let removed = panes[idx]
            removed.stopAllWatchers()
            DotfilesMotion.withReducedMotion(
                DotfilesMotion.systemReduceMotion,
                animation: .spring(response: 0.32, dampingFraction: 0.84)
            ) {
                panes.remove(at: idx)
                rootNode = nextTree
                if zoomedPaneID == id || panes.count <= 1 {
                    zoomedPaneID = nil
                }
                if activePaneID == id {
                    activePaneID = nextTree.allPaneIDs.first ?? panes[0].id
                }
            }
        }
    }

    public func closeActiveTabOrPane() {
        if activePane.closeTab(id: activePane.activeTabID) {
            return
        }
        if panes.count > 1 {
            closePane(id: activePaneID)
        }
    }

    // MARK: - Navigation & Settings

    public func openLocationInActivePane(_ location: TabLocation, newTab: Bool = false) {
        if newTab {
            activePane.addTab(location: location)
        } else {
            activePane.activeTab.navigate(to: location)
            activePane.isEditingPath = false
        }
    }

    public func toggleSidebar() {
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: .spring(response: 0.28, dampingFraction: 0.88)
        ) {
            sidebarVisible.toggle()
        }
        persistState()
    }

    public func toggleHiddenFiles() {
        let pane = activePane
        pane.showHiddenFiles.toggle()
        showHiddenFiles = pane.showHiddenFiles
        persistState()
        for tab in pane.tabs {
            tab.reload()
        }
    }

    public func setSort(key: FileSortKey) {
        if sortKey == key {
            sortAscending.toggle()
        } else {
            sortKey = key
            sortAscending = (key == .modifiedDate || key == .size) ? false : true
        }
        persistState()
        for pane in panes {
            for tab in pane.tabs {
                tab.applySort(sortKey: sortKey, ascending: sortAscending, foldersFirst: foldersFirst)
            }
        }
    }

    public func toggleFoldersFirst() {
        foldersFirst.toggle()
        persistState()
        for pane in panes {
            for tab in pane.tabs {
                tab.applySort(sortKey: sortKey, ascending: sortAscending, foldersFirst: foldersFirst)
            }
        }
    }

    public func reloadAllTabs() {
        for pane in panes {
            for tab in pane.tabs {
                tab.reload()
            }
        }
        sidebar.refreshDiscovery()
    }

    public func reloadActiveTab() {
        activePane.activeTab.reload()
        sidebar.refreshDiscovery()
    }

    public func focusSearch() {
        searchFocusTrigger &+= 1
    }

    // MARK: - File Actions

    public func copySelected() {
        let urls = activePane.activeTab.selectedURLs
        guard !urls.isEmpty else { return }
        FilesClipboard.shared.copy(urls)
        clipboardItems = FilesClipboard.shared.items
        clipboardIsCut = false
    }

    public func cutSelected() {
        let urls = activePane.activeTab.selectedURLs
        guard !urls.isEmpty else { return }
        FilesClipboard.shared.cut(urls)
        clipboardItems = FilesClipboard.shared.items
        clipboardIsCut = true
    }

    public func pasteIntoActivePane() {
        guard case let .directory(destDir) = activePane.activeTab.location else { return }
        let resolved = FilesClipboard.shared.resolveForPaste()
        guard !resolved.urls.isEmpty else { return }
        let sources = resolved.urls
        let isCut = resolved.isCut
        Task.detached(priority: .userInitiated) {
            let result = Result {
                if isCut {
                    return try FileTreeService.moveItems(sources, to: destDir)
                } else {
                    return try FileTreeService.copyItems(sources, to: destDir)
                }
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                switch result {
                case .success:
                    if isCut {
                        FilesClipboard.shared.clear()
                        self.clipboardItems.removeAll()
                        self.clipboardIsCut = false
                    }
                    self.reloadAllTabs()
                case let .failure(error):
                    self.alertErrorMessage = error.localizedDescription
                }
            }
        }
    }

    public func duplicateSelected() {
        let urls = activePane.activeTab.selectedURLs
        guard !urls.isEmpty else { return }
        Task.detached(priority: .userInitiated) {
            let result = Result { try FileTreeService.duplicateItems(urls) }
            await MainActor.run { [weak self] in
                guard let self else { return }
                switch result {
                case .success:
                    self.activePane.activeTab.reload()
                case let .failure(error):
                    self.alertErrorMessage = error.localizedDescription
                }
            }
        }
    }

    public func trashSelected() {
        let urls = activePane.activeTab.selectedURLs
        guard !urls.isEmpty else { return }
        Task.detached(priority: .userInitiated) {
            let result = Result { try FileTreeService.trashItems(urls) }
            await MainActor.run { [weak self] in
                guard let self else { return }
                switch result {
                case .success:
                    self.reloadAllTabs()
                case let .failure(error):
                    self.alertErrorMessage = error.localizedDescription
                }
            }
        }
    }

    public func emptyTrash() {
        Task.detached(priority: .userInitiated) {
            let result = Result { try FileTreeService.emptyTrash() }
            await MainActor.run { [weak self] in
                guard let self else { return }
                switch result {
                case .success:
                    self.reloadAllTabs()
                case let .failure(error):
                    self.alertErrorMessage = error.localizedDescription
                }
            }
        }
    }

    public func promptNewFolderInActivePane() {
        guard case .directory = activePane.activeTab.location else { return }
        newFolderDraft = "Untitled Folder"
        newFolderPromptPaneID = activePane.id
    }

    public func openNewFileEditor(in directory: URL, sourcePaneID: UUID? = nil) {
        if let existing = embeddedEditorSession, existing.model.isDirty {
            existing.model.showUnsavedCloseConfirm = true
            return
        }
        let targetPaneID = sourcePaneID ?? activePaneID
        let previousZoom = embeddedEditorSession?.previousZoomedPaneID ?? zoomedPaneID
        let stdDir = FileEntry.standardize(directory)
        let model = EmbeddedEditorModel(
            targetDirectory: stdDir,
            existingFileURL: nil,
            defaultFilename: "untitled.txt"
        )
        wireEmbeddedEditor(model, targetPaneID: targetPaneID)
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: .spring(response: 0.28, dampingFraction: 0.86)
        ) {
            embeddedEditorSession = EmbeddedEditorSession(
                sourcePaneID: targetPaneID,
                targetDirectory: stdDir,
                model: model,
                previousZoomedPaneID: previousZoom
            )
            activePaneID = targetPaneID
        }
    }

    public func openExistingFileInEmbeddedEditor(url: URL, sourcePaneID: UUID? = nil) {
        if let existing = embeddedEditorSession, existing.model.isDirty {
            existing.model.showUnsavedCloseConfirm = true
            return
        }
        let targetPaneID = sourcePaneID ?? activePaneID
        let previousZoom = embeddedEditorSession?.previousZoomedPaneID ?? zoomedPaneID
        let stdFile = FileEntry.standardize(url)
        let stdDir = FileEntry.standardize(stdFile.deletingLastPathComponent())
        let model = EmbeddedEditorModel(
            targetDirectory: stdDir,
            existingFileURL: stdFile
        )
        wireEmbeddedEditor(model, targetPaneID: targetPaneID)
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: .spring(response: 0.28, dampingFraction: 0.86)
        ) {
            embeddedEditorSession = EmbeddedEditorSession(
                sourcePaneID: targetPaneID,
                targetDirectory: stdDir,
                model: model,
                previousZoomedPaneID: previousZoom
            )
            activePaneID = targetPaneID
        }
    }

    public func closeEmbeddedEditor() {
        guard let session = embeddedEditorSession else { return }
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: .spring(response: 0.28, dampingFraction: 0.86)
        ) {
            embeddedEditorSession = nil
            zoomedPaneID = session.previousZoomedPaneID
        }
    }

    private func wireEmbeddedEditor(_ model: EmbeddedEditorModel, targetPaneID: UUID) {
        model.onDidSave = { [weak self] savedURL in
            guard let self else { return }
            self.reloadAllTabs()
            if let pane = self.panes.first(where: { $0.id == targetPaneID }) {
                let savedID = FileEntry.standardize(savedURL).path
                pane.activeTab.selectAndReveal(id: savedID)
            }
        }
        model.onRequestClose = { [weak self] in
            self?.closeEmbeddedEditor()
        }
    }

    public var newFolderValidationError: String? {
        let trimmed = newFolderDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return "Folder name cannot be empty."
        }
        if trimmed == "." || trimmed == ".." {
            return "Folder name cannot be “.” or “..”."
        }
        if trimmed.contains("/") || trimmed.contains(":") {
            return "Folder name cannot contain “/” or “:”."
        }
        return nil
    }

    public func commitNewFolderPrompt() {
        guard newFolderValidationError == nil else { return }
        guard let paneID = newFolderPromptPaneID,
              let pane = panes.first(where: { $0.id == paneID }),
              case let .directory(parentURL) = pane.activeTab.location else {
            newFolderPromptPaneID = nil
            return
        }
        let name = newFolderDraft
        newFolderPromptPaneID = nil
        do {
            let created = try FileTreeService.createFolder(in: parentURL, name: name)
            pane.activeTab.reload()
            pane.activeTab.selectAndReveal(id: FileEntry.standardize(created).path)
        } catch {
            alertErrorMessage = error.localizedDescription
        }
    }

    public func openInRexTerminal(url: URL) {
        let dirURL: URL
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            dirURL = url
        } else {
            dirURL = url.deletingLastPathComponent()
        }

        let rexAppURL = URL(fileURLWithPath: "/Applications/Rex.app")
        let targetApp: URL? = FileManager.default.fileExists(atPath: rexAppURL.path)
            ? rexAppURL
            : NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.superlogical.rex")

        if let targetApp {
            let config = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.open([dirURL], withApplicationAt: targetApp, configuration: config)
        } else if let termApp = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
            let config = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.open([dirURL], withApplicationAt: termApp, configuration: config)
        }
    }

    public func openQuickLook() {
        let urls = activePane.activeTab.selectedURLs
        guard !urls.isEmpty else { return }
        onRequestQuickLook?(urls)
    }

    public func handleFileDrop(_ urls: [URL], into destinationDir: URL, forceCopy: Bool) {
        guard !urls.isEmpty else { return }
        let shouldCopy = forceCopy || urls.contains { !FileTreeService.areOnSameVolume($0, destinationDir) }
        Task.detached(priority: .userInitiated) {
            let result = Result {
                if shouldCopy {
                    return try FileTreeService.copyItems(urls, to: destinationDir)
                } else {
                    return try FileTreeService.moveItems(urls, to: destinationDir)
                }
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                switch result {
                case .success:
                    self.reloadAllTabs()
                case let .failure(error):
                    self.alertErrorMessage = error.localizedDescription
                }
            }
        }
    }

    public var mountShareValidationError: String? {
        let trimmed = connectToServerDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "smb://" || trimmed == "afp://" || trimmed == "nfs://" {
            return "Enter a server hostname (e.g. smb://server.local/share)."
        }
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() else {
            return "Enter a valid URL such as smb://server.local/share."
        }
        let supported: Set<String> = ["smb", "afp", "nfs", "cifs", "http", "https", "webdav"]
        guard supported.contains(scheme) else {
            return "Unsupported protocol “\(scheme)”. Use smb://, afp://, nfs://, cifs://, or webdav://."
        }
        guard let host = url.host, !host.isEmpty else {
            return "Server address must include a hostname."
        }
        return nil
    }

    public func dismissMountShareSheet() {
        connectToServerPromptOpen = false
        mountSharePasswordDraft = ""
        mountShareError = nil
        isMountingShare = false
    }

    public func presentMountShareSheet(prefillAddress: String = "smb://", prefillName: String = "") {
        connectToServerDraft = prefillAddress
        mountShareNameDraft = prefillName
        mountShareUsernameDraft = ""
        mountSharePasswordDraft = ""
        mountShareUseGuest = false
        mountShareSaveBookmark = true
        mountShareError = nil
        isMountingShare = false
        connectToServerPromptOpen = true
    }

    public func submitMountShareSheet() {
        if let validationError = mountShareValidationError {
            mountShareError = validationError
            return
        }
        let address = connectToServerDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = mountShareNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let username = mountShareUsernameDraft
        let password = mountSharePasswordDraft
        let useGuest = mountShareUseGuest
        let saveBookmark = mountShareSaveBookmark

        isMountingShare = true
        mountShareError = nil

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let mountedURL = try await NetworkMountService.mount(
                    address: address,
                    username: username.isEmpty ? nil : username,
                    password: password.isEmpty ? nil : password,
                    useGuest: useGuest
                )
                self.isMountingShare = false
                self.connectToServerPromptOpen = false
                self.mountSharePasswordDraft = ""
                if saveBookmark {
                    _ = self.sidebar.addSavedNetworkShare(name: name, address: address)
                }
                self.networkMonitor.refreshMountedShares()
                self.sidebar.refreshDiscovery()
                self.openLocationInActivePane(.directory(mountedURL))
            } catch NetworkMountError.cancelled {
                self.isMountingShare = false
            } catch {
                self.isMountingShare = false
                self.mountShareError = error.localizedDescription
            }
        }
    }

    public func mountSavedNetworkShare(_ share: SavedNetworkShare) {
        let key = share.id.uuidString
        sidebar.mountingShareID = key
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let mountedURL = try await NetworkMountService.mount(address: share.address)
                self.sidebar.mountingShareID = nil
                self.networkMonitor.refreshMountedShares()
                self.sidebar.refreshDiscovery()
                self.openLocationInActivePane(.directory(mountedURL))
            } catch NetworkMountError.cancelled {
                self.sidebar.mountingShareID = nil
            } catch {
                self.sidebar.mountingShareID = nil
                self.alertErrorMessage = error.localizedDescription
            }
        }
    }

    public func connectToServer(_ rawAddress: String) {
        presentMountShareSheet(prefillAddress: rawAddress)
    }

    public func shutdown() {
        networkMonitor.stopScanning()
        for pane in panes {
            pane.stopAllWatchers()
        }
    }
}
