import CoreGraphics
import Foundation
import Testing
@testable import EditorCore
@testable import EditorUI

@Suite("EditorSplitTree")
struct EditorSplitTreeTests {
    @Test("Split, swap, zoom, and remove panes")
    func splitSwapZoomRemove() {
        let a = UUID()
        let b = UUID()
        let c = UUID()
        let split1 = UUID()
        let split2 = UUID()

        var tree = EditorSplitNode.leaf(paneID: a)
        tree = tree.splitting(paneID: a, axis: .horizontal, newPaneID: b, splitID: split1, ratio: 0.5)
        #expect(tree.allPaneIDs == [a, b])

        tree = tree.splitting(paneID: b, axis: .vertical, newPaneID: c, splitID: split2, ratio: 0.5)
        #expect(tree.allPaneIDs == [a, b, c])

        let bounds = CGRect(x: 0, y: 0, width: 1006, height: 606)
        let normal = EditorLayoutGeometry.compute(node: tree, in: bounds, gap: 6)
        #expect(normal.dividers.count == 2)
        #expect(normal.paneRects[a]?.width == 500)
        #expect(normal.paneRects[b]?.width == 500)
        #expect(normal.paneRects[b]?.height == 300)
        #expect(normal.paneRects[c]?.height == 300)

        let swapped = tree.swapping(a, c)
        #expect(swapped.allPaneIDs == [c, b, a])

        let zoomed = EditorLayoutGeometry.compute(node: tree, in: bounds, gap: 6, zoomedPaneID: b)
        #expect(zoomed.dividers.isEmpty)
        #expect(zoomed.paneRects[b] == bounds)

        let removed = tree.removing(paneID: b)
        #expect(removed?.allPaneIDs == [a, c])
    }

    @Test("Quad layout creates missing panes up to four")
    func quadLayout() {
        let existing = UUID()
        let result = EditorSplitNode.quadLayout(existingPaneIDs: [existing])
        #expect(result.createdIDs.count == 3)
        #expect(result.node.allPaneIDs.count == 4)
        #expect(result.node.allPaneIDs.first == existing)

        let bounds = CGRect(x: 0, y: 0, width: 806, height: 606)
        let layout = EditorLayoutGeometry.compute(node: result.node, in: bounds, gap: 6)
        #expect(layout.dividers.count == 3)
        #expect(layout.paneRects.count == 4)
    }

    @Test("Balanced layout arranges 0 through 5 panes evenly")
    func balancedLayout() {
        #expect(EditorSplitNode.balancedLayout(paneIDs: []) == nil)

        let p = (0..<5).map { _ in UUID() }

        let one = EditorSplitNode.balancedLayout(paneIDs: Array(p.prefix(1)))
        #expect(one?.allPaneIDs == Array(p.prefix(1)))

        let two = EditorSplitNode.balancedLayout(paneIDs: Array(p.prefix(2)))
        #expect(two?.allPaneIDs == Array(p.prefix(2)))
        if let two {
            let l = EditorLayoutGeometry.compute(node: two, in: CGRect(x: 0, y: 0, width: 606, height: 400), gap: 6)
            #expect(l.paneRects[p[0]]?.width == 300)
            #expect(l.paneRects[p[1]]?.width == 300)
        }

        let three = EditorSplitNode.balancedLayout(paneIDs: Array(p.prefix(3)))
        #expect(three?.allPaneIDs == Array(p.prefix(3)))
        if let three {
            let l = EditorLayoutGeometry.compute(node: three, in: CGRect(x: 0, y: 0, width: 912, height: 400), gap: 6)
            #expect(abs((l.paneRects[p[0]]?.width ?? 0) - 300) <= 2)
            #expect(abs((l.paneRects[p[1]]?.width ?? 0) - 300) <= 2)
            #expect(abs((l.paneRects[p[2]]?.width ?? 0) - 300) <= 2)
        }

        let four = EditorSplitNode.balancedLayout(paneIDs: Array(p.prefix(4)))
        #expect(four?.allPaneIDs == Array(p.prefix(4)))
        if let four {
            let l = EditorLayoutGeometry.compute(node: four, in: CGRect(x: 0, y: 0, width: 806, height: 606), gap: 6)
            #expect(l.dividers.count == 3)
            #expect(l.paneRects[p[0]]?.minY == 0)
            #expect(l.paneRects[p[1]]?.minY == 0)
            #expect(l.paneRects[p[2]]?.minY == 306)
            #expect(l.paneRects[p[3]]?.minY == 306)
        }

        let five = EditorSplitNode.balancedLayout(paneIDs: p)
        #expect(five?.allPaneIDs == p)
        if let five {
            let l = EditorLayoutGeometry.compute(node: five, in: CGRect(x: 0, y: 0, width: 912, height: 606), gap: 6)
            #expect(l.paneRects.count == 5)
            #expect(l.paneRects[p[0]]?.minY == 0)
            #expect(l.paneRects[p[1]]?.minY == 0)
            #expect(l.paneRects[p[2]]?.minY == 0)
            #expect(l.paneRects[p[3]]?.minY == 306)
            #expect(l.paneRects[p[4]]?.minY == 306)
        }
    }

