import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import FilesCore
@testable import FilesUI

@Test func splitRemovingAndSwapping() throws {
    let p1 = UUID()
    let p2 = UUID()
    let p3 = UUID()
    let splitID1 = UUID()
    let splitID2 = UUID()

    var tree = SplitNode.leaf(paneID: p1)
    tree = tree.splitting(paneID: p1, axis: .horizontal, newPaneID: p2, splitID: splitID1)
    #expect(tree.allPaneIDs == [p1, p2])

    tree = tree.splitting(paneID: p2, axis: .vertical, newPaneID: p3, splitID: splitID2)
    #expect(tree.allPaneIDs == [p1, p2, p3])

    let swapped = tree.swapping(p1, p3)
    #expect(swapped.allPaneIDs == [p3, p2, p1])

    // Swapping missing ID or same ID is a no-op.
    #expect(swapped.swapping(p1, p1) == swapped)
    #expect(swapped.swapping(p1, UUID()) == swapped)

    // Ratio clamping
    let clampedLow = tree.updatingRatio(splitID: splitID1, ratio: 0.01)
    if case let .split(_, _, ratio, _, _) = clampedLow {
        #expect(ratio == SplitNode.minRatio)
    } else {
        Issue.record("Expected split node")
    }
    let clampedHigh = tree.updatingRatio(splitID: splitID1, ratio: 0.99)
    if case let .split(_, _, ratio, _, _) = clampedHigh {
        #expect(ratio == SplitNode.maxRatio)
    } else {
        Issue.record("Expected split node")
    }

    // Removing collapses parent split and promotes sibling.
    let removed = tree.removing(paneID: p2)
    #expect(removed?.allPaneIDs == [p1, p3])
    #expect(SplitNode.leaf(paneID: p1).removing(paneID: p1) == nil)
}

@Test func quadLayoutReusesExistingAndCreatesMissing() {
    let p1 = UUID()
    let p2 = UUID()
    let quad = SplitNode.quadLayout(existingPaneIDs: [p1, p2])
    #expect(quad.createdIDs.count == 2)
    #expect(quad.node.allPaneIDs.count == 4)
    #expect(Array(quad.node.allPaneIDs.prefix(2)) == [p1, p2])
    #expect(Array(quad.node.allPaneIDs.suffix(2)) == quad.createdIDs)
}

@Test func splitLayoutGeometryAndZoom() {
    let p1 = UUID()
    let p2 = UUID()
    let p3 = UUID()
    let p4 = UUID()
    let quad = SplitNode.quadLayout(existingPaneIDs: [p1, p2, p3, p4]).node
    let bounds = CGRect(x: 0, y: 0, width: 1006, height: 606)

    let layout = SplitLayoutGeometry.compute(node: quad, in: bounds, gap: 6)
    #expect(layout.paneRects.count == 4)
    #expect(layout.dividers.count == 3)

    #expect(layout.paneRects[p1] == CGRect(x: 0, y: 0, width: 500, height: 300))
    #expect(layout.paneRects[p2] == CGRect(x: 506, y: 0, width: 500, height: 300))
    #expect(layout.paneRects[p3] == CGRect(x: 0, y: 306, width: 500, height: 300))
    #expect(layout.paneRects[p4] == CGRect(x: 506, y: 306, width: 500, height: 300))

    #expect(SplitLayoutGeometry.hitTestPane(at: CGPoint(x: 550, y: 400), in: layout.paneRects, excluding: p1) == p4)
    #expect(SplitLayoutGeometry.hitTestPane(at: CGPoint(x: 100, y: 100), in: layout.paneRects, excluding: p1) == nil)

    // Adjacent navigation
    #expect(SplitNode.adjacentPane(from: p1, direction: .right, rects: layout.paneRects) == p2)
    #expect(SplitNode.adjacentPane(from: p1, direction: .down, rects: layout.paneRects) == p3)
    #expect(SplitNode.adjacentPane(from: p4, direction: .left, rects: layout.paneRects) == p3)
    #expect(SplitNode.adjacentPane(from: p4, direction: .up, rects: layout.paneRects) == p2)

    // Zoom mode fills bounds and hides dividers.
    let zoomed = SplitLayoutGeometry.compute(node: quad, in: bounds, gap: 6, zoomedPaneID: p3)
    #expect(zoomed.paneRects[p3] == bounds)
    #expect(zoomed.dividers.isEmpty)
    #expect(zoomed.paneRects[p1] == layout.paneRects[p1])
}

@Test func breadcrumbSegmentsAndResolver() {
    let home = URL(fileURLWithPath: "/Users/alice", isDirectory: true)
    let dev = URL(fileURLWithPath: "/Users/alice/Developer/dotfiles", isDirectory: true)
    let homeSegs = BreadcrumbBuilder.segments(for: dev, homeDirectory: home, bootVolumeName: "Macintosh HD")
    #expect(homeSegs.map(\.title) == ["~", "Developer", "dotfiles"])
    #expect(homeSegs[0].isHome)

    let rootSegs = BreadcrumbBuilder.segments(
        for: URL(fileURLWithPath: "/Applications/Utilities", isDirectory: true),
        homeDirectory: home,
        bootVolumeName: "Macintosh HD"
    )
    #expect(rootSegs.map(\.title) == ["Macintosh HD", "Applications", "Utilities"])
    #expect(rootSegs[0].isSystemRoot)

    let trashSegs = BreadcrumbBuilder.segments(
        for: home.appendingPathComponent(".Trash", isDirectory: true),
        homeDirectory: home,
        bootVolumeName: "Macintosh HD"
    )
    #expect(trashSegs.map(\.title) == ["Trash"])

    #expect(PathResolver.resolve(input: "~/Notes", relativeTo: dev, homeDirectory: home).path == "/Users/alice/Notes")
    #expect(PathResolver.resolve(input: "../other", relativeTo: dev, homeDirectory: home).path == "/Users/alice/Developer/other")
    #expect(PathResolver.resolve(input: "/tmp/", relativeTo: dev, homeDirectory: home).path == "/tmp")
}

