import AppKit
import FilesCore
import SwiftUI
import UniformTypeIdentifiers

public struct SidebarView: View {
    @Bindable var store: WorkspaceStore
    let theme: DotfilesThemePalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(store: WorkspaceStore, theme: DotfilesThemePalette) {
        self.store = store
        self.theme = theme
    }

    private var sidebar: SidebarModel { store.sidebar }

    private var activeLocation: TabLocation {
        store.activePane.activeTab.location
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                favoritesSection
                cloudStorageSection
                networkSharesSection
                systemSection
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 12)
        }
        .frame(width: store.sidebarWidth)
        .background(theme.bgDimColor)
        .overlay(alignment: .trailing) {
            // Resizable right edge
            Rectangle()
                .fill(theme.dividerColor)
                .frame(width: 1)
                .overlay {
                    Color.clear
                        .frame(width: 8)
                        .contentShape(Rectangle())
                        .background(CursorArea(.resizeLeftRight))
                        .gesture(
                            DragGesture(minimumDistance: 1)
                                .onChanged { value in
                                    if !store.isResizingSidebar {
                                        store.isResizingSidebar = true
                                        store.sidebarResizeStartWidth = store.sidebarWidth
                                    }
                                    let next = store.sidebarResizeStartWidth + value.translation.width
                                    store.sidebarWidth = min(max(next, 170), 340)
                                }
                                .onEnded { _ in
                                    store.isResizingSidebar = false
                                    store.persistState()
                                }
                        )
                }
        }
    }

    // MARK: - Favorites

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                DotfilesSectionHeader("Favorites", theme: theme)

                Spacer()

                Button {
                    sidebar.presentAddFavoritePanel()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(sidebar.hoveredAddFavoriteButton ? theme.fgOnBgDimColor : theme.fgMutedColor)
                        .frame(
                            minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                            minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                        )
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(sidebar.hoveredAddFavoriteButton ? theme.bg2Color : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add Folder to Favorites")
                .help("Add Folder to Favorites")
                .onHover { hovering in
                    sidebar.hoveredAddFavoriteButton = hovering
                }
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 3)

            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(sidebar.favorites.enumerated()), id: \.element.id) { index, item in
                    favoriteRow(item, index: index)
                }
            }
            .coordinateSpace(name: "favoritesList")

            // Drop zone at end of Favorites (drag a folder from a pane here to pin it)
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(sidebar.isDropTargetedOnFavoritesSection ? theme.accentColor.opacity(0.14) : Color.clear)
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(
                            sidebar.isDropTargetedOnFavoritesSection ? theme.accentColor.opacity(0.8) : Color.clear,
                            style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])
                        )
                )
                .frame(height: sidebar.isDropTargetedOnFavoritesSection ? 26 : 10)
                .overlay {
                    if sidebar.isDropTargetedOnFavoritesSection {
                        Text("Drop folder to add")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(theme.accentForegroundColor)
                    }
                }
                .animation(
                    DotfilesMotion.animation(.easeOut(duration: 0.14), reduceMotion: reduceMotion),
                    value: sidebar.isDropTargetedOnFavoritesSection
                )
                .onDrop(
                    of: [.fileURL],
                    isTargeted: Binding(
                        get: { sidebar.isDropTargetedOnFavoritesSection },
                        set: { sidebar.isDropTargetedOnFavoritesSection = $0 }
                    )
                ) { providers in
                    handleFavoritesDrop(providers: providers, beforeTargetID: nil)
                }
        }
    }

    private func favoriteRow(_ item: FavoriteItem, index: Int) -> some View {
        let rowStride: CGFloat = 28 // 26pt height + 2pt VStack spacing
        let isSelected = activeLocation == .directory(FileEntry.standardize(item.url))
        let isHovered = sidebar.hoveredFavoriteID == item.id && sidebar.draggingFavoriteID == nil
        let isFileDropTarget = sidebar.dropTargetFileFavoriteID == item.id
        let isBeingDragged = sidebar.draggingFavoriteID == item.id
        let dragOffsetY: CGFloat = isBeingDragged
            ? ((sidebar.favoriteDragPointerY - sidebar.favoriteDragGrabOffsetInRow) - CGFloat(index) * rowStride)
            : 0
        let name = item.displayName()

        return HStack(spacing: 2) {
            Button {
                store.openLocationInActivePane(.directory(item.url))
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: item.symbolName())
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(isSelected ? theme.accentForegroundColor : theme.statusForegroundColor(for: .blue))
                        .frame(width: 16)

                    Text(name)
                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(theme.fgOnBgDimColor)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 2)
                }
                .padding(.leading, 8)
                .frame(height: 26)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Favorite: \(name)")
            .accessibilityAction(named: "Remove from Favorites") {
                DotfilesMotion.withReducedMotion(reduceMotion, animation: .easeOut(duration: 0.16)) {
                    sidebar.removeFavorite(id: item.id)
                }
            }
            .help(item.path)

            SidebarActionIconButton(
                systemImage: "xmark",
                accessibilityLabel: "Remove \(name) from Favorites",
                tooltip: "Remove from Favorites",
                isRowHighlighted: isHovered || isSelected,
                theme: theme
            ) {
                DotfilesMotion.withReducedMotion(reduceMotion, animation: .easeOut(duration: 0.16)) {
                    sidebar.removeFavorite(id: item.id)
                }
            }
            .padding(.trailing, 2)
        }
        .frame(height: 26)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(
                    isFileDropTarget
                        ? theme.accentColor.opacity(0.24)
                        : (isBeingDragged
                            ? theme.bg2Color
                            : (isSelected
                                ? theme.accentColor.opacity(0.16)
                                : (isHovered ? theme.bg1Color.opacity(0.9) : Color.clear)))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(
                    isFileDropTarget
                        ? theme.accentColor
                        : (isBeingDragged ? theme.accentColor.opacity(0.55) : Color.clear),
                    lineWidth: isFileDropTarget ? 1.5 : 1
                )
        )
        .scaleEffect(isBeingDragged ? 1.02 : 1.0)
        .shadow(color: .black.opacity(isBeingDragged ? 0.28 : 0.0), radius: isBeingDragged ? 8 : 0, y: isBeingDragged ? 3 : 0)
        .offset(y: dragOffsetY)
        .zIndex(isBeingDragged ? 50 : 1)
        .animation(
            DotfilesMotion.animation(.spring(response: 0.22, dampingFraction: 0.84), reduceMotion: reduceMotion),
            value: isBeingDragged
        )
        .onHover { hovering in
            if hovering {
                sidebar.hoveredFavoriteID = item.id
            } else if sidebar.hoveredFavoriteID == item.id {
                sidebar.hoveredFavoriteID = nil
            }
        }
        .gesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .named("favoritesList"))
                .onChanged { value in
                    if sidebar.draggingFavoriteID != item.id {
                        guard let startIdx = sidebar.favorites.firstIndex(where: { $0.id == item.id }) else { return }
                        sidebar.draggingFavoriteID = item.id
                        sidebar.favoriteDragGrabOffsetInRow = value.startLocation.y - CGFloat(startIdx) * rowStride
                    }
                    sidebar.favoriteDragPointerY = value.location.y
                    guard let currentIdx = sidebar.favorites.firstIndex(where: { $0.id == item.id }) else { return }
                    let rawTarget = Int((value.location.y / rowStride).rounded(.down))
                    let targetIdx = max(0, min(sidebar.favorites.count - 1, rawTarget))
                    if targetIdx != currentIdx {
                        DotfilesMotion.withReducedMotion(reduceMotion, animation: .spring(response: 0.24, dampingFraction: 0.84)) {
                            sidebar.moveFavorite(from: currentIdx, to: targetIdx)
                        }
                    }
                }
                .onEnded { _ in
                    DotfilesMotion.withReducedMotion(reduceMotion, animation: .spring(response: 0.24, dampingFraction: 0.84)) {
                        sidebar.draggingFavoriteID = nil
                        sidebar.favoriteDragGrabOffsetInRow = 0
                        sidebar.favoriteDragPointerY = 0
                    }
                    store.persistState()
                }
        )
        .onDrop(
            of: [.fileURL],
            isTargeted: Binding(
                get: { sidebar.dropTargetFileFavoriteID == item.id },
                set: { targeted in
                    if targeted {
                        sidebar.dropTargetFileFavoriteID = item.id
                    } else if sidebar.dropTargetFileFavoriteID == item.id {
                        sidebar.dropTargetFileFavoriteID = nil
                    }
                }
            )
        ) { providers in
            sidebar.dropTargetFileFavoriteID = nil
            extractDroppedFileURLs(from: providers) { urls in
                let forceCopy = NSEvent.modifierFlags.contains(.option)
                store.handleFileDrop(urls, into: item.url, forceCopy: forceCopy)
            }
            return true
        }
        .contextMenu {
            Button("Open") {
                store.openLocationInActivePane(.directory(item.url))
            }
            Button("Open in New Tab") {
                store.openLocationInActivePane(.directory(item.url), newTab: true)
            }
            Button("Open in Split Pane") {
                store.splitActivePane(axis: .horizontal, location: .directory(item.url))
            }
            Divider()
            Button("Open in Rex Terminal") {
                store.openInRexTerminal(url: item.url)
            }
            Button("Copy Path") {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(item.path, forType: .string)
            }
            Divider()
            Button("Remove from Favorites", role: .destructive) {
                sidebar.removeFavorite(id: item.id)
            }
        }
    }

    // MARK: - Cloud Storage

    private var cloudStorageSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            DotfilesSectionHeader("Cloud Storage", theme: theme)
                .padding(.horizontal, 6)
                .padding(.bottom, 3)

            if sidebar.cloudProviders.isEmpty {
                Text("No cloud drives detected")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.fgMutedColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
            } else {
                ForEach(sidebar.cloudProviders) { provider in
                    cloudRow(provider)
                }
            }
        }
    }

    private func cloudRow(_ provider: CloudStorageProvider) -> some View {
        let isSelected = activeLocation == .directory(FileEntry.standardize(provider.url))
        let isHovered = sidebar.hoveredCloudID == provider.id

        return Button {
            store.openLocationInActivePane(.directory(provider.url))
        } label: {
            HStack(spacing: 7) {
                Image(systemName: provider.symbolName)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(isSelected ? theme.accentForegroundColor : theme.statusForegroundColor(for: .aqua))
                    .frame(width: 16)

                Text(provider.name)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(theme.fgOnBgDimColor)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer()
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? theme.accentColor.opacity(0.16) : (isHovered ? theme.bg1Color.opacity(0.9) : Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Cloud drive: \(provider.name)")
        .help(provider.url.path)
        .onHover { hovering in
            if hovering {
                sidebar.hoveredCloudID = provider.id
            } else if sidebar.hoveredCloudID == provider.id {
                sidebar.hoveredCloudID = nil
            }
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            extractDroppedFileURLs(from: providers) { urls in
                store.handleFileDrop(urls, into: provider.url, forceCopy: false)
            }
            return true
        }
        .contextMenu {
            Button("Open") {
                store.openLocationInActivePane(.directory(provider.url))
            }
            Button("Open in New Tab") {
                store.openLocationInActivePane(.directory(provider.url), newTab: true)
            }
            Button("Add to Favorites") {
                _ = sidebar.addFavorite(url: provider.url, customName: provider.name)
            }
            Divider()
            Button("Copy Path") {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(provider.url.path, forType: .string)
            }
        }
    }

    // MARK: - Network Shares (between Favorites/Cloud Storage and System)

    private var networkSharesSection: some View {
        let mounted = store.networkMonitor.mountedShares
        let savedUnmounted = sidebar.savedNetworkShares.filter { saved in
            !mounted.contains(where: { $0.matchesAddress(saved.address) })
        }

        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                DotfilesSectionHeader("Network Shares", theme: theme)

                Spacer()

                Button {
                    store.presentMountShareSheet()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(sidebar.hoveredAddNetworkShareButton ? theme.fgOnBgDimColor : theme.fgMutedColor)
                        .frame(
                            minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                            minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                        )
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(sidebar.hoveredAddNetworkShareButton ? theme.bg2Color : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Mount Network Share")
                .help("Mount Network Share (⌘K)")
                .onHover { hovering in
                    sidebar.hoveredAddNetworkShareButton = hovering
                }
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 3)

            if mounted.isEmpty && savedUnmounted.isEmpty {
                Button {
                    store.presentMountShareSheet()
                } label: {
                    Text("Click + to mount a share")
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.fgMutedColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                }
                .buttonStyle(.plain)
            } else {
                ForEach(mounted) { entry in
                    mountedShareRow(entry)
                }
                ForEach(savedUnmounted) { share in
                    savedShareRow(share)
                }
            }
        }
    }

    @ViewBuilder
    private func mountedShareRow(_ entry: NetworkEntry) -> some View {
        if case let .mountedVolume(url) = entry.kind {
            let isSelected = activeLocation == .directory(FileEntry.standardize(url))
            let isHovered = sidebar.hoveredNetworkShareID == entry.id

            HStack(spacing: 2) {
                Button {
                    store.openLocationInActivePane(.directory(url))
                } label: {
                    HStack(spacing: 7) {
                        ZStack(alignment: .bottomTrailing) {
                            Image(systemName: "externaldrive.connected.to.line.below")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(isSelected ? theme.accentForegroundColor : theme.statusForegroundColor(for: .green))
                                .frame(width: 16)
                            Circle()
                                .fill(theme.statusForegroundColor(for: .green))
                                .frame(width: 5, height: 5)
                                .offset(x: 2, y: 2)
                        }

                        Text(entry.name)
                            .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(theme.fgOnBgDimColor)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Spacer(minLength: 2)
                    }
                    .padding(.leading, 8)
                    .frame(height: 26)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Mounted share: \(entry.name)")
                .accessibilityAction(named: "Eject \(entry.name)") {
                    sidebar.ejectMountedShare(url: url)
                }
                .help(url.path)

                SidebarActionIconButton(
                    systemImage: "eject.fill",
                    accessibilityLabel: "Unmount \(entry.name)",
                    tooltip: "Unmount \(entry.name)",
                    isRowHighlighted: isHovered || isSelected,
                    theme: theme
                ) {
                    sidebar.ejectMountedShare(url: url)
                }
                .padding(.trailing, 2)
            }
            .frame(height: 26)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? theme.accentColor.opacity(0.16) : (isHovered ? theme.bg1Color.opacity(0.9) : Color.clear))
            )
            .onHover { hovering in
                if hovering {
                    sidebar.hoveredNetworkShareID = entry.id
                } else if sidebar.hoveredNetworkShareID == entry.id {
                    sidebar.hoveredNetworkShareID = nil
                }
            }
            .contextMenu {
                Button("Open") {
                    store.openLocationInActivePane(.directory(url))
                }
                Button("Open in New Tab") {
                    store.openLocationInActivePane(.directory(url), newTab: true)
                }
                if entry.subtitle.contains("://") {
                    Button("Save to Network Shares") {
                        _ = sidebar.addSavedNetworkShare(name: entry.name, address: entry.subtitle)
                    }
                }
                Divider()
                Button("Eject") {
                    sidebar.ejectMountedShare(url: url)
                }
            }
        }
    }

    private func savedShareRow(_ share: SavedNetworkShare) -> some View {
        let rowKey = share.id.uuidString
        let isHovered = sidebar.hoveredNetworkShareID == rowKey
        let isMounting = sidebar.mountingShareID == rowKey

        return HStack(spacing: 2) {
            Button {
                guard !isMounting else { return }
                store.mountSavedNetworkShare(share)
            } label: {
                HStack(spacing: 7) {
                    if isMounting {
                        ProgressView()
                            .scaleEffect(0.45)
                            .frame(width: 16, height: 16)
                    } else {
                        Image(systemName: "server.rack")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(theme.fgMutedColor)
                            .frame(width: 16)
                    }

                    Text(share.name)
                        .font(.system(size: 12.5))
                        .foregroundStyle(theme.fgOnBgDimColor)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 2)
                }
                .padding(.leading, 8)
                .frame(height: 26)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Saved share: \(share.name)")
            .accessibilityAction(named: "Remove Saved Share") {
                sidebar.removeSavedNetworkShare(id: share.id)
            }
            .help("\(share.address) — Click to mount")

            if !isMounting {
                SidebarActionIconButton(
                    systemImage: "xmark",
                    accessibilityLabel: "Remove saved share \(share.name)",
                    tooltip: "Remove Saved Share",
                    isRowHighlighted: isHovered,
                    theme: theme
                ) {
                    sidebar.removeSavedNetworkShare(id: share.id)
                }
                .padding(.trailing, 2)
            }
        }
        .frame(height: 26)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isHovered ? theme.bg1Color.opacity(0.9) : Color.clear)
        )
        .onHover { hovering in
            if hovering {
                sidebar.hoveredNetworkShareID = rowKey
            } else if sidebar.hoveredNetworkShareID == rowKey {
                sidebar.hoveredNetworkShareID = nil
            }
        }
        .contextMenu {
            Button("Mount Share") {
                store.mountSavedNetworkShare(share)
            }
            Button("Copy Server Address") {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(share.address, forType: .string)
            }
            Divider()
            Button("Remove Saved Share", role: .destructive) {
                sidebar.removeSavedNetworkShare(id: share.id)
            }
        }
    }

    // MARK: - System (no AirDrop)

    private var systemSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            DotfilesSectionHeader("System", theme: theme)
                .padding(.horizontal, 6)
                .padding(.bottom, 3)

            ForEach(sidebar.systemLocations) { location in
                systemRow(location)
            }
        }
    }

    private func systemRow(_ location: SystemLocation) -> some View {
        let targetLocation: TabLocation = {
            if let url = location.url {
                return .directory(FileEntry.standardize(url))
            }
            return .network
        }()
        let isSelected = activeLocation == targetLocation
        let isHovered = sidebar.hoveredSystemID == location.id

        return HStack(spacing: 2) {
            Button {
                store.openLocationInActivePane(targetLocation)
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: location.symbolName)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(
                            isSelected
                                ? theme.accentForegroundColor
                                : (location.kind == .trash ? theme.fgMutedColor : theme.statusForegroundColor(for: .purple))
                        )
                        .frame(width: 16)

                    Text(location.name)
                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(theme.fgOnBgDimColor)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 4)

                    if location.kind == .trash && sidebar.trashCount > 0 {
                        Text("\(sidebar.trashCount)")
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .foregroundStyle(theme.fgOnBg1Color)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(theme.bg2Color))
                    }
                }
                .padding(.leading, 8)
                .padding(.trailing, location.isEjectable ? 0 : 8)
                .frame(height: 26)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                location.kind == .trash && sidebar.trashCount > 0
                    ? "\(location.name), \(sidebar.trashCount) items"
                    : location.name
            )
            .help(location.url?.path ?? location.name)

            if location.isEjectable {
                SidebarActionIconButton(
                    systemImage: "eject.fill",
                    accessibilityLabel: "Eject \(location.name)",
                    tooltip: "Eject \(location.name)",
                    isRowHighlighted: isHovered || isSelected,
                    theme: theme
                ) {
                    sidebar.ejectVolume(location)
                }
                .padding(.trailing, 2)
            }
        }
        .frame(height: 26)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isSelected ? theme.accentColor.opacity(0.16) : (isHovered ? theme.bg1Color.opacity(0.9) : Color.clear))
        )
        .onHover { hovering in
            if hovering {
                sidebar.hoveredSystemID = location.id
            } else if sidebar.hoveredSystemID == location.id {
                sidebar.hoveredSystemID = nil
            }
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard location.kind != .network else { return false }
            extractDroppedFileURLs(from: providers) { urls in
                if location.kind == .trash {
                    Task.detached(priority: .userInitiated) {
                        try? FileTreeService.trashItems(urls)
                        await MainActor.run {
                            store.reloadAllTabs()
                        }
                    }
                } else if let url = location.url {
                    store.handleFileDrop(urls, into: url, forceCopy: false)
                }
            }
            return true
        }
        .contextMenu {
            Button("Open") {
                store.openLocationInActivePane(targetLocation)
            }
            Button("Open in New Tab") {
                store.openLocationInActivePane(targetLocation, newTab: true)
            }
            if location.kind == .trash && sidebar.trashCount > 0 {
                Divider()
                Button("Empty Trash…", role: .destructive) {
                    store.emptyTrashConfirmOpen = true
                }
            }
            if location.isEjectable {
                Divider()
                Button("Eject") {
                    sidebar.ejectVolume(location)
                }
            }
        }
    }

    // MARK: - Helpers

    private func handleFavoritesDrop(providers: [NSItemProvider], beforeTargetID: UUID?) -> Bool {
        if let draggingID = sidebar.draggingFavoriteID {
            DotfilesMotion.withReducedMotion(reduceMotion, animation: .spring(response: 0.25, dampingFraction: 0.85)) {
                sidebar.moveFavorite(id: draggingID, before: beforeTargetID)
                sidebar.draggingFavoriteID = nil
                sidebar.dropTargetFavoriteID = nil
                sidebar.isDropTargetedOnFavoritesSection = false
            }
            return true
        }
        extractDroppedFileURLs(from: providers) { urls in
            for url in urls {
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                    _ = sidebar.addFavorite(url: url)
                }
            }
            sidebar.isDropTargetedOnFavoritesSection = false
        }
        return true
    }
}