    @Test("Adjacent pane navigation and ratio clamping")
    func navigationAndClamping() {
        #expect(EditorSplitNode.clampRatio(0.01) == EditorSplitNode.minRatio)
        #expect(EditorSplitNode.clampRatio(0.99) == EditorSplitNode.maxRatio)
        #expect(EditorSplitNode.clampRatio(.nan) == 0.5)

        let left = UUID()
        let right = UUID()
        let rects: [UUID: CGRect] = [
            left: CGRect(x: 0, y: 0, width: 300, height: 400),
            right: CGRect(x: 306, y: 0, width: 300, height: 400)
        ]
        #expect(EditorSplitNode.adjacentPane(from: left, direction: .right, rects: rects) == right)
        #expect(EditorSplitNode.adjacentPane(from: right, direction: .left, rects: rects) == left)
        #expect(EditorSplitNode.adjacentPane(from: left, direction: .up, rects: rects) == nil)
        #expect(EditorLayoutGeometry.hitTestPane(at: CGPoint(x: 350, y: 50), in: rects) == right)
    }
}

@Suite("SyntaxHighlighter")
struct SyntaxHighlighterTests {
    @Test("Detects languages by extension, filename, dotfile, and shebang")
    func languageDetection() {
        #expect(EditorLanguage.detect(filename: "main.swift") == .swift)
        #expect(EditorLanguage.detect(filename: "script.py") == .python)
        #expect(EditorLanguage.detect(filename: "app.tsx") == .typescript)
        #expect(EditorLanguage.detect(filename: "index.mjs") == .javascript)
        #expect(EditorLanguage.detect(filename: "run.zsh") == .shell)
        #expect(EditorLanguage.detect(filename: "lib.rs") == .rust)
        #expect(EditorLanguage.detect(filename: "server.go") == .go)
        #expect(EditorLanguage.detect(filename: "main.c") == .c)
        #expect(EditorLanguage.detect(filename: "engine.cpp") == .cpp)
        #expect(EditorLanguage.detect(filename: "App.java") == .java)
        #expect(EditorLanguage.detect(filename: "Main.kt") == .kotlin)
        #expect(EditorLanguage.detect(filename: "Program.cs") == .csharp)
        #expect(EditorLanguage.detect(filename: "app.rb") == .ruby)
        #expect(EditorLanguage.detect(filename: "index.php") == .php)
        #expect(EditorLanguage.detect(filename: "init.lua") == .lua)
        #expect(EditorLanguage.detect(filename: "query.sql") == .sql)
        #expect(EditorLanguage.detect(filename: "page.html") == .html)
        #expect(EditorLanguage.detect(filename: "styles.css") == .css)
        #expect(EditorLanguage.detect(filename: "data.json") == .json)
        #expect(EditorLanguage.detect(filename: "config.yaml") == .yaml)
        #expect(EditorLanguage.detect(filename: "Cargo.toml") == .toml)
        #expect(EditorLanguage.detect(filename: "README.md") == .markdown)
        #expect(EditorLanguage.detect(filename: "Dockerfile") == .dockerfile)
        #expect(EditorLanguage.detect(filename: "Dockerfile.prod") == .dockerfile)
        #expect(EditorLanguage.detect(filename: "Makefile") == .makefile)
        #expect(EditorLanguage.detect(filename: "main.tf") == .hcl)
        #expect(EditorLanguage.detect(filename: "schema.graphql") == .graphql)
        #expect(EditorLanguage.detect(filename: "api.proto") == .protobuf)
        #expect(EditorLanguage.detect(filename: ".zshrc") == .shell)
        #expect(EditorLanguage.detect(filename: ".gitconfig") == .toml)
        #expect(EditorLanguage.detect(filename: "Brewfile") == .ruby)
        #expect(EditorLanguage.detect(filename: "notes.txt") == .plainText)
        #expect(EditorLanguage.detect(filename: "tool", firstLine: "#!/usr/bin/env python3") == .python)
        #expect(EditorLanguage.detect(filename: "tool", firstLine: "#!/bin/bash") == .shell)
        #expect(EditorLanguage.detect(filename: "tool", firstLine: "#!/usr/bin/env node") == .javascript)
    }