@Test func cloudDiscoveryFavoritesAndFileTree() throws {
    let fm = FileManager.default
    let tempRoot = fm.temporaryDirectory.appendingPathComponent("FilesCoreTests-\(UUID().uuidString)")
    try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tempRoot) }

    let fakeHome = tempRoot.appendingPathComponent("home", isDirectory: true)
    let iCloud = fakeHome.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
    let oneDrive = fakeHome.appendingPathComponent("Library/CloudStorage/OneDrive-Personal", isDirectory: true)
    let gDrive = fakeHome.appendingPathComponent("Library/CloudStorage/GoogleDrive-test@example.com", isDirectory: true)
    let workDir = fakeHome.appendingPathComponent("Work", isDirectory: true)
    try fm.createDirectory(at: iCloud, withIntermediateDirectories: true)
    try fm.createDirectory(at: oneDrive, withIntermediateDirectories: true)
    try fm.createDirectory(at: gDrive, withIntermediateDirectories: true)
    try fm.createDirectory(at: workDir, withIntermediateDirectories: true)

    let providers = CloudStorageDiscovery.discover(homeDirectory: fakeHome, fileManager: fm)
    #expect(providers.map(\.name) == ["iCloud Drive", "Google Drive", "OneDrive"])

    // State store persistence & favorites reorder/add/remove
    let stateURL = tempRoot.appendingPathComponent("config/files/state.json")
    let store = FilesStateStore(stateFileURL: stateURL)
    var state = store.load(homeDirectory: fakeHome, fileManager: fm)
    let addedWork = state.addFavorite(url: workDir, customName: "Work")
    #expect(addedWork)
    let addedWorkAgain = state.addFavorite(url: workDir, customName: "Work")
    #expect(!addedWorkAgain)
    let addedOneDrive = state.addFavorite(url: oneDrive, customName: "OneDrive")
    #expect(addedOneDrive)
    let workID = try #require(state.favorites.first(where: { $0.customName == "Work" })?.id)
    let homeID = state.favorites[0].id
    state.moveFavorite(id: workID, before: homeID)
    #expect(state.favorites[0].id == workID)
    try store.save(state)

    let reloaded = store.load(homeDirectory: fakeHome, fileManager: fm)
    #expect(reloaded == state)

    // FileTreeService create/list/flatten/rename/duplicate/copy/move
    let subA = try FileTreeService.createFolder(in: workDir, name: "Alpha")
    _ = try FileTreeService.createFolder(in: workDir, name: "Beta")
    let filePath = workDir.appendingPathComponent("notes.txt")
    try "hello world".write(to: filePath, atomically: true, encoding: .utf8)
    let nestedFile = subA.appendingPathComponent("inside.md")
    try "# inside".write(to: nestedFile, atomically: true, encoding: .utf8)

    let rootEntries = try FileTreeService.listDirectory(workDir, includeHidden: false, sortKey: .name, ascending: true, foldersFirst: true)
    #expect(rootEntries.map(\.name) == ["Alpha", "Beta", "notes.txt"])

    let alphaEntries = try FileTreeService.listDirectory(subA)
    let rows = FileTreeService.flattenTree(
        rootEntries: rootEntries,
        childrenByPath: [FileEntry.standardize(subA).path: alphaEntries],
        expandedPaths: [FileEntry.standardize(subA).path],
        loadingPaths: []
    )
    #expect(rows.map(\.entry.name) == ["Alpha", "inside.md", "Beta", "notes.txt"])
    #expect(rows[1].depth == 1)

    // Filter query preserves matching ancestor chain
    let filtered = FileTreeService.flattenTree(
        rootEntries: rootEntries,
        childrenByPath: [FileEntry.standardize(subA).path: alphaEntries],
        expandedPaths: [FileEntry.standardize(subA).path],
        loadingPaths: [],
        filterQuery: "inside"
    )
    #expect(filtered.map(\.entry.name) == ["Alpha", "inside.md"])

    let renamed = try FileTreeService.renameItem(at: filePath, to: "renamed.txt")
    #expect(renamed.lastPathComponent == "renamed.txt")

    let duplicated = try FileTreeService.duplicateItems([renamed])
    #expect(duplicated.first?.lastPathComponent == "renamed copy.txt")

    let moved = try FileTreeService.moveItems(duplicated, to: subA)
    #expect(fm.fileExists(atPath: moved[0].path))

    // Symlink target & broken symlink detection
    let goodLink = workDir.appendingPathComponent("link-to-renamed.txt")
    try fm.createSymbolicLink(at: goodLink, withDestinationURL: renamed)
    let brokenLink = workDir.appendingPathComponent("broken-link")
    try fm.createSymbolicLink(atPath: brokenLink.path, withDestinationPath: "/nonexistent/path/target.txt")

    let entriesWithLinks = try FileTreeService.listDirectory(workDir, includeHidden: false, sortKey: .name, ascending: true, foldersFirst: true)
    let goodEntry = try #require(entriesWithLinks.first(where: { $0.name == "link-to-renamed.txt" }))
    #expect(goodEntry.isSymlink)
    #expect(!goodEntry.isBrokenSymlink)
    #expect(goodEntry.symlinkTarget == renamed.path)
    #expect(goodEntry.displaySymlinkTarget(homeDirectory: fakeHome)?.hasPrefix("~/") == true)

    let brokenEntry = try #require(entriesWithLinks.first(where: { $0.name == "broken-link" }))
    #expect(brokenEntry.isSymlink)
    #expect(brokenEntry.isBrokenSymlink)
    #expect(brokenEntry.symlinkTarget == "/nonexistent/path/target.txt")

    // Directory symlink expansion & listing
    let dirSymlink = workDir.appendingPathComponent("link-to-alpha")
    try fm.createSymbolicLink(at: dirSymlink, withDestinationURL: subA)
    let entriesWithDirLink = try FileTreeService.listDirectory(workDir, includeHidden: false, sortKey: .name, ascending: true, foldersFirst: true)
    let dirLinkEntry = try #require(entriesWithDirLink.first(where: { $0.name == "link-to-alpha" }))
    #expect(dirLinkEntry.isSymlink)
    #expect(dirLinkEntry.isDirectory)
    #expect(dirLinkEntry.isExpandable)

    let dirLinkChildren = try FileTreeService.listDirectory(dirSymlink)
    #expect(dirLinkChildren.map(\.name) == ["inside.md", "renamed copy.txt"])
    #expect(dirLinkChildren[0].url.path == dirSymlink.appendingPathComponent("inside.md").path)

    let expandedRows = FileTreeService.flattenTree(
        rootEntries: entriesWithDirLink,
        childrenByPath: [dirLinkEntry.id: dirLinkChildren],
        expandedPaths: [dirLinkEntry.id],
        loadingPaths: []
    )
    let linkRowIndex = try #require(expandedRows.firstIndex(where: { $0.id == dirLinkEntry.id }))
    #expect(expandedRows[linkRowIndex + 1].entry.name == "inside.md")
    #expect(expandedRows[linkRowIndex + 1].depth == 1)

    // Recursive search (nested, hidden toggle, maxResults, directory symlink)
    let hiddenFile = subA.appendingPathComponent(".secret-inside")
    try "hidden".write(to: hiddenFile, atomically: true, encoding: .utf8)

    let normalSearch = FileTreeService.searchRecursive(in: workDir, query: "inside", includeHidden: false)
    #expect(!normalSearch.reachedLimit)
    #expect(normalSearch.entries.map(\.name) == ["inside.md"])
    #expect(normalSearch.entries[0].url.path == nestedFile.path)

    let hiddenSearch = FileTreeService.searchRecursive(in: workDir, query: "inside", includeHidden: true)
    #expect(hiddenSearch.entries.map(\.name).contains(".secret-inside"))

    let limitedSearch = FileTreeService.searchRecursive(in: workDir, query: "a", includeHidden: false, maxResults: 1)
    #expect(limitedSearch.entries.count == 1)
    #expect(limitedSearch.reachedLimit)

    let symlinkSearch = FileTreeService.searchRecursive(in: dirSymlink, query: "inside", includeHidden: false)
    #expect(symlinkSearch.entries.map(\.name) == ["inside.md"])
    #expect(symlinkSearch.entries[0].url.path == dirSymlink.appendingPathComponent("inside.md").path)

    // SavedNetworkShare persistence & backwards-compatible decoding without savedNetworkShares
    let addedShare = state.addSavedNetworkShare(name: "NAS Media", address: "smb://nas.local/media/")
    #expect(addedShare)
    let addedShareDup = state.addSavedNetworkShare(name: "Dup", address: "smb://nas.local/media")
    #expect(!addedShareDup)
    #expect(state.savedNetworkShares.first?.address == "smb://nas.local/media")
    try store.save(state)
    let reloadedWithShares = store.load(homeDirectory: fakeHome, fileManager: fm)
    #expect(reloadedWithShares.savedNetworkShares.count == 1)
    #expect(reloadedWithShares.savedNetworkShares.first?.name == "NAS Media")

    let legacyJSON = """
    {
      "favorites": [],
      "showHiddenFiles": true,
      "sortKey": "name",
      "sortAscending": true,
      "foldersFirst": true,
      "sidebarVisible": true,
      "sidebarWidth": 240
    }
    """.data(using: .utf8)!
    let decodedLegacy = try JSONDecoder().decode(FilesPersistedState.self, from: legacyJSON)
    #expect(decodedLegacy.savedNetworkShares.isEmpty)
    #expect(decodedLegacy.showHiddenFiles)
}

