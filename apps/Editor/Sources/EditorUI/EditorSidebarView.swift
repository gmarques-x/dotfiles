import AppKit
import EditorCore
import SwiftUI

public struct EditorSidebarView: View {
    @Bindable var store: EditorWorkspaceStore
    let theme: EditorThemePalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(store: EditorWorkspaceStore, theme: EditorThemePalette) {
        self.store = store
        self.theme = theme
    }

    private var sidebar: EditorSidebarModel { store.sidebar }

    public var body: some View {
        VStack(spacing: 0) {
            // Sidebar header
            HStack(spacing: 6) {
                Text(sidebar.rootURL.path == FileManager.default.homeDirectoryForCurrentUser.path ? "~" : sidebar.rootURL.lastPathComponent)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.fgMutedColor)
                    .lineLimit(1)
                    .help(sidebar.rootURL.path)
                Spacer()
                Button {
                    sidebar.toggleHiddenFiles()
                } label: {
                    Image(systemName: sidebar.showHiddenFiles ? "eye" : "eye.slash")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(
                            sidebar.showHiddenFiles
                                ? theme.accentForegroundColor
                                : (sidebar.isHiddenToggleHovered ? theme.fgOnBgDimColor : theme.fgMutedColor)
                        )
                        .frame(
                            minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                            minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(sidebar.showHiddenFiles ? "Hide Hidden Files" : "Show Hidden Files")
                .help("Toggle Hidden Files in Sidebar")
                .onHover { sidebar.isHiddenToggleHovered = $0 }
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .overlay(alignment: .bottom) {
                Rectangle().fill(theme.subtleDividerColor).frame(height: 1)
            }

            if let errorMessage = sidebar.loadErrorMessage {
                let isPermissionDenied = errorMessage.localizedCaseInsensitiveContains("permission")
                    || errorMessage.localizedCaseInsensitiveContains("not permitted")
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: isPermissionDenied ? "lock.shield" : "exclamationmark.triangle")
                        .font(.system(size: 20))
                        .foregroundStyle(theme.statusForegroundColor(for: isPermissionDenied ? .orange : .yellow))
                    Text(isPermissionDenied ? "macOS privacy settings blocked access to this folder." : errorMessage)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.fgOnBgDimColor)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14)

                    VStack(spacing: 6) {
                        if isPermissionDenied {
                            Button("Grant Folder Access…") {
                                let panel = NSOpenPanel()
                                panel.canChooseDirectories = true
                                panel.canChooseFiles = false
                                panel.allowsMultipleSelection = false
                                panel.directoryURL = sidebar.rootURL
                                panel.prompt = "Allow Access"
                                if panel.runModal() == .OK {
                                    sidebar.reloadRoot()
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
                            sidebar.reloadRoot()
                        }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                    }
                }
                Spacer()
            } else if sidebar.visibleRows.isEmpty {
                Spacer()
                VStack(spacing: 6) {
                    Image(systemName: "folder")
                        .font(.system(size: 20))
                        .foregroundStyle(theme.fgSubtleColor)
                    Text("Folder is empty")
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.fgMutedColor)
                }
                Spacer()
            } else {
                // Tree list with auto-reveal ScrollViewReader
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        LazyVStack(spacing: 0) {
                            ForEach(sidebar.visibleRows) { row in
                                sidebarRow(row)
                                    .id(row.id)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .onChange(of: sidebar.scrollToPath) { _, target in
                        guard let target else { return }
                        DotfilesMotion.withReducedMotion(reduceMotion, animation: .easeInOut(duration: 0.20)) {
                            proxy.scrollTo(target, anchor: .center)
                        }
                    }
                }
            }
        }
        .frame(width: store.sidebarWidth)
        .background(theme.bgDimColor)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(theme.dividerColor)
                .frame(width: 1)
                .overlay {
                    Color.clear
                        .frame(width: 8)
                        .contentShape(Rectangle())
                        .background(EditorCursorArea(.resizeLeftRight))
                        .gesture(
                            DragGesture(minimumDistance: 1)
                                .onChanged { value in
                                    if !store.isResizingSidebar {
                                        store.isResizingSidebar = true
                                        store.sidebarResizeStartWidth = store.sidebarWidth
                                    }
                                    store.sidebarWidth = min(max(store.sidebarResizeStartWidth + value.translation.width, 180), 360)
                                }
                                .onEnded { _ in
                                    store.isResizingSidebar = false
                                    store.persistState()
                                }
                        )
                }
        }
    }

    private func sidebarRow(_ row: EditorVisibleTreeRow) -> some View {
        let node = row.node
        let isActiveFile = (sidebar.selectedFilePath == node.id)
        let isSelectedFolder = (node.isExpandable && sidebar.selectedFolderPath == node.id)
        let isKeyboardSelected = (sidebar.selectedRowID == row.id)
        let isHovered = (sidebar.hoveredRowID == row.id)

        return HStack(spacing: 0) {
            if row.depth > 0 {
                HStack(spacing: 0) {
                    ForEach(0..<row.depth, id: \.self) { level in
                        ZStack {
                            Color.clear
                            if level < row.ancestorHasMoreSiblings.count && row.ancestorHasMoreSiblings[level] {
                                Rectangle()
                                    .fill(theme.bg3Color.opacity(0.35))
                                    .frame(width: 1)
                            }
                        }
                        .frame(width: 12, height: 22)
                    }
                }
            }

            if node.isExpandable {
                if row.isLoading {
                    ProgressView().scaleEffect(0.4).frame(width: 16, height: 16)
                } else {
                    Button {
                        sidebar.selectedRowID = row.id
                        sidebar.toggleExpand(path: node.id)
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(theme.fgMutedColor)
                            .rotationEffect(.degrees(row.isExpanded ? 90 : 0))
                            .animation(
                                DotfilesMotion.animation(.spring(response: 0.20, dampingFraction: 0.85), reduceMotion: reduceMotion),
                                value: row.isExpanded
                            )
                            .frame(width: 16, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(row.isExpanded ? "Collapse \(node.name)" : "Expand \(node.name)")
                }
            } else {
                Color.clear.frame(width: 16, height: 22)
            }

            Button {
                activateRow(row)
            } label: {
                HStack(spacing: 0) {
                    Image(systemName: node.isExpandable ? (row.isExpanded ? "folder.fill" : "folder") : "doc.text")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(
                            isActiveFile
                                ? theme.accentForegroundColor
                                : (node.isSymlink
                                    ? theme.statusForegroundColor(for: .aqua)
                                    : (node.isExpandable ? theme.statusForegroundColor(for: .blue) : theme.fgMutedColor))
                        )
                        .frame(width: 16)
                        .padding(.trailing, 4)

                    Text(node.name)
                        .font(.system(size: 12, weight: isActiveFile || isSelectedFolder ? .semibold : .regular))
                        .foregroundStyle(node.isHidden ? theme.fgMutedColor : theme.fgOnBgDimColor)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if node.isSymlink, let target = node.displaySymlinkTarget() {
                        Text(" → \(target)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(theme.statusForegroundColor(for: node.isBrokenSymlink ? .red : .aqua))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer(minLength: 2)
                }
                .frame(height: 22)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(node.isExpandable ? "Folder" : "File"): \(node.name)")
            .help(node.url.path)
        }
        .padding(.horizontal, 6)
        .frame(height: 22)
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(
                    isActiveFile
                        ? theme.accentColor.opacity(0.18)
                        : (isSelectedFolder || isKeyboardSelected
                            ? theme.blueColor.opacity(0.14)
                            : (isHovered ? theme.bg1Color.opacity(0.85) : Color.clear))
                )
                .padding(.horizontal, 4)
        )
        .onHover { h in
            if h { sidebar.hoveredRowID = row.id } else if sidebar.hoveredRowID == row.id { sidebar.hoveredRowID = nil }
        }
        .contextMenu {
            Button("Open") {
                activateRow(row)
            }
            if !node.isExpandable {
                Button("Open in Split Pane") {
                    sidebar.selectedFilePath = node.id
                    sidebar.selectedRowID = row.id
                    sidebar.selectedFolderPath = EditorFileNode.standardize(node.url.deletingLastPathComponent()).path
                    store.openFileInNewPane(at: node.url, focusNewPane: true)
                }
            }
            Divider()
            Button("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([node.url])
            }
            Button("Copy Path") {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(node.url.path, forType: .string)
            }
        }
    }

    private func activateRow(_ row: EditorVisibleTreeRow) {
        let node = row.node
        sidebar.selectedRowID = row.id
        if node.isExpandable {
            sidebar.selectedFolderPath = node.id
            sidebar.toggleExpand(path: node.id)
        } else {
            sidebar.selectedFilePath = node.id
            sidebar.selectedFolderPath = EditorFileNode.standardize(node.url.deletingLastPathComponent()).path
            if store.openFilesInPanes {
                store.openFileInActivePane(at: node.url)
            } else {
                store.openFile(at: node.url)
            }
        }
    }
}