    @Test("Highlights keywords, strings, and comments with comment/string winning precedence")
    func highlightPrecedence() {
        let code = """
        let title = "func fake()"
        // func commented()
        func greet() { return 42 }
        """
        let spans = SyntaxHighlighter.highlight(text: code, language: .swift)
        #expect(!spans.isEmpty)

        let ns = code as NSString
        func lastKind(of needle: String) -> SyntaxTokenKind? {
            let target = ns.range(of: needle)
            var found: SyntaxTokenKind?
            for span in spans {
                if span.range.location <= target.location &&
                    span.range.location + span.range.length >= target.location + target.length {
                    found = span.kind
                }
            }
            return found
        }

        #expect(lastKind(of: "let") == .keyword)
        #expect(lastKind(of: "func fake()") == .string)
        #expect(lastKind(of: "func commented()") == .comment)
        #expect(lastKind(of: "return") == .keyword)
        #expect(lastKind(of: "42") == .number)
    }

    @Test("Plain text returns no spans and text metrics compute line/column accurately")
    func plainTextAndMetrics() {
        #expect(SyntaxHighlighter.highlight(text: "func test() {}", language: .plainText).isEmpty)

        let sample = "abc\ndefg\nhi"
        #expect(EditorTextMetrics.lineCount(in: sample) == 3)
        #expect(EditorTextMetrics.lineCount(in: "") == 1)

        let pos0 = EditorTextMetrics.lineAndColumn(in: sample, utf16Offset: 0)
        #expect(pos0.line == 1 && pos0.column == 1)

        let pos4 = EditorTextMetrics.lineAndColumn(in: sample, utf16Offset: 4)
        #expect(pos4.line == 2 && pos4.column == 1)

        let pos10 = EditorTextMetrics.lineAndColumn(in: sample, utf16Offset: 10)
        #expect(pos10.line == 3 && pos10.column == 2)
    }
}

@Suite("EditorFileTree")
struct EditorFileTreeTests {
    @Test("Lists directory symlinks as expandable and preserves logical paths")
    func directorySymlinkExpansion() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("editor-tree-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tmp) }

        let realDir = tmp.appendingPathComponent("real", isDirectory: true)
        let innerFile = realDir.appendingPathComponent("hello.swift")
        let linkDir = tmp.appendingPathComponent("link-to-real", isDirectory: false)
        let brokenLink = tmp.appendingPathComponent("broken-link", isDirectory: false)

        try fm.createDirectory(at: realDir, withIntermediateDirectories: true)
        try "print(1)\n".write(to: innerFile, atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: linkDir, withDestinationURL: realDir)
        try fm.createSymbolicLink(at: brokenLink, withDestinationURL: tmp.appendingPathComponent("missing"))

        let entries = try EditorFileTreeService.listDirectory(tmp)
        let linkNode = try #require(entries.first { $0.name == "link-to-real" })
        #expect(linkNode.isSymlink)
        #expect(linkNode.isDirectory)
        #expect(linkNode.isExpandable)
        #expect(!linkNode.isBrokenSymlink)

        let brokenNode = try #require(entries.first { $0.name == "broken-link" })
        #expect(brokenNode.isSymlink)
        #expect(brokenNode.isBrokenSymlink)

        let insideLink = try EditorFileTreeService.listDirectory(linkNode.url)
        let nestedFile = try #require(insideLink.first { $0.name == "hello.swift" })
        #expect(nestedFile.url.path == linkDir.appendingPathComponent("hello.swift").standardizedFileURL.path)
    }