@MainActor
@Test func filesValidationPathErrorAndPasswordWipe() throws {
    let fm = FileManager.default
    let tempRoot = fm.temporaryDirectory.appendingPathComponent("FilesUIValidation-\(UUID().uuidString)")
    try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tempRoot) }

    let stateStore = FilesStateStore(stateFileURL: tempRoot.appendingPathComponent("state.json"))
    let store = WorkspaceStore(initialLocation: tempRoot, stateStore: stateStore)

    // New folder validation
    store.newFolderDraft = "   "
    #expect(store.newFolderValidationError != nil)
    store.newFolderDraft = "."
    #expect(store.newFolderValidationError != nil)
    store.newFolderDraft = ".."
    #expect(store.newFolderValidationError != nil)
    store.newFolderDraft = "bad/name"
    #expect(store.newFolderValidationError != nil)
    store.newFolderDraft = "bad:name"
    #expect(store.newFolderValidationError != nil)
    store.newFolderDraft = "Valid Folder"
    #expect(store.newFolderValidationError == nil)

    // FileTreeService rejects "." and ".." for createFolder and renameItem
    #expect(throws: FileOperationError.self) {
        try FileTreeService.createFolder(in: tempRoot, name: ".")
    }
    #expect(throws: FileOperationError.self) {
        try FileTreeService.createFolder(in: tempRoot, name: "..")
    }
    let sampleFile = tempRoot.appendingPathComponent("sample.txt")
    try "hi".write(to: sampleFile, atomically: true, encoding: .utf8)
    #expect(throws: FileOperationError.self) {
        try FileTreeService.renameItem(at: sampleFile, to: ".")
    }
    #expect(throws: FileOperationError.self) {
        try FileTreeService.renameItem(at: sampleFile, to: "..")
    }

    // Mount share validation and password wipe on dismiss
    store.presentMountShareSheet()
    #expect(store.mountShareValidationError != nil) // bare "smb://"
    store.connectToServerDraft = "ftp://example.com/share"
    #expect(store.mountShareValidationError != nil)
    store.connectToServerDraft = "smb://nas.local/media"
    #expect(store.mountShareValidationError == nil)
    store.mountSharePasswordDraft = "secret-passphrase"
    store.dismissMountShareSheet()
    #expect(store.connectToServerPromptOpen == false)
    #expect(store.mountSharePasswordDraft.isEmpty)

    // Persistent path bar error message
    let pane = store.activePane
    pane.beginPathEditing()
    pane.pathDraft = tempRoot.appendingPathComponent("does-not-exist").path
    pane.commitPathEditing()
    #expect(pane.pathError == true)
    #expect(pane.pathErrorMessage != nil)
    pane.pathDraft = tempRoot.path
    #expect(pane.pathError == false)
    #expect(pane.pathErrorMessage == nil)
}

