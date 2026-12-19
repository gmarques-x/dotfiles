import AppKit
import EditorCore
import SwiftUI

public struct EditorSidebarView: View {
    @Bindable var store: EditorWorkspaceStore
    let theme: EditorThemePalette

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
                    .foregroundStyle(theme.grey2Color)
                    .lineLimit(1)
                Spacer()
                Button {
                    sidebar.toggleHiddenFiles()
                } label: {
                    Image(systemName: sidebar.showHiddenFiles ? "eye" : "eye.slash")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(sidebar.showHiddenFiles ? theme.accentColor : (sidebar.isHiddenToggleHovered ? theme.fgColor : theme.grey2Color))
                        .frame(width: 20, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Toggle Hidden Files in Sidebar")
                .onHover { sidebar.isHiddenToggleHovered = $0 }
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .overlay(alignment: .bottom) {
                Rectangle().fill(theme.bg3Color.opacity(0.45)).frame(height: 1)
            }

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
                    withAnimation(.easeInOut(duration: 0.20)) {
                        proxy.scrollTo(target, anchor: .center)
                    }
                }
            }
        }
        .frame(width: store.sidebarWidth)
        .background(theme.bgDimColor)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(theme.bg3Color.opacity(0.5))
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
        let isHovered = (sidebar.hoveredRowID == row.id)

        return HStack(spacing: 0) {
            if row.depth > 0 {
                HStack(spacing: 0) {
                    ForEach(0..<row.depth, id: \.self) { _ in
                        Rectangle()
                            .fill(theme.bg3Color.opacity(0.35))
                            .frame(width: 1)
                            .frame(width: 12, height: 22)
                    }
                }
            }

            if node.isExpandable {
                if row.isLoading {
                    ProgressView().scaleEffect(0.4).frame(width: 14, height: 14)
                } else {
                    Button {
                        sidebar.toggleExpand(path: node.id)
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(theme.grey2Color)
                            .rotationEffect(.degrees(row.isExpanded ? 90 : 0))
                            .animation(.spring(response: 0.20, dampingFraction: 0.85), value: row.isExpanded)
                            .frame(width: 14, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } else {
                Color.clear.frame(width: 14, height: 20)
            }

            Image(systemName: node.isExpandable ? (row.isExpanded ? "folder.fill" : "folder") : "doc.text")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(
                    isActiveFile
                        ? theme.accentColor
                        : (node.isSymlink ? theme.aquaColor : (node.isExpandable ? theme.blueColor.opacity(0.9) : theme.grey2Color))
                )
                .frame(width: 16)
                .padding(.trailing, 4)

            Text(node.name)
                .font(.system(size: 12, weight: isActiveFile || isSelectedFolder ? .semibold : .regular))
                .foregroundStyle(node.isHidden ? theme.grey2Color : (isActiveFile ? theme.fgColor : theme.fgColor.opacity(0.88)))
                .lineLimit(1)
                .truncationMode(.middle)

            if node.isSymlink, let target = node.displaySymlinkTarget() {
                Text(" → \(target)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(node.isBrokenSymlink ? theme.redColor : theme.aquaColor.opacity(0.75))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 2)
        }
        .padding(.horizontal, 6)
        .frame(height: 22)
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(
                    isActiveFile
                        ? theme.accentColor.opacity(0.18)
                        : (isSelectedFolder
                            ? theme.blueColor.opacity(0.14)
                            : (isHovered ? theme.bg1Color.opacity(0.85) : Color.clear))
                )
                .padding(.horizontal, 4)
        )
        .contentShape(Rectangle())
        .onHover { h in
            if h { sidebar.hoveredRowID = row.id } else if sidebar.hoveredRowID == row.id { sidebar.hoveredRowID = nil }
        }
        .onTapGesture(count: 2) {
            if node.isExpandable {
                sidebar.selectedFolderPath = node.id
                sidebar.toggleExpand(path: node.id)
            } else {
                sidebar.selectedFilePath = node.id
                sidebar.selectedFolderPath = EditorFileNode.standardize(node.url.deletingLastPathComponent()).path
                if store.openFilesInPanes {
                    store.openFileInNewPane(at: node.url)
                } else {
                    store.openFile(at: node.url)
                }
            }
        }
        .onTapGesture(count: 1) {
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
}