    @Test("Computes ancestor paths for sidebar auto-reveal")
    func ancestorPaths() {
        let root = URL(fileURLWithPath: "/Users/test/project", isDirectory: true)
        let file = URL(fileURLWithPath: "/Users/test/project/Sources/App/main.swift", isDirectory: false)
        let ancestors = EditorFileTreeService.ancestorPaths(from: root, to: file)
        #expect(ancestors == [
            "/Users/test/project/Sources",
            "/Users/test/project/Sources/App"
        ])

        let outside = URL(fileURLWithPath: "/tmp/other.txt", isDirectory: false)
        #expect(EditorFileTreeService.ancestorPaths(from: root, to: outside).isEmpty)

        let directChild = URL(fileURLWithPath: "/Users/test/project/README.md", isDirectory: false)
        #expect(EditorFileTreeService.ancestorPaths(from: root, to: directChild).isEmpty)
    }
}

@Suite("EditorStateStore")
struct EditorStateStoreTests {
    @Test("Defaults to hidden sidebar and multi-pane open mode, round-trips state, and decodes legacy JSON")
    func stateRoundTrip() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("editor-state-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tmp) }

        let stateURL = tmp.appendingPathComponent("state.json")
        let store = EditorStateStore(stateFileURL: stateURL)
        let defaults = store.load()
        #expect(defaults.sidebarVisible == false)
        #expect(defaults.openFilesInPanes == true)

        let updated = EditorPersistedState(
            sidebarVisible: true,
            sidebarWidth: 280,
            showHiddenFiles: true,
            fontSize: 14,
            wordWrap: false,
            openFilesInPanes: false
        )
        try store.save(updated)
        #expect(store.load() == updated)

        // Legacy JSON lacking openFilesInPanes should default to multi-pane mode (true)
        let legacyJSON = #"{"fontSize":13,"showHiddenFiles":true,"sidebarVisible":true,"sidebarWidth":260,"wordWrap":false}"#
        try legacyJSON.write(to: stateURL, atomically: true, encoding: .utf8)
        let migrated = store.load()
        #expect(migrated.sidebarVisible == true)
        #expect(migrated.sidebarWidth == 260)
        #expect(migrated.showHiddenFiles == true)
        #expect(migrated.fontSize == 13)
        #expect(migrated.wordWrap == false)
        #expect(migrated.openFilesInPanes == true)
    }
}

@Suite("EditorSearch")
struct EditorSearchTests {
    @Test("Finds case-insensitive match ranges and handles empty input")
    func matchRanges() {
        #expect(EditorSearchService.matchRanges(in: "Hello world", query: "").isEmpty)
        #expect(EditorSearchService.matchRanges(in: "", query: "a").isEmpty)

        let ranges = EditorSearchService.matchRanges(in: "Foo bar FOO baz foo", query: "foo")
        #expect(ranges.count == 3)
        #expect(ranges[0] == NSRange(location: 0, length: 3))
        #expect(ranges[1] == NSRange(location: 8, length: 3))
        #expect(ranges[2] == NSRange(location: 16, length: 3))
    }