private func makeTestRows(names: [String], dir: URL = URL(fileURLWithPath: "/tmp/test-files", isDirectory: true)) -> [VisibleTreeRow] {
    names.map { name in
        let entry = FileEntry(
            url: dir.appendingPathComponent(name),
            name: name,
            isDirectory: false
        )
        return VisibleTreeRow(
            entry: entry,
            depth: 0,
            isExpanded: false,
            isLoading: false,
            ancestorHasMoreSiblings: []
        )
    }
}

@MainActor
@Test func tabModelShiftClickRangeSelection() {
    let tab = TabModel(location: .directory(URL(fileURLWithPath: "/tmp/test-files", isDirectory: true)), store: nil)
    let rows = makeTestRows(names: ["a.txt", "b.txt", "c.txt", "d.txt", "e.txt"])
    tab.visibleRows = rows
    let ids = rows.map(\.id)

    let initialScrollToken = tab.scrollTargetToken

    // Plain click row 1
    tab.select(id: ids[1], extending: false, range: false)
    #expect(tab.selectedIDs == [ids[1]])
    #expect(tab.selectionAnchorID == ids[1])
    #expect(tab.lastSelectedID == ids[1])
    #expect(tab.scrollTargetToken == initialScrollToken) // Mouse click must not jump scroll view

    // Shift+Click row 3 -> contiguous range [1...3], anchor stays at 1, cursor moves to 3
    tab.select(id: ids[3], extending: false, range: true)
    #expect(tab.selectedIDs == Set(ids[1...3]))
    #expect(tab.selectionAnchorID == ids[1])
    #expect(tab.lastSelectedID == ids[3])

    // Shift+Click row 4 -> extends to [1...4], anchor stays at 1, cursor moves to 4
    tab.select(id: ids[4], extending: false, range: true)
    #expect(tab.selectedIDs == Set(ids[1...4]))
    #expect(tab.selectionAnchorID == ids[1])
    #expect(tab.lastSelectedID == ids[4])

    // Shift+Click row 2 -> shrinks to [1...2], anchor stays at 1, cursor moves to 2
    tab.select(id: ids[2], extending: false, range: true)
    #expect(tab.selectedIDs == Set(ids[1...2]))
    #expect(tab.selectionAnchorID == ids[1])
    #expect(tab.lastSelectedID == ids[2])

    // Shift+Click row 0 -> reverses above anchor to [0...1], anchor stays at 1, cursor moves to 0
    tab.select(id: ids[0], extending: false, range: true)
    #expect(tab.selectedIDs == Set(ids[0...1]))
    #expect(tab.selectionAnchorID == ids[1])
    #expect(tab.lastSelectedID == ids[0])

    // Cmd+Click row 4 -> adds row 4, updates anchor & cursor to 4
    tab.select(id: ids[4], extending: true, range: false)
    #expect(tab.selectedIDs == [ids[0], ids[1], ids[4]])
    #expect(tab.selectionAnchorID == ids[4])
    #expect(tab.lastSelectedID == ids[4])

    // Cmd+Shift+Click row 2 -> unions [2...4] with existing {0, 1, 4}
    tab.select(id: ids[2], extending: true, range: true)
    #expect(tab.selectedIDs == Set(ids[0...4]))
    #expect(tab.selectionAnchorID == ids[4])
    #expect(tab.lastSelectedID == ids[2])

    // Stale anchor falls back to valid cursor / first selected
    tab.selectedIDs = [ids[1]]
    tab.selectionAnchorID = "/tmp/test-files/deleted.txt"
    tab.lastSelectedID = "/tmp/test-files/deleted.txt"
    tab.select(id: ids[3], extending: false, range: true)
    #expect(tab.selectedIDs == Set(ids[1...3]))
    #expect(tab.selectionAnchorID == ids[1])
    #expect(tab.lastSelectedID == ids[3])

    // Shift+Click with empty selection selects the clicked row
    tab.clearSelection()
    #expect(tab.selectedIDs.isEmpty)
    #expect(tab.selectionAnchorID == nil)
    #expect(tab.lastSelectedID == nil)
    tab.select(id: ids[2], extending: false, range: true)
    #expect(tab.selectedIDs == [ids[2]])
    #expect(tab.selectionAnchorID == ids[2])
    #expect(tab.lastSelectedID == ids[2])
}