private struct SidebarActionIconButton: View {
    let systemImage: String
    let accessibilityLabel: String
    let tooltip: String
    let isRowHighlighted: Bool
    let theme: DotfilesThemePalette
    let action: () -> Void

    @StateObject private var hoverModel = DotfilesHoverModel()
    @Environment(\.isFocused) private var isFocused

    var body: some View {
        let isVisible = isRowHighlighted || hoverModel.isHovered || isFocused
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(hoverModel.isHovered ? theme.fgOnBgDimColor : theme.fgMutedColor)
                .frame(
                    minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                    minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                )
                .background(
                    Circle()
                        .fill(hoverModel.isHovered ? theme.bg3Color : (isVisible ? theme.bg2Color.opacity(0.8) : Color.clear))
                        .frame(width: 18, height: 18)
                )
                .overlay(
                    Circle()
                        .strokeBorder(isFocused ? theme.accentColor : Color.clear, lineWidth: DotfilesDesignTokens.focusRingWidth)
                        .frame(width: 20, height: 20)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(hoverModel.isHovered || isFocused ? 1.0 : (isRowHighlighted ? 0.85 : 0.001))
        .accessibilityLabel(accessibilityLabel)
        .help(tooltip)
        .onHover { hoverModel.isHovered = $0 }
    }
}

func extractDroppedFileURLs(from providers: [NSItemProvider], completion: @escaping @MainActor ([URL]) -> Void) {
    let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
    guard !fileProviders.isEmpty else { return }
    let collector = URLCollector(total: fileProviders.count, completion: completion)
    for provider in fileProviders {
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let resolved: URL?
            if let data = item as? Data {
                resolved = URL(dataRepresentation: data, relativeTo: nil)
            } else if let url = item as? URL {
                resolved = url
            } else if let str = item as? String {
                resolved = URL(fileURLWithPath: str)
            } else {
                resolved = nil
            }
            collector.record(resolved)
        }
    }
}

private final class URLCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var remaining: Int
    private var urls: [URL] = []
    private let completion: @MainActor ([URL]) -> Void

    init(total: Int, completion: @escaping @MainActor ([URL]) -> Void) {
        self.remaining = total
        self.completion = completion
    }

    func record(_ url: URL?) {
        var finished: [URL]?
        lock.lock()
        if let url { urls.append(url) }
        remaining -= 1
        if remaining == 0 {
            finished = urls
        }
        lock.unlock()
        if let finished {
            Task { @MainActor in
                self.completion(finished)
            }
        }
    }
}
