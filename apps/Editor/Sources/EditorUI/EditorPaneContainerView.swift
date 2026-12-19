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

            if let loadError = activeTab.loadError {
                readOnlyBanner(message: loadError)
            }

            if activeTab.isLoading {
                VStack(spacing: 10) {
                    ProgressView()
                        .scaleEffect(0.8)
                    Text("Loading \(activeTab.title)…")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.fgMutedColor)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(theme.bgColor)
            } else {
                CodeTextView(
                    text: Binding(
                        get: { activeTab.text },
                        set: {
                            guard !activeTab.isReadOnly && !activeTab.isLoading else { return }
                            activeTab.text = $0
                        }
                    ),
                    language: activeTab.effectiveLanguage,
                    theme: theme,
                    fontSize: store.fontSize,
                    wordWrap: store.wordWrap,
                    isReadOnly: activeTab.isReadOnly || activeTab.isLoading,
                    searchQuery: (isActive && store.isFindBarVisible) ? store.searchQuery : "",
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
            }

            statusBar(tab: activeTab)
        }
        .background(theme.bgColor)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    isDraggingSelf
                        ? theme.accentColor
                        : (showFocusRing ? theme.accentColor.opacity(0.65) : theme.cardBorderColor),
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

    private func readOnlyBanner(message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(theme.statusForegroundColor(for: .red))
            Text(message)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(theme.statusForegroundColor(for: .red))
                .lineLimit(2)
                .help(message)
            Spacer(minLength: 4)
            DotfilesStatusPill("Read-Only", semantic: .red, systemImage: "lock.fill", theme: theme)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(theme.redColor.opacity(0.14))
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.redColor.opacity(0.35)).frame(height: 1)
        }
    }

    private func tabBar(isActivePane: Bool) -> some View {
        let canDragPane = store.panes.count > 1 && !store.isZoomed
        let isPaneMode = store.openFilesInPanes
        let trailingInset: CGFloat = (isPaneMode || store.panes.count > 1) ? 32 : 0
        let activeTab = pane.activeTab

        return ZStack {
            if isPaneMode {
                HStack(spacing: 6) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(isActivePane ? theme.accentForegroundColor : theme.fgMutedColor)

                    Text(activeTab.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isActivePane ? theme.fgOnBgDimColor : theme.fgMutedColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(activeTab.displayPath ?? activeTab.title)

                    if activeTab.isDirty {
                        Circle()
                            .fill(theme.statusForegroundColor(for: .orange))
                            .frame(width: 6, height: 6)
                            .accessibilityLabel("Unsaved changes")
                    }

                    Spacer(minLength: 8).allowsHitTesting(false)

                    Button {
                        store.activePaneID = pane.id
                        store.closeTab(id: activeTab.id, in: pane.id)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(pane.isClosePaneButtonHovered ? theme.fgOnBgDimColor : theme.fgMutedColor)
                            .frame(
                                minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                                minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                            )
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(pane.isClosePaneButtonHovered ? theme.redColor.opacity(0.24) : Color.clear)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close \(activeTab.title)")
                    .help("Close Document (⌘W)")
                    .onHover { pane.isClosePaneButtonHovered = $0 }
                }
                .padding(.horizontal, 8)
                .contextMenu {
                    Button("New File") {
                        store.activePaneID = pane.id
                        store.newFileInActivePane()
                    }
                    Button("Close Document") {
                        store.activePaneID = pane.id
                        store.closeTab(id: activeTab.id, in: pane.id)
                    }
                    if store.panes.count > 1 {
                        Divider()
                        Button("Close Pane", role: .destructive) {
                            store.closePane(id: pane.id)
                        }
                    }
                }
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
                                    .foregroundStyle(pane.isNewTabButtonHovered ? theme.fgOnBgDimColor : theme.fgMutedColor)
                                    .frame(
                                        minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                                        minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                                    )
                                    .background(
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .fill(pane.isNewTabButtonHovered ? theme.bg2Color : Color.clear)
                                    )
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("New Tab")
                            .help("New File (⌘T)")
                            .onHover { pane.isNewTabButtonHovered = $0 }
                        }
                        .padding(.vertical, 2)
                    }
                    .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 8).allowsHitTesting(false)

                    if store.panes.count > 1 {
                        Button {
                            store.closePane(id: pane.id)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(pane.isClosePaneButtonHovered ? theme.fgOnBgDimColor : theme.fgMutedColor)
                                .frame(
                                    minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                                    minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                                )
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(pane.isClosePaneButtonHovered ? theme.redColor.opacity(0.24) : Color.clear)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Close Pane")
                        .help("Close Pane")
                        .onHover { pane.isClosePaneButtonHovered = $0 }
                    }
                }
                .padding(.horizontal, 6)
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
            Rectangle().fill(theme.dividerColor).frame(height: 1)
        }
    }

    private func tabPill(tab: EditorTabModel, isActivePane: Bool) -> some View {
        let isSelected = (tab.id == pane.activeTabID)
        let isHovered = (pane.hoveredTabID == tab.id)
        let showClose = (isHovered || isSelected)

        return HStack(spacing: 2) {
            Button {
                store.activePaneID = pane.id
                pane.selectTab(id: tab.id)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(isSelected ? (isActivePane ? theme.accentForegroundColor : theme.fgOnBgColor.opacity(0.8)) : theme.fgMutedColor)

                    Text(tab.title)
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? theme.fgOnBgColor : theme.fgMutedColor)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if tab.isDirty {
                        Circle()
                            .fill(theme.statusForegroundColor(for: .orange))
                            .frame(width: 5.5, height: 5.5)
                    }
                }
                .padding(.leading, 8)
                .padding(.trailing, showClose ? 2 : 8)
                .frame(height: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(tab.title)\(tab.isDirty ? ", unsaved" : "")")
            .help(tab.displayPath ?? tab.title)

            if showClose {
                Button {
                    store.activePaneID = pane.id
                    store.closeTab(id: tab.id, in: pane.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(theme.fgMutedColor)
                        .frame(
                            minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                            minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                        )
                        .background(
                            Circle()
                                .fill(isHovered ? theme.bg3Color.opacity(0.8) : Color.clear)
                                .frame(width: 16, height: 16)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close \(tab.title)")
                .help("Close Tab (⌘W)")
            }
        }
        .frame(height: 24)
        .frame(maxWidth: 196)
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                .fill(isSelected ? theme.bgColor : (isHovered ? theme.bg1Color.opacity(0.9) : Color.clear))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                .strokeBorder(isSelected ? theme.cardBorderColor : Color.clear, lineWidth: 1)
        )
        .onHover { h in
            if h { pane.hoveredTabID = tab.id } else if pane.hoveredTabID == tab.id { pane.hoveredTabID = nil }
        }
        .contextMenu {
            Button("New Tab") {
                store.activePaneID = pane.id
                let newTab = store.nextUntitledTab()
                pane.addTab(newTab)
                newTab.editorFocusTrigger &+= 1
            }
            Button("Close Tab") {
                store.activePaneID = pane.id
                store.closeTab(id: tab.id, in: pane.id)
            }
            if pane.tabs.count > 1 {
                Button("Close Other Tabs") {
                    store.activePaneID = pane.id
                    store.closeOtherTabs(keeping: tab.id, in: pane.id)
                }
            }
            if store.panes.count > 1 {
                Divider()
                Button("Close Pane", role: .destructive) {
                    store.closePane(id: pane.id)
                }
            }
        }
    }

    private func headerBar(tab: EditorTabModel) -> some View {
        HStack(spacing: 6) {
            if pane.isPromptingFilename, let dir = pane.saveTargetDirectory {
                let home = FileManager.default.homeDirectoryForCurrentUser.path
                let dirLabel = dir.path.hasPrefix(home + "/") ? "~" + String(dir.path.dropFirst(home.count)) : dir.path

                Image(systemName: "folder.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(theme.accentForegroundColor)
                Text("\(dirLabel)/")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(theme.fgMutedColor)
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
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(pane.saveError != nil ? theme.redColor : theme.accentColor.opacity(0.85), lineWidth: 1.5)
                )

                Button("Save") { store.commitInlineSave(for: pane) }
                    .buttonStyle(SuiteButtonStyle(.primary, size: .compact, theme: theme))

                Button("Cancel") { pane.cancelInlineSave() }
                    .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))

                if let err = pane.saveError {
                    Text(err)
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.statusForegroundColor(for: .red))
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
            } else {
                Button {
                    store.activePaneID = pane.id
                    pane.copyActivePath()
                } label: {
                    Image(systemName: pane.copiedPathFeedback ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(
                            pane.copiedPathFeedback
                                ? theme.statusForegroundColor(for: .green)
                                : (tab.fileURL == nil
                                    ? theme.fgSubtleColor.opacity(0.45)
                                    : (pane.isCopyButtonHovered ? theme.fgOnBg1Color : theme.fgMutedColor))
                        )
                        .frame(
                            minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                            minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(tab.fileURL == nil)
                .accessibilityLabel("Copy File Path")
                .help("Copy File Path")
                .onHover { pane.isCopyButtonHovered = $0 }

                if let path = tab.displayPath {
                    Text(path)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(theme.fgMutedColor)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .help(path)
                } else {
                    let target = store.sidebar.selectedFolderPath.map { p -> String in
                        let home = FileManager.default.homeDirectoryForCurrentUser.path
                        return p.hasPrefix(home + "/") ? "~" + String(p.dropFirst(home.count)) : p
                    } ?? "No folder selected"
                    Text("Untitled • ⌘S saves in \(target)")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.fgSubtleColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help("⌘S saves in \(target)")
                }
                Spacer()
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(theme.bg1Color.opacity(0.55))
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.subtleDividerColor).frame(height: 1)
        }
    }

    private func statusBar(tab: EditorTabModel) -> some View {
        let statusLabel: String
        let statusColor: Color
        if tab.isLoading {
            statusLabel = "Loading…"
            statusColor = theme.fgMutedColor
        } else if tab.isReadOnly {
            statusLabel = "Read-Only"
            statusColor = theme.statusForegroundColor(for: .red)
        } else if tab.isDirty {
            statusLabel = "Unsaved"
            statusColor = theme.statusForegroundColor(for: .orange)
        } else if tab.fileURL == nil {
            statusLabel = "Untitled"
            statusColor = theme.fgMutedColor
        } else {
            statusLabel = "Saved"
            statusColor = theme.statusForegroundColor(for: .green)
        }

        return HStack(spacing: 10) {
            Text("Ln \(tab.cursorLine), Col \(tab.cursorColumn)")
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(theme.fgMutedColor)

            Text("\(tab.lineCount) lines")
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(theme.fgMutedColor)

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
                    .foregroundStyle(theme.fgOnBgDimColor)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("Syntax language: \(tab.effectiveLanguage.displayName)")

            Text(statusLabel)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(statusColor)
        }
        .padding(.horizontal, 10)
        .frame(height: 22)
        .background(theme.bgDimColor.opacity(0.82))
        .overlay(alignment: .top) {
            Rectangle().fill(theme.subtleDividerColor).frame(height: 1)
        }
    }
}