@MainActor
@Test func tabModelShiftArrowMultiSelection() {
    let tab = TabModel(location: .directory(URL(fileURLWithPath: "/tmp/test-files", isDirectory: true)), store: nil)
    let rows = makeTestRows(names: ["a.txt", "b.txt", "c.txt", "d.txt", "e.txt"])
    tab.visibleRows = rows
    let ids = rows.map(\.id)

    tab.select(id: ids[1], extending: false, range: false)
    let tokenBefore = tab.scrollTargetToken

    // Shift+Down 1st, 2nd, 3rd times must advance step by step (previously stuck at [1, 2])
    tab.moveSelection(delta: 1, extending: true)
    #expect(tab.selectedIDs == Set(ids[1...2]))
    #expect(tab.selectionAnchorID == ids[1])
    #expect(tab.lastSelectedID == ids[2])
    #expect(tab.scrollTargetID == ids[2])
    #expect(tab.scrollTargetToken == tokenBefore + 1)

    tab.moveSelection(delta: 1, extending: true)
    #expect(tab.selectedIDs == Set(ids[1...3]))
    #expect(tab.selectionAnchorID == ids[1])
    #expect(tab.lastSelectedID == ids[3])

    tab.moveSelection(delta: 1, extending: true)
    #expect(tab.selectedIDs == Set(ids[1...4]))
    #expect(tab.selectionAnchorID == ids[1])
    #expect(tab.lastSelectedID == ids[4])

    // Shift+Up must shrink the selection back toward the anchor
    tab.moveSelection(delta: -1, extending: true)
    #expect(tab.selectedIDs == Set(ids[1...3]))
    #expect(tab.selectionAnchorID == ids[1])
    #expect(tab.lastSelectedID == ids[3])

    // Reversing past anchor selects upward
    tab.moveSelection(delta: -1, extending: true)
    tab.moveSelection(delta: -1, extending: true)
    #expect(tab.selectedIDs == [ids[1]])
    tab.moveSelection(delta: -1, extending: true)
    #expect(tab.selectedIDs == Set(ids[0...1]))
    #expect(tab.selectionAnchorID == ids[1])
    #expect(tab.lastSelectedID == ids[0])

    // Plain Down resets range to single item
    tab.moveSelection(delta: 1, extending: false)
    #expect(tab.selectedIDs == [ids[1]])
    #expect(tab.selectionAnchorID == ids[1])
    #expect(tab.lastSelectedID == ids[1])

    // From empty selection, Shift+Down selects first row, Shift+Up selects last row
    tab.clearSelection()
    tab.moveSelection(delta: 1, extending: true)
    #expect(tab.selectedIDs == [ids[0]])
    #expect(tab.selectionAnchorID == ids[0])
    #expect(tab.lastSelectedID == ids[0])

    tab.clearSelection()
    tab.moveSelection(delta: -1, extending: true)
    #expect(tab.selectedIDs == [ids[4]])
    #expect(tab.selectionAnchorID == ids[4])
    #expect(tab.lastSelectedID == ids[4])

    // Select All sets anchor & cursor so Shift+Up shrinks cleanly
    tab.clearSelection()
    tab.selectAll()
    #expect(tab.selectedIDs == Set(ids))
    #expect(tab.selectionAnchorID == ids[0])
    #expect(tab.lastSelectedID == ids[4])
    tab.moveSelection(delta: -1, extending: true)
    #expect(tab.selectedIDs == Set(ids[0...3]))
}

