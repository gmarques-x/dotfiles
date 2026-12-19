import AppKit
import EditorCore
import SwiftUI

public struct EditorPaneContainerView: View {
    @Bindable var store: EditorWorkspaceStore
    @Bindable var pane: EditorPaneModel
    let theme: EditorThemePalette
    let isDraggingSelf: Bool
    let isHiddenByZoom: Bool

    public init(
        store: EditorWorkspaceStore,
        pane: EditorPaneModel,
        theme: EditorThemePalette,
        isDraggingSelf: Bool,
        isHiddenByZoom: Bool
    ) {
        self.store = store
        self.pane = pane
        self.theme = theme
        self.isDraggingSelf = isDraggingSelf
        self.isHiddenByZoom = isHiddenByZoom
    }

    public var body: some View {
        let isActive = (store.activePaneID == pane.id)
        let showFocusRing = isDraggingSelf || (isActive && store.panes.count > 1)
        let activeTab = pane.activeTab

        VStack(spacing: 0) {
            tabBar(isActivePane: isActive)
            headerBar(tab: activeTab)

            CodeTextView(
                text: Binding(
                    get: { activeTab.text },
                    set: { activeTab.text = $0 }
                ),
                language: activeTab.effectiveLanguage,
                theme: theme,
                fontSize: store.fontSize,
                wordWrap: store.wordWrap,
                searchQuery: isActive ? store.searchQuery : "",
                activeSearchMatchIndex: activeTab.activeSearchMatchIndex,
                focusTrigger: activeTab.editorFocusTrigger,
                onCursorChange: { line, col in
                    activeTab.cursorLine = line
                    activeTab.cursorColumn = col
                },
                onSearchMatchCountChanged: { count in
                    if activeTab.searchMatchCount != count {
                        activeTab.searchMatchCount = count
                    }
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            statusBar(tab: activeTab)
        }
        .background(theme.bgColor)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    isDraggingSelf
                        ? theme.accentColor
                        : (showFocusRing ? theme.accentColor.opacity(0.65) : theme.bg3Color.opacity(0.75)),
                    lineWidth: isDraggingSelf ? 2 : (showFocusRing ? 1.25 : 1)
                )
        )
        .background(
            EditorPaneActivationOverlay(isEnabled: !isHiddenByZoom && !store.dragController.isDragging) {
                if store.activePaneID != pane.id {
                    store.activePaneID = pane.id
                }
            }
        )
    }

