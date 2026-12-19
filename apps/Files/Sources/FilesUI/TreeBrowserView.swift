import AppKit
import FilesCore
import SwiftUI
import UniformTypeIdentifiers

public struct TreeBrowserView: View {
    @Bindable var store: WorkspaceStore
    @Bindable var pane: PaneModel
    @Bindable var tab: TabModel
    let theme: DotfilesThemePalette
    let paneWidth: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        store: WorkspaceStore,
        pane: PaneModel,
        tab: TabModel,
        theme: DotfilesThemePalette,
        paneWidth: CGFloat
    ) {
        self.store = store
        self.pane = pane
        self.tab = tab
        self.theme = theme
        self.paneWidth = paneWidth
    }

    private var showModifiedColumn: Bool { paneWidth >= 380 }
    private var showSizeColumn: Bool { paneWidth >= 260 }

    public var body: some View {
        VStack(spacing: 0) {
            columnHeader

            if tab.isSearchActive {
                searchSummaryStrip
            }

            if (tab.isLoadingRoot || tab.isSearching) && tab.visibleRows.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    ProgressView()
                        .scaleEffect(0.75)
                    if tab.isSearching {
                        Text("Searching “\(tab.filterQuery)”…")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.fgMutedColor)
                    }
                }
                Spacer()
            } else if let errorMessage = tab.errorMessage {
                let isPermissionDenied = errorMessage.localizedCaseInsensitiveContains("permission")
                    || errorMessage.localizedCaseInsensitiveContains("not permitted")
                Spacer()
                VStack(spacing: 10) {
                    Image(systemName: isPermissionDenied ? "lock.shield" : "exclamationmark.triangle")
                        .font(.system(size: 24))
                        .foregroundStyle(theme.statusForegroundColor(for: isPermissionDenied ? .orange : .yellow))
                    Text(isPermissionDenied ? "macOS privacy settings blocked access to this folder." : errorMessage)
                        .font(.system(size: 12.5, weight: isPermissionDenied ? .medium : .regular))
                        .foregroundStyle(isPermissionDenied ? theme.fgOnBgColor : theme.fgMutedColor)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                    if isPermissionDenied {
                        Text("Allow Files in Privacy & Security → Files & Folders, or choose the folder below.")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.fgMutedColor)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }
                    HStack(spacing: 8) {
                        if isPermissionDenied, case let .directory(dirURL) = tab.location {
                            Button("Grant Folder Access…") {
                                let panel = NSOpenPanel()
                                panel.canChooseDirectories = true
                                panel.canChooseFiles = false
                                panel.allowsMultipleSelection = false
                                panel.directoryURL = dirURL
                                panel.prompt = "Allow Access"
                                panel.message = "Select \(dirURL.lastPathComponent) to grant Files access."
                                if panel.runModal() == .OK {
                                    tab.reload()
                                }
                            }
                            .buttonStyle(SuiteButtonStyle(.primary, size: .compact, theme: theme))

                            Button("Open Privacy Settings") {
                                if let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
                                    NSWorkspace.shared.open(settingsURL)
                                }
                            }
                            .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                        }
                        Button("Retry") {
                            tab.reload()
                        }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                    }
                }
                Spacer()
            } else if tab.visibleRows.isEmpty {
                Spacer()
                VStack(spacing: 6) {
                    Image(systemName: tab.filterQuery.isEmpty ? "folder" : "magnifyingglass")
                        .font(.system(size: 22))
                        .foregroundStyle(theme.fgSubtleColor)
                    Text(tab.filterQuery.isEmpty ? "Folder is empty" : "No items match “\(tab.filterQuery)”")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.fgMutedColor)
                }
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        LazyVStack(spacing: 0) {
                            ForEach(tab.visibleRows) { row in
                                treeRow(row)
                                    .id(row.id)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                    .onChange(of: tab.lastSelectedID) { _, newID in
                        guard let newID else { return }
                        DotfilesMotion.withReducedMotion(reduceMotion, animation: .easeInOut(duration: 0.16)) {
                            proxy.scrollTo(newID, anchor: .center)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            pane.isDropTargetedOnPaneBackground
                ? theme.accentColor.opacity(0.08)
                : Color.clear
        )
        .overlay(
            Rectangle()
                .strokeBorder(pane.isDropTargetedOnPaneBackground ? theme.accentColor : Color.clear, lineWidth: 1.5)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            store.activePaneID = pane.id
            tab.clearSelection()
        }
        .onDrop(
            of: [.fileURL],
            isTargeted: Binding(
                get: { pane.isDropTargetedOnPaneBackground },
                set: { pane.isDropTargetedOnPaneBackground = $0 }
            )
        ) { providers in
            guard case let .directory(destURL) = tab.location else { return false }
            extractDroppedFileURLs(from: providers) { urls in
                let forceCopy = NSEvent.modifierFlags.contains(.option)
                store.handleFileDrop(urls, into: destURL, forceCopy: forceCopy)
            }
            return true
        }
        .contextMenu {
            if case let .directory(dirURL) = tab.location {
                Button("New Folder") {
                    store.activePaneID = pane.id
                    store.promptNewFolderInActivePane()
                }
                Button("New File") {
                    store.activePaneID = pane.id
                    store.openNewFileEditor(in: dirURL, sourcePaneID: pane.id)
                }
                Button("Paste") {
                    store.activePaneID = pane.id
                    store.pasteIntoActivePane()
                }
                .disabled(FilesClipboard.shared.items.isEmpty && !NSPasteboard.general.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]))
                Divider()
                Button("Open in Rex Terminal") {
                    store.openInRexTerminal(url: dirURL)
                }
                Button("Add Folder to Favorites") {
                    _ = store.sidebar.addFavorite(url: dirURL)
                }
                Button("Refresh") {
                    tab.reload()
                }
            }
        }
    }

    // MARK: - Column Header

    private var columnHeader: some View {
        HStack(spacing: 0) {
            sortHeaderButton(key: .name, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)

            if showModifiedColumn {
                sortHeaderButton(key: .modifiedDate, alignment: .trailing)
                    .frame(width: 126, alignment: .trailing)
            }

            if showSizeColumn {
                sortHeaderButton(key: .size, alignment: .trailing)
                    .frame(width: 78, alignment: .trailing)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 22)
        .background(theme.bg1Color.opacity(0.32))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(theme.bg3Color.opacity(0.45))
                .frame(height: 1)
        }
    }

    private func sortHeaderButton(key: FileSortKey, alignment: Alignment) -> some View {
        Button {
            store.setSort(key: key)
        } label: {
            HStack(spacing: 3) {
                Text(key.label)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(store.sortKey == key ? theme.fgOnBgColor : theme.fgMutedColor)
                if store.sortKey == key {
                    Image(systemName: store.sortAscending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(theme.accentForegroundColor)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Sort by \(key.label)\(store.sortKey == key ? (store.sortAscending ? ", ascending" : ", descending") : "")")
    }

    private var searchSummaryStrip: some View {
        HStack(spacing: 6) {
            if tab.isSearching {
                ProgressView()
                    .scaleEffect(0.45)
                    .frame(width: 12, height: 12)
                Text("Searching recursively…")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(theme.fgMutedColor)
            } else {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(theme.accentForegroundColor)
                let count = tab.searchResults.count
                Text(tab.searchReachedLimit ? "\(count)+ results" : "\(count) result\(count == 1 ? "" : "s")")
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.fgOnBgColor)
            }

            Spacer()

            Button("Clear") {
                tab.filterQuery = ""
            }
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(theme.accentForegroundColor)
            .frame(minHeight: DotfilesDesignTokens.inlineIconHitSize.height)
            .contentShape(Rectangle())
            .buttonStyle(.plain)
            .accessibilityLabel("Clear search filter")
        }
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(theme.accentColor.opacity(0.08))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(theme.subtleDividerColor)
                .frame(height: 1)
        }
    }

    // MARK: - Tree Row

    private func treeRow(_ row: VisibleTreeRow) -> some View {
        let entry = row.entry
        let isSearchMode = tab.isSearchActive
        let isSelected = tab.selectedIDs.contains(row.id)
        let isHovered = (pane.hoveredRowID == row.id)
        let isDropFolder = (pane.dropTargetFolderPath == row.id)
        let isRenaming = (pane.renamingItemPath == row.id)

        return HStack(spacing: 0) {
            // Tree indent guides & disclosure chevron (hidden in flat recursive search mode)
            if !isSearchMode {
                if row.depth > 0 {
                    HStack(spacing: 0) {
                        ForEach(0..<row.depth, id: \.self) { level in
                            ZStack {
                                Color.clear
                                if level < row.ancestorHasMoreSiblings.count && row.ancestorHasMoreSiblings[level] {
                                    Rectangle()
                                        .fill(theme.bg3Color.opacity(0.45))
                                        .frame(width: 1)
                                        .offset(x: 0.5)
                                }
                            }
                            .frame(width: 16, height: 24)
                        }
                    }
                }

                Group {
                    if entry.isExpandable {
                        if row.isLoading {
                            ProgressView()
                                .scaleEffect(0.45)
                                .frame(width: 16, height: 16)
                        } else {
                            Button {
                                store.activePaneID = pane.id
                                tab.toggleExpand(path: entry.id)
                            } label: {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.fgMutedColor)
                                    .rotationEffect(.degrees(row.isExpanded ? 90 : 0))
                                    .animation(
                                        DotfilesMotion.animation(.spring(response: 0.22, dampingFraction: 0.85), reduceMotion: reduceMotion),
                                        value: row.isExpanded
                                    )
                                    .frame(width: 16, height: 22)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(row.isExpanded ? "Collapse \(entry.name)" : "Expand \(entry.name)")
                        }
                    } else {
                        Color.clear.frame(width: 16, height: 22)
                    }
                }
            }

            // Native file icon (with crisp arrow badge on symlinks)
            ZStack(alignment: .bottomTrailing) {
                let iconSize: CGFloat = isSearchMode ? 17 : 15
                Image(nsImage: FileIconCache.shared.icon(for: entry.url, size: iconSize))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: iconSize, height: iconSize)
                    .opacity(entry.isHidden ? 0.55 : 1.0)

                if entry.isSymlink {
                    Image(systemName: "arrowshape.turn.up.right.fill")
                        .font(.system(size: 6.5, weight: .bold))
                        .foregroundStyle(entry.isBrokenSymlink ? theme.redColor : theme.aquaColor)
                        .padding(1.5)
                        .background(
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(theme.bgDimColor)
                        )
                        .offset(x: 2, y: 2)
                }
            }
            .padding(.trailing, isSearchMode ? 8 : 6)

            // File name + optional full path (in search mode) + symlink target OR inline rename field
            if isRenaming {
                InlineRenameField(
                    text: $pane.renameDraft,
                    theme: theme,
                    onCommit: { pane.commitRename() },
                    onCancel: { pane.cancelRename() }
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 19)
                .padding(.horizontal, 3)
                .overlay(
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .strokeBorder(theme.accentColor, lineWidth: 1)
                )
            } else if isSearchMode {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(entry.name)
                            .font(.system(size: 12.5, weight: entry.isExpandable ? .medium : .regular))
                            .foregroundStyle(
                                isSelected
                                    ? theme.fgOnSelectionColor
                                    : (entry.isBrokenSymlink
                                        ? theme.statusForegroundColor(for: .red)
                                        : (entry.isSymlink
                                            ? theme.statusForegroundColor(for: .aqua)
                                            : (entry.isHidden ? theme.fgMutedColor : theme.fgOnBgColor)))
                            )
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .layoutPriority(1)
                            .help(entry.url.path)

                        if FilesClipboard.shared.isCut && FilesClipboard.shared.itemPaths.contains(row.id) {
                            Image(systemName: "scissors")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(theme.statusForegroundColor(for: .orange))
                                .help("Cut — press ⌘V to move, Esc to cancel")
                        }

                        if entry.isSymlink, let targetDisplay = entry.displaySymlinkTarget() {
                            Text("→ \(targetDisplay)\(entry.isBrokenSymlink ? " (broken)" : "")")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(theme.statusForegroundColor(for: entry.isBrokenSymlink ? .red : .aqua))
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }

                    Text(entry.url.path)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(isSelected ? theme.fgOnSelectionColor.opacity(0.82) : theme.fgMutedColor)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .help(entry.url.path)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 5) {
                    Text(entry.name)
                        .font(.system(size: 12.5, weight: entry.isExpandable ? .medium : .regular))
                        .foregroundStyle(
                            isSelected
                                ? theme.fgOnSelectionColor
                                : (entry.isBrokenSymlink
                                    ? theme.statusForegroundColor(for: .red)
                                    : (entry.isSymlink
                                        ? theme.statusForegroundColor(for: .aqua)
                                        : (entry.isHidden ? theme.fgMutedColor : theme.fgOnBgColor)))
                        )
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .layoutPriority(1)
                        .help(entry.name)

                    if FilesClipboard.shared.isCut && FilesClipboard.shared.itemPaths.contains(row.id) {
                        Image(systemName: "scissors")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(theme.statusForegroundColor(for: .orange))
                            .help("Cut — press ⌘V to move, Esc to cancel")
                    }

                    if entry.isSymlink, let targetDisplay = entry.displaySymlinkTarget() {
                        Text("→ \(targetDisplay)\(entry.isBrokenSymlink ? " (broken)" : "")")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(theme.statusForegroundColor(for: entry.isBrokenSymlink ? .red : .aqua))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help("\(entry.name) → \(entry.symlinkTarget ?? targetDisplay)")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if showModifiedColumn {
                Text(FilesFormatters.formatDate(entry.modifiedDate))
                    .font(.system(size: 11))
                    .foregroundStyle(isSelected ? theme.fgOnSelectionColor.opacity(0.85) : theme.fgMutedColor)
                    .monospacedDigit()
                    .lineLimit(1)
                    .frame(width: 126, alignment: .trailing)
            }

            if showSizeColumn {
                Text(entry.isExpandable ? "—" : FilesFormatters.formatSize(entry.size))
                    .font(.system(size: 11))
                    .foregroundStyle(isSelected ? theme.fgOnSelectionColor.opacity(0.85) : theme.fgMutedColor)
                    .monospacedDigit()
                    .lineLimit(1)
                    .frame(width: 78, alignment: .trailing)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: isSearchMode ? 38 : 24)
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(
                    isDropFolder
                        ? theme.accentColor.opacity(0.24)
                        : (isSelected
                            ? theme.selectionBgColor.opacity(0.95)
                            : (isHovered ? theme.bg1Color.opacity(0.85) : Color.clear))
                )
                .padding(.horizontal, 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(isDropFolder ? theme.accentColor : Color.clear, lineWidth: 1.5)
                .padding(.horizontal, 4)
        )
        .opacity((FilesClipboard.shared.isCut && FilesClipboard.shared.itemPaths.contains(row.id)) ? 0.45 : 1.0)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering {
                pane.hoveredRowID = row.id
            } else if pane.hoveredRowID == row.id {
                pane.hoveredRowID = nil
            }
        }
        .onTapGesture(count: 2) {
            store.activePaneID = pane.id
            if entry.isExpandable {
                tab.navigate(to: .directory(entry.url))
            } else {
                NSWorkspace.shared.open(entry.url)
            }
        }
        .simultaneousGesture(
            TapGesture(count: 1).onEnded {
                store.activePaneID = pane.id
                let flags = NSEvent.modifierFlags
                tab.select(
                    id: row.id,
                    extending: flags.contains(.command),
                    range: flags.contains(.shift)
                )
            }
        )
        .onDrag {
            if !tab.selectedIDs.contains(row.id) {
                tab.select(id: row.id, extending: false, range: false)
            }
            return NSItemProvider(object: entry.url as NSURL)
        }
        .onDrop(
            of: [.fileURL],
            isTargeted: Binding(
                get: { pane.dropTargetFolderPath == row.id },
                set: { targeted in
                    if targeted && entry.isExpandable {
                        pane.dropTargetFolderPath = row.id
                    } else if !targeted && pane.dropTargetFolderPath == row.id {
                        pane.dropTargetFolderPath = nil
                    }
                }
            )
        ) { providers in
            guard entry.isExpandable else { return false }
            pane.dropTargetFolderPath = nil
            extractDroppedFileURLs(from: providers) { urls in
                let forceCopy = NSEvent.modifierFlags.contains(.option)
                store.handleFileDrop(urls, into: entry.url, forceCopy: forceCopy)
            }
            return true
        }
        .contextMenu {
            rowContextMenu(entry: entry)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(entry.isExpandable ? "Folder" : "File"): \(entry.name)")
        .accessibilityValue(isSelected ? "Selected" : "")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
        .accessibilityAction(named: "Open") {
            store.activePaneID = pane.id
            if entry.isExpandable {
                tab.navigate(to: .directory(entry.url))
            } else {
                NSWorkspace.shared.open(entry.url)
            }
        }
    }

    @ViewBuilder
    private func rowContextMenu(entry: FileEntry) -> some View {
        Button("Open") {
            if entry.isExpandable {
                tab.navigate(to: .directory(entry.url))
            } else {
                NSWorkspace.shared.open(entry.url)
            }
        }
        if entry.isExpandable {
            Button("Open in New Tab") {
                pane.addTab(location: .directory(entry.url))
            }
            Button("Open in Split Pane") {
                store.activePaneID = pane.id
                store.splitActivePane(axis: .horizontal, location: .directory(entry.url))
            }
        }
        if entry.isPackage {
            Button("Show Package Contents") {
                tab.navigate(to: .directory(entry.url))
            }
        }
        if tab.isSearchActive {
            Button("Reveal Enclosing Folder") {
                let parent = entry.url.deletingLastPathComponent()
                let targetID = entry.id
                tab.navigate(to: .directory(parent))
                tab.selectedIDs = [targetID]
                tab.lastSelectedID = targetID
            }
        }
        if entry.isSymlink, !entry.isBrokenSymlink {
            Button("Reveal Symlink Target") {
                let resolved = entry.url.resolvingSymlinksInPath()
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: resolved.path, isDirectory: &isDir), isDir.boolValue {
                    tab.navigate(to: .directory(resolved))
                } else {
                    let parent = resolved.deletingLastPathComponent()
                    tab.navigate(to: .directory(parent))
                    tab.selectedIDs = [FileEntry.standardize(resolved).path]
                }
            }
        }
        Divider()
        Button("Quick Look") {
            tab.select(id: entry.id, extending: false, range: false)
            store.openQuickLook()
        }
        if !entry.isExpandable {
            Button("Edit Side-by-Side") {
                store.activePaneID = pane.id
                store.openExistingFileInEmbeddedEditor(url: entry.url, sourcePaneID: pane.id)
            }
        }
        Button("Open in Rex Terminal") {
            store.openInRexTerminal(url: entry.url)
        }
        Divider()
        Button("New Folder") {
            store.activePaneID = pane.id
            store.promptNewFolderInActivePane()
        }
        Button("New File") {
            store.activePaneID = pane.id
            let targetDir = entry.isExpandable ? entry.url : entry.url.deletingLastPathComponent()
            store.openNewFileEditor(in: targetDir, sourcePaneID: pane.id)
        }
        Button("Rename") {
            pane.beginRename(entry: entry)
        }
        Button("Duplicate") {
            if !tab.selectedIDs.contains(entry.id) {
                tab.select(id: entry.id, extending: false, range: false)
            }
            store.duplicateSelected()
        }
        Divider()
        Button("Copy") {
            if !tab.selectedIDs.contains(entry.id) {
                tab.select(id: entry.id, extending: false, range: false)
            }
            store.copySelected()
        }
        Button("Cut") {
            if !tab.selectedIDs.contains(entry.id) {
                tab.select(id: entry.id, extending: false, range: false)
            }
            store.cutSelected()
        }
        if entry.isExpandable {
            Button("Paste into Folder") {
                let resolved = FilesClipboard.shared.resolveForPaste()
                guard !resolved.urls.isEmpty else { return }
                let dest = entry.url
                let sources = resolved.urls
                let isCut = resolved.isCut
                Task.detached(priority: .userInitiated) {
                    let result = Result {
                        if isCut {
                            return try FileTreeService.moveItems(sources, to: dest)
                        } else {
                            return try FileTreeService.copyItems(sources, to: dest)
                        }
                    }
                    await MainActor.run {
                        switch result {
                        case .success:
                            if isCut {
                                FilesClipboard.shared.clear()
                                store.clipboardItems.removeAll()
                                store.clipboardIsCut = false
                            }
                            store.reloadAllTabs()
                        case let .failure(error):
                            store.alertErrorMessage = error.localizedDescription
                        }
                    }
                }
            }
        }
        Button("Copy Path") {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(entry.url.path, forType: .string)
        }
        if entry.isExpandable {
            Button("Add to Favorites") {
                _ = store.sidebar.addFavorite(url: entry.url)
            }
        }
        Divider()
        Button("Reveal in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([entry.url])
        }
        Button("Move to Trash", role: .destructive) {
            if !tab.selectedIDs.contains(entry.id) {
                tab.select(id: entry.id, extending: false, range: false)
            }
            store.trashSelected()
        }
    }
}