@Test func openWithResolverDeduplicatesDisambiguatesAndIntersects() {
    let obsidian = OpenWithCandidate(
        url: URL(fileURLWithPath: "/Applications/Obsidian.app"),
        displayName: "Obsidian.app",
        bundleIdentifier: "md.obsidian",
        shortVersion: "1.8.0"
    )
    let textEdit = OpenWithCandidate(
        url: URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
        displayName: "TextEdit.app",
        bundleIdentifier: "com.apple.TextEdit",
        shortVersion: "1.20"
    )
    let editorInstalled = OpenWithCandidate(
        url: URL(fileURLWithPath: "/Applications/Editor.app"),
        displayName: "Editor.app",
        bundleIdentifier: "com.dotfiles.editor",
        shortVersion: "0.1.0"
    )
    let editorDevBuild = OpenWithCandidate(
        url: URL(fileURLWithPath: "/Users/alice/Developer/dotfiles/apps/Editor/build/Editor.app"),
        displayName: "Editor.app",
        bundleIdentifier: "com.dotfiles.editor",
        shortVersion: "0.1.0"
    )
    let vscodeStable = OpenWithCandidate(
        url: URL(fileURLWithPath: "/Applications/Visual Studio Code.app"),
        displayName: "Visual Studio Code",
        bundleIdentifier: "com.microsoft.VSCode",
        shortVersion: "1.96"
    )
    let vscodeAltVersion = OpenWithCandidate(
        url: URL(fileURLWithPath: "/Applications/Utilities/Visual Studio Code.app"),
        displayName: "Visual Studio Code",
        bundleIdentifier: "com.microsoft.VSCode",
        shortVersion: "1.97"
    )

    // Single file: promotes default, strips .app, deduplicates identical dev build in favor of /Applications,
    // disambiguates distinct versions with (version), and sorts others alphabetically.
    let single = OpenWithResolver.resolve(
        candidatesPerFile: [[editorDevBuild, textEdit, obsidian, editorInstalled, vscodeAltVersion, vscodeStable]],
        defaultAppURLsPerFile: [obsidian.url]
    )
    #expect(single.defaultApp?.url == obsidian.url)
    #expect(single.defaultApp?.menuTitle == "Obsidian")
    #expect(single.defaultApp?.isDefault == true)
    #expect(single.otherApps.map(\.url) == [
        editorInstalled.url,
        textEdit.url,
        vscodeStable.url,
        vscodeAltVersion.url
    ])
    #expect(single.otherApps.map(\.menuTitle) == [
        "Editor",
        "TextEdit",
        "Visual Studio Code (1.96)",
        "Visual Studio Code (1.97)"
    ])

    // Multi-file with shared default: intersects apps and preserves shared default
    let sharedDefault = OpenWithResolver.resolve(
        candidatesPerFile: [
            [obsidian, textEdit, editorInstalled],
            [textEdit, editorInstalled, vscodeStable]
        ],
        defaultAppURLsPerFile: [textEdit.url, textEdit.url]
    )
    #expect(sharedDefault.defaultApp?.url == textEdit.url)
    #expect(sharedDefault.otherApps.map(\.url) == [editorInstalled.url])

    // Multi-file with differing defaults: intersects apps, no single default promoted
    let differingDefaults = OpenWithResolver.resolve(
        candidatesPerFile: [
            [obsidian, textEdit, editorInstalled],
            [textEdit, editorInstalled, vscodeStable]
        ],
        defaultAppURLsPerFile: [obsidian.url, textEdit.url]
    )
    #expect(differingDefaults.defaultApp == nil)
    #expect(differingDefaults.otherApps.map(\.url) == [editorInstalled.url, textEdit.url])

    // Multi-file with disjoint handlers: empty resolution
    let disjoint = OpenWithResolver.resolve(
        candidatesPerFile: [[obsidian], [vscodeStable]],
        defaultAppURLsPerFile: [obsidian.url, vscodeStable.url]
    )
    #expect(disjoint.isEmpty)
}