    private func tabBar(isActivePane: Bool) -> some View {
        let canDragPane = store.panes.count > 1 && !store.isZoomed
        let isPaneMode = store.openFilesInPanes
        let trailingInset: CGFloat = (isPaneMode || store.panes.count > 1) ? 30 : 0
        let activeTab = pane.activeTab

        return ZStack {
            if isPaneMode {
                HStack(spacing: 6) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(isActivePane ? theme.accentColor : theme.grey2Color)

                    Text(activeTab.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isActivePane ? theme.fgColor : theme.fgColor.opacity(0.8))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if activeTab.isDirty {
                        Circle().fill(theme.orangeColor).frame(width: 6, height: 6)
                    }

                    Spacer(minLength: 8).allowsHitTesting(false)

                    Button {
                        store.activePaneID = pane.id
                        store.closeTab(id: activeTab.id, in: pane.id)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(pane.isClosePaneButtonHovered ? theme.fgColor : theme.grey2Color)
                            .frame(width: 22, height: 22)
                            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(pane.isClosePaneButtonHovered ? theme.redColor.opacity(0.24) : Color.clear))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Close Document (⌘W)")
                    .onHover { pane.isClosePaneButtonHovered = $0 }
                }
                .padding(.horizontal, 8)
                .transition(.opacity)
            } else {
                HStack(spacing: 4) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 3) {
                            ForEach(pane.tabs) { tab in
                                tabPill(tab: tab, isActivePane: isActivePane)
                            }
                            Button {
                                store.activePaneID = pane.id
                                let tab = store.nextUntitledTab()
                                pane.addTab(tab)
                                tab.editorFocusTrigger &+= 1
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(pane.isNewTabButtonHovered ? theme.fgColor : theme.grey2Color)
                                    .frame(width: 22, height: 22)
                                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(pane.isNewTabButtonHovered ? theme.bg2Color : Color.clear))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("New File (⌘T)")
                            .onHover { pane.isNewTabButtonHovered = $0 }
                        }
                        .padding(.vertical, 3)
                    }
                    .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 8).allowsHitTesting(false)

                    if store.panes.count > 1 {
                        Button {
                            store.closePane(id: pane.id)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(pane.isClosePaneButtonHovered ? theme.fgColor : theme.grey2Color)
                                .frame(width: 22, height: 22)
                                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(pane.isClosePaneButtonHovered ? theme.redColor.opacity(0.24) : Color.clear))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Close Pane")
                        .onHover { pane.isClosePaneButtonHovered = $0 }
                    }
                }
                .padding(.horizontal, 6)
                .transition(.opacity)
            }
        }
        .frame(height: 30)
        .background(
            EditorTabBarPaneDragSensor(
                isEnabled: canDragPane,
                excludedTrailingWidth: trailingInset,
                workspaceWindowFrame: { store.workspaceWindowFrameProvider?() ?? .zero },
                onDragStart: {
                    let layout = store.currentLayout()
                    store.activePaneID = pane.id
                    store.dragController.startDrag(paneID: pane.id, tree: store.rootNode, rects: layout.paneRects)
                },
                onDragMove: { cursor, translation in
                    store.dragController.updateDrag(cursorInWorkspace: cursor, translation: translation)
                },
                onDragEnd: {
                    store.finishPaneDrag()
                }
            )
        )
        .background(isActivePane ? theme.bgDimColor : theme.bgDimColor.opacity(0.82))
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.bg3Color.opacity(0.5)).frame(height: 1)
        }
    }

    private func tabPill(tab: EditorTabModel, isActivePane: Bool) -> some View {
        let isSelected = (tab.id == pane.activeTabID)
        let isHovered = (pane.hoveredTabID == tab.id)
        let showClose = (isHovered || isSelected)

        return HStack(spacing: 5) {
            Image(systemName: "doc.text")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(isSelected ? (isActivePane ? theme.accentColor : theme.fgColor.opacity(0.75)) : theme.grey2Color)

            Text(tab.title)
                .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? theme.fgColor : theme.grey2Color)
                .lineLimit(1)
                .truncationMode(.middle)

            if tab.isDirty {
                Circle().fill(theme.orangeColor).frame(width: 5.5, height: 5.5)
            }

            if showClose {
                Button {
                    store.activePaneID = pane.id
                    store.closeTab(id: tab.id, in: pane.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(theme.grey2Color)
                        .frame(width: 14, height: 14)
                        .background(Circle().fill(isHovered ? theme.bg3Color.opacity(0.8) : Color.clear))
                }
                .buttonStyle(.plain)
                .help("Close Tab (⌘W)")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 23)
        .frame(maxWidth: 180)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(isSelected ? theme.bgColor : (isHovered ? theme.bg1Color.opacity(0.9) : Color.clear)))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(isSelected ? theme.bg3Color.opacity(0.8) : Color.clear, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture {
            store.activePaneID = pane.id
            pane.selectTab(id: tab.id)
        }
        .onHover { h in
            if h { pane.hoveredTabID = tab.id } else if pane.hoveredTabID == tab.id { pane.hoveredTabID = nil }
        }
    }

    private func headerBar(tab: EditorTabModel) -> some View {
        HStack(spacing: 6) {
            if pane.isPromptingFilename, let dir = pane.saveTargetDirectory {
                let home = FileManager.default.homeDirectoryForCurrentUser.path
                let dirLabel = dir.path.hasPrefix(home + "/") ? "~" + String(dir.path.dropFirst(home.count)) : dir.path

                Image(systemName: "folder.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(theme.accentColor)
                Text("\(dirLabel)/")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(theme.grey2Color)
                    .lineLimit(1)
                    .truncationMode(.head)

                InlineFilenameTextField(
                    text: $pane.saveFilenameDraft,
                    theme: theme,
                    autoFocus: true,
                    selectStemOnly: true,
                    onCommit: { store.commitInlineSave(for: pane) },
                    onCancel: { pane.cancelInlineSave() }
                )
                .frame(minWidth: 110, maxWidth: 220, maxHeight: 20)
                .padding(.horizontal, 6)
                .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(theme.bgDimColor))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(pane.saveError != nil ? theme.redColor : theme.accentColor.opacity(0.85), lineWidth: 1.2))

                Button("Save") { store.commitInlineSave(for: pane) }
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(theme.bgDimColor)
                    .padding(.horizontal, 7)
                    .frame(height: 19)
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(theme.accentColor))
                    .buttonStyle(.plain)

                Button("Cancel") { pane.cancelInlineSave() }
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.grey2Color)
                    .buttonStyle(.plain)

                if let err = pane.saveError {
                    Text(err).font(.system(size: 10.5)).foregroundStyle(theme.redColor).lineLimit(1)
                }
                Spacer(minLength: 4)
            } else {
                Button {
                    store.activePaneID = pane.id
                    pane.copyActivePath()
                } label: {
                    Image(systemName: pane.copiedPathFeedback ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(pane.copiedPathFeedback ? theme.greenColor : (tab.fileURL == nil ? theme.greyColor.opacity(0.4) : (pane.isCopyButtonHovered ? theme.fgColor : theme.grey2Color)))
                        .frame(width: 20, height: 18)
                }
                .buttonStyle(.plain)
                .disabled(tab.fileURL == nil)
                .help("Copy File Path")
                .onHover { pane.isCopyButtonHovered = $0 }

                if let path = tab.displayPath {
                    Text(path)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(theme.grey2Color)
                        .lineLimit(1)
                        .truncationMode(.head)
                } else {
                    let target = store.sidebar.selectedFolderPath.map { p -> String in
                        let home = FileManager.default.homeDirectoryForCurrentUser.path
                        return p.hasPrefix(home + "/") ? "~" + String(p.dropFirst(home.count)) : p
                    } ?? "No folder selected"
                    Text("Unsaved • ⌘S saves in \(target)")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.greyColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(theme.bg1Color.opacity(0.55))
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.bg3Color.opacity(0.45)).frame(height: 1)
        }
    }

    private func statusBar(tab: EditorTabModel) -> some View {
        HStack(spacing: 10) {
            Text("Ln \(tab.cursorLine), Col \(tab.cursorColumn)")
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(theme.grey2Color)

            Text("\(EditorTextMetrics.lineCount(in: tab.text)) lines")
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(theme.grey2Color)

            Spacer()

            Menu {
                Button("Auto-Detect") { tab.languageOverride = nil }
                Divider()
                ForEach(EditorLanguage.allCases) { lang in
                    Button(lang.displayName) { tab.languageOverride = lang }
                }
            } label: {
                Text(tab.effectiveLanguage.displayName)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(theme.fgColor.opacity(0.82))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Text(tab.isDirty ? "Unsaved" : "Saved")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(tab.isDirty ? theme.orangeColor : theme.greenColor)
        }
        .padding(.horizontal, 10)
        .frame(height: 22)
        .background(theme.bgDimColor.opacity(0.75))
        .overlay(alignment: .top) {
            Rectangle().fill(theme.bg3Color.opacity(0.45)).frame(height: 1)
        }
    }
}