    @Test("Replaces a single match with index normalization and wrapping")
    func replaceSingle() throws {
        let first = try #require(EditorSearchService.replaceMatch(in: "one TWO two", query: "two", replacement: "2", matchIndex: 0))
        #expect(first.text == "one 2 two")
        #expect(first.remainingCount == 1)
        #expect(first.nextMatchIndex == 0)

        let wrapped = try #require(EditorSearchService.replaceMatch(in: "cat CAT dog", query: "cat", replacement: "fox", matchIndex: 5))
        #expect(wrapped.text == "cat fox dog")
        #expect(wrapped.remainingCount == 1)
        #expect(wrapped.nextMatchIndex == 0)

        #expect(EditorSearchService.replaceMatch(in: "abc", query: "xyz", replacement: "1", matchIndex: 0) == nil)
    }

    @Test("Replace All handles self-containing replacements safely")
    func replaceAll() {
        let doubled = EditorSearchService.replaceAll(in: "a-b-A", query: "a", replacement: "aa")
        #expect(doubled.text == "aa-b-aa")
        #expect(doubled.count == 2)

        let none = EditorSearchService.replaceAll(in: "hello", query: "zzz", replacement: "x")
        #expect(none.text == "hello")
        #expect(none.count == 0)
    }
}

@Suite("EditorSafetyAndMetrics")
struct EditorSafetyAndMetricsTests {
    @Test("Computes lineStartOffsets and O(log N) line numbers accurately")
    func lineStartOffsetsAndBinarySearch() {
        let sample = "alpha\nbeta\ngamma\n"
        let starts = EditorTextMetrics.lineStartOffsets(in: sample)
        #expect(starts == [0, 6, 11, 17])
        #expect(EditorTextMetrics.lineNumber(atUTF16Offset: 0, inLineStarts: starts) == 1)
        #expect(EditorTextMetrics.lineNumber(atUTF16Offset: 5, inLineStarts: starts) == 1)
        #expect(EditorTextMetrics.lineNumber(atUTF16Offset: 6, inLineStarts: starts) == 2)
        #expect(EditorTextMetrics.lineNumber(atUTF16Offset: 10, inLineStarts: starts) == 2)
        #expect(EditorTextMetrics.lineNumber(atUTF16Offset: 11, inLineStarts: starts) == 3)
        #expect(EditorTextMetrics.lineNumber(atUTF16Offset: 17, inLineStarts: starts) == 4)
    }

    @MainActor
    @Test("Dirty-close guard protects unsaved edits on closeTab and closePane")
    func dirtyCloseGuard() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("editor-guard-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let stateStore = EditorStateStore(stateFileURL: tmp.appendingPathComponent("state.json"))
        try stateStore.save(EditorPersistedState(openFilesInPanes: false))

        let store = EditorWorkspaceStore(stateStore: stateStore)
        let firstPane = store.activePane
        let dirtyTab = firstPane.activeTab
        dirtyTab.text = "unsaved work"
        #expect(dirtyTab.isDirty)
        #expect(dirtyTab.lineCount == 1)

        // Closing dirty tab should set pendingCloseAction and preserve the tab
        store.closeTab(id: dirtyTab.id, in: firstPane.id)
        #expect(store.pendingCloseAction == .closeTab(tabID: dirtyTab.id, paneID: firstPane.id))
        #expect(firstPane.activeTab.text == "unsaved work")

        // Cancelling keeps the edits intact
        store.cancelPendingClose()
        #expect(store.pendingCloseAction == nil)
        #expect(firstPane.activeTab.text == "unsaved work")

        // Splitting and closing a dirty pane also triggers pendingCloseAction
        store.splitActivePane(axis: .horizontal)
        #expect(store.panes.count == 2)
        store.closePane(id: firstPane.id)
        #expect(store.pendingCloseAction == .closePane(paneID: firstPane.id))
        #expect(store.panes.count == 2)

        // Discarding executes the pending close
        store.discardPendingClose()
        #expect(store.pendingCloseAction == nil)
        #expect(store.panes.count == 1)
    }