@MainActor
@Test func contextMenuOpenWithIsLazyAndFilesOnly() throws {
    let fm = FileManager.default
    let tempRoot = fm.temporaryDirectory.appendingPathComponent("FilesOpenWithMenu-\(UUID().uuidString)")
    try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tempRoot) }

    let fileURL = tempRoot.appendingPathComponent("readme.md")
    try "# hi".write(to: fileURL, atomically: true, encoding: .utf8)
    let folderURL = tempRoot.appendingPathComponent("Docs", isDirectory: true)
    try fm.createDirectory(at: folderURL, withIntermediateDirectories: true)
    let packageURL = tempRoot.appendingPathComponent("Demo.rtfd", isDirectory: true)
    try fm.createDirectory(at: packageURL, withIntermediateDirectories: true)

    let stateStore = FilesStateStore(stateFileURL: tempRoot.appendingPathComponent("state.json"))
    let store = WorkspaceStore(initialLocation: tempRoot, stateStore: stateStore)
    let pane = store.activePane
    let tab = pane.activeTab

    let fileEntry = FileEntry(url: fileURL, name: "readme.md", isDirectory: false)
    let folderEntry = FileEntry(url: folderURL, name: "Docs", isDirectory: true, isPackage: false)
    let packageEntry = FileEntry(url: packageURL, name: "Demo.rtfd", isDirectory: true, isPackage: true)
    tab.visibleRows = [
        VisibleTreeRow(entry: folderEntry, depth: 0, isExpanded: false, isLoading: false, ancestorHasMoreSiblings: []),
        VisibleTreeRow(entry: fileEntry, depth: 0, isExpanded: false, isLoading: false, ancestorHasMoreSiblings: []),
        VisibleTreeRow(entry: packageEntry, depth: 0, isExpanded: false, isLoading: false, ancestorHasMoreSiblings: [])
    ]

    var resolverCalls = 0
    let fakeDefault = OpenWithApp(
        url: URL(fileURLWithPath: "/Applications/Obsidian.app"),
        displayName: "Obsidian",
        menuTitle: "Obsidian",
        isDefault: true
    )
    let fakeOther = OpenWithApp(
        url: URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
        displayName: "TextEdit",
        menuTitle: "TextEdit",
        isDefault: false
    )
    let stubResolve: @MainActor ([URL]) -> OpenWithResolution = { urls in
        resolverCalls += 1
        return OpenWithResolution(defaultApp: fakeDefault, otherApps: [fakeOther])
    }

    // 1. File row menu includes "Open With" right below "Open" and does NOT query LaunchServices until submenu opens
    let fileController = TreeContextMenuFactory.makeRowMenu(
        entry: fileEntry,
        store: store,
        pane: pane,
        tab: tab,
        openWithResolver: stubResolve
    )
    let fileTitles = fileController.menu.items.map(\.title)
    #expect(fileTitles.count >= 2)
    #expect(fileTitles[0] == "Open")
    #expect(fileTitles[1] == "Open With")
    #expect(resolverCalls == 0)

    let openWithSubmenu = try #require(fileController.menu.items[1].submenu)
    openWithSubmenu.delegate?.menuNeedsUpdate?(openWithSubmenu)
    #expect(resolverCalls == 1)

    let submenuTitles = openWithSubmenu.items.filter { !$0.isSeparatorItem }.map(\.title)
    #expect(submenuTitles == ["Obsidian (default)", "TextEdit", "Other…"])

    // 2. Folder row menu must NOT include "Open With"
    let folderController = TreeContextMenuFactory.makeRowMenu(
        entry: folderEntry,
        store: store,
        pane: pane,
        tab: tab,
        openWithResolver: stubResolve
    )
    #expect(!folderController.menu.items.map(\.title).contains("Open With"))
    #expect(folderController.menu.items.map(\.title).contains("Open in New Tab"))

    // 3. Package row menu includes BOTH "Open With" and "Show Package Contents"
    let packageController = TreeContextMenuFactory.makeRowMenu(
        entry: packageEntry,
        store: store,
        pane: pane,
        tab: tab,
        openWithResolver: { _ in OpenWithResolution(defaultApp: nil, otherApps: []) }
    )
    let pkgTitles = packageController.menu.items.map(\.title)
    #expect(pkgTitles.contains("Open With"))
    #expect(pkgTitles.contains("Show Package Contents"))

    // 4. Multi-selected files pass ALL selected non-folder URLs to Open With
    var multiCapturedURLs: [URL] = []
    tab.select(id: fileEntry.id, extending: false, range: false)
    tab.select(id: packageEntry.id, extending: false, range: true)
    #expect(tab.selectedIDs == [fileEntry.id, packageEntry.id])
    let multiController = TreeContextMenuFactory.makeRowMenu(
        entry: fileEntry,
        store: store,
        pane: pane,
        tab: tab,
        openWithResolver: { urls in
            multiCapturedURLs = urls
            return OpenWithResolution(defaultApp: fakeDefault, otherApps: [])
        }
    )
    let multiSubmenu = try #require(multiController.menu.items[1].submenu)
    multiSubmenu.delegate?.menuNeedsUpdate?(multiSubmenu)
    #expect(multiCapturedURLs == [fileEntry.url, packageEntry.url])
}

@MainActor
@Test func treeRowFrameRegistryHitTestingAndChevronZone() {
    let window = NSWindow(
        contentRect: NSRect(x: -5000, y: -5000, width: 400, height: 200),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
    )
    let container = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
    window.contentView = container

    let folderView = NSView(frame: NSRect(x: 0, y: 176, width: 400, height: 24))
    let fileView = NSView(frame: NSRect(x: 0, y: 152, width: 400, height: 24))
    container.addSubview(folderView)
    container.addSubview(fileView)

    let registry = TreeRowFrameRegistry()
    registry.register(id: "/tmp/folder", view: folderView, depth: 1, isExpandable: true, isSearchMode: false)
    registry.register(id: "/tmp/file.txt", view: fileView, depth: 0, isExpandable: false, isSearchMode: false)

    // depth=1 chevron sits at x = 8 + 16 = 24 .. 40
    #expect(registry.hitTest(windowPoint: NSPoint(x: 30, y: 188)) == .init(rowID: "/tmp/folder", isOnDisclosureChevron: true))
    #expect(registry.hitTest(windowPoint: NSPoint(x: 80, y: 188)) == .init(rowID: "/tmp/folder", isOnDisclosureChevron: false))

    // In search mode, disclosure chevrons are hidden
    registry.register(id: "/tmp/folder", view: folderView, depth: 1, isExpandable: true, isSearchMode: true)
    #expect(registry.hitTest(windowPoint: NSPoint(x: 30, y: 188)) == .init(rowID: "/tmp/folder", isOnDisclosureChevron: false))

    // File row never reports disclosure chevron
    #expect(registry.hitTest(windowPoint: NSPoint(x: 12, y: 164)) == .init(rowID: "/tmp/file.txt", isOnDisclosureChevron: false))

    // Empty space below rows returns nil
    #expect(registry.hitTest(windowPoint: NSPoint(x: 50, y: 40)) == nil)

    // Stale view unregister does not clobber a replacement view for the same row ID
    let replacementView = NSView(frame: NSRect(x: 0, y: 152, width: 400, height: 24))
    container.addSubview(replacementView)
    registry.register(id: "/tmp/file.txt", view: replacementView, depth: 0, isExpandable: false, isSearchMode: false)
    registry.unregister(id: "/tmp/file.txt", view: fileView)
    #expect(registry.hitTest(windowPoint: NSPoint(x: 50, y: 164)) == .init(rowID: "/tmp/file.txt", isOnDisclosureChevron: false))
}

