import CoreGraphics
import Foundation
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