    @MainActor
    @Test("Non-UTF-8 and unreadable files open read-only with explicit loadError and block saving")
    func utf8ReadErrorProtection() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("editor-utf8-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let binaryURL = tmp.appendingPathComponent("binary.dat")
        let invalidBytes = Data([0xFF, 0xFE, 0x00, 0x80, 0xC3, 0x28])
        try invalidBytes.write(to: binaryURL)

        let stateStore = EditorStateStore(stateFileURL: tmp.appendingPathComponent("state.json"))
        try stateStore.save(EditorPersistedState(openFilesInPanes: false))

        let store = EditorWorkspaceStore(initialFileURLs: [binaryURL], stateStore: stateStore)
        let tab = store.activePane.activeTab
        #expect(tab.isReadOnly)
        #expect(tab.loadError != nil)
        #expect(!tab.isDirty)
        #expect(store.writeTab(tab, to: binaryURL) == false)
        #expect(try Data(contentsOf: binaryURL) == invalidBytes)

        // EmbeddedEditorModel must also protect invalid UTF-8 files
        let embedded = EmbeddedEditorModel(targetDirectory: tmp, existingFileURL: binaryURL)
        #expect(embedded.isReadOnly)
        #expect(embedded.loadError != nil)
        #expect(!embedded.isDirty)
        #expect(embedded.save() == false)
        #expect(try Data(contentsOf: binaryURL) == invalidBytes)
    }

    @MainActor
    @Test("isLoading blocks saving and dot/dotdot filenames are rejected")
    func loadingSaveGuardAndDotFilenameValidation() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("editor-loading-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let targetURL = tmp.appendingPathComponent("large.txt")
        try "original-content".write(to: targetURL, atomically: true, encoding: .utf8)

        let stateStore = EditorStateStore(stateFileURL: tmp.appendingPathComponent("state.json"))
        try stateStore.save(EditorPersistedState(openFilesInPanes: false))
        let store = EditorWorkspaceStore(stateStore: stateStore)

        // While isLoading == true, writeTab must be blocked and disk file untouched
        let loadingTab = EditorTabModel(fileURL: targetURL, text: "", loadError: nil, isLoading: true)
        #expect(!loadingTab.isDirty)
        #expect(store.writeTab(loadingTab, to: targetURL) == false)
        #expect(try String(contentsOf: targetURL, encoding: .utf8) == "original-content")

        // EmbeddedEditorModel with isLoading == true must also block save()
        let embedded = EmbeddedEditorModel(targetDirectory: tmp, existingFileURL: targetURL)
        embedded.isLoading = true
        embedded.text = ""
        #expect(!embedded.isDirty)
        #expect(embedded.save() == false)
        #expect(try String(contentsOf: targetURL, encoding: .utf8) == "original-content")

        // Reject "." and ".." in EmbeddedEditorModel.save() and EditorWorkspaceStore.commitInlineSave(for:)
        let untitledEmbedded = EmbeddedEditorModel(targetDirectory: tmp)
        untitledEmbedded.filenameDraft = "."
        #expect(untitledEmbedded.save() == false)
        #expect(untitledEmbedded.errorMessage != nil)
        untitledEmbedded.filenameDraft = ".."
        #expect(untitledEmbedded.save() == false)
        #expect(untitledEmbedded.errorMessage != nil)

        let pane = store.activePane
        pane.beginInlineSave(in: tmp, suggestedName: ".")
        store.commitInlineSave(for: pane)
        #expect(pane.saveError != nil)
        #expect(pane.isPromptingFilename == true)

        pane.saveFilenameDraft = ".."
        pane.saveError = nil
        store.commitInlineSave(for: pane)
        #expect(pane.saveError != nil)
        #expect(pane.isPromptingFilename == true)

        // activateQuadPane guards dirty tabs when panes.count > 4
        for _ in 0..<4 {
            store.splitActivePane(axis: .horizontal)
        }
        #expect(store.panes.count == 5)
        store.panes[4].activeTab.text = "unsaved in fifth pane"
        store.activateQuadPane()
        #expect(store.pendingCloseAction == .activateQuadPane)
        #expect(store.panes.count == 5)
        store.cancelPendingClose()
        #expect(store.panes.count == 5)
    }
}