@MainActor
@Test func treeBrowserViewEndToEndShiftAndCmdMouseSelection() throws {
    let fm = FileManager.default
    let tempRoot = fm.temporaryDirectory.appendingPathComponent("FilesShiftClickE2E-\(UUID().uuidString)")
    try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tempRoot) }

    let stateStore = FilesStateStore(stateFileURL: tempRoot.appendingPathComponent("state.json"))
    let store = WorkspaceStore(initialLocation: tempRoot, stateStore: stateStore)
    let pane = store.activePane
    let tab = pane.activeTab
    let rows = makeTestRows(names: ["01.txt", "02.txt", "03.txt", "04.txt", "05.txt"], dir: tempRoot)
    tab.isLoadingRoot = false
    tab.errorMessage = nil
    tab.visibleRows = rows
    let ids = rows.map(\.id)

    let theme = DotfilesThemeMonitor().palette
    let view = TreeBrowserView(
        store: store,
        pane: pane,
        tab: tab,
        theme: theme,
        paneWidth: 500,
        isInteractionEnabled: true
    )

    let window = NSWindow(
        contentRect: NSRect(x: -5000, y: -5000, width: 500, height: 320),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
    )
    let host = NSHostingView(rootView: view)
    host.frame = NSRect(x: 0, y: 0, width: 500, height: 320)
    window.contentView = host
    window.layoutIfNeeded()
    window.orderFront(nil)
    defer { window.orderOut(nil) }

    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.25))

    // Locate rows by probing y down the window using the live registry (avoiding hard-coded layout offsets)
    func windowPoint(forRowID id: String) -> NSPoint? {
        for y in stride(from: 310.0, through: 10.0, by: -4.0) {
            let pt = NSPoint(x: 120, y: y)
            if pane.rowRegistry.hitTest(windowPoint: pt)?.rowID == id {
                return pt
            }
        }
        return nil
    }

    let p0 = try #require(windowPoint(forRowID: ids[0]))
    let p2 = try #require(windowPoint(forRowID: ids[2]))
    let p4 = try #require(windowPoint(forRowID: ids[4]))

    var eventNumber = 1
    func sendMouseClick(at pt: NSPoint, modifiers: NSEvent.ModifierFlags) {
        let now = ProcessInfo.processInfo.systemUptime
        let down = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: pt,
            modifierFlags: modifiers,
            timestamp: now,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: eventNumber,
            clickCount: 1,
            pressure: 1.0
        )!
        eventNumber += 1
        let up = NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: pt,
            modifierFlags: modifiers,
            timestamp: now + 0.02,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: eventNumber,
            clickCount: 1,
            pressure: 0.0
        )!
        eventNumber += 1
        NSApp.sendEvent(down)
        NSApp.sendEvent(up)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    }

    // Plain click row 0
    sendMouseClick(at: p0, modifiers: [])
    #expect(tab.selectedIDs == [ids[0]])
    #expect(tab.selectionAnchorID == ids[0])
    #expect(tab.lastSelectedID == ids[0])

    // Shift+Click row 4 -> selects [0...4]
    sendMouseClick(at: p4, modifiers: [.shift])
    #expect(tab.selectedIDs == Set(ids[0...4]))
    #expect(tab.selectionAnchorID == ids[0])
    #expect(tab.lastSelectedID == ids[4])

    // Shift+Click row 2 -> shrinks to [0...2]
    sendMouseClick(at: p2, modifiers: [.shift])
    #expect(tab.selectedIDs == Set(ids[0...2]))
    #expect(tab.selectionAnchorID == ids[0])
    #expect(tab.lastSelectedID == ids[2])

    // Cmd+Click row 4 -> toggles row 4 on, keeping [0, 1, 2, 4]
    sendMouseClick(at: p4, modifiers: [.command])
    #expect(tab.selectedIDs == [ids[0], ids[1], ids[2], ids[4]])

    // Plain click on already-multi-selected row 2 preserves selection on mouseDown, collapses on mouseUp
    let tDown = ProcessInfo.processInfo.systemUptime
    let downMulti = NSEvent.mouseEvent(
        with: .leftMouseDown,
        location: p2,
        modifierFlags: [],
        timestamp: tDown,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: eventNumber,
        clickCount: 1,
        pressure: 1.0
    )!
    eventNumber += 1
    NSApp.sendEvent(downMulti)
    #expect(tab.selectedIDs == [ids[0], ids[1], ids[2], ids[4]])
    let upMulti = NSEvent.mouseEvent(
        with: .leftMouseUp,
        location: p2,
        modifierFlags: [],
        timestamp: tDown + 0.02,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: eventNumber,
        clickCount: 1,
        pressure: 0.0
    )!
    eventNumber += 1
    NSApp.sendEvent(upMulti)
    #expect(tab.selectedIDs == [ids[2]])

    // Plain click empty space below rows -> clears selection
    sendMouseClick(at: NSPoint(x: 120, y: 20), modifiers: [])
    #expect(tab.selectedIDs.isEmpty)
    #expect(tab.selectionAnchorID == nil)
    #expect(tab.lastSelectedID == nil)
}
