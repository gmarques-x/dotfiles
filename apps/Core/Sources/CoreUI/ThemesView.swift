import AppKit
import CoreThemes
import DotfilesUI
import SwiftUI
import UniformTypeIdentifiers

/// Native macOS Themes manager window embedded inside Core.app, built on the unified 40pt `DotfilesTopBar` shell.
public struct ThemesView: View {
    @Bindable var model: ThemesViewModel

    public init(model: ThemesViewModel) {
        self.model = model
    }

    public var body: some View {
        let theme = model.theme
        let _ = WallpaperThumbnailCache.shared.revision
        let activeEntry = model.snapshot.theme(for: model.snapshot.activeThemeID)

        VStack(spacing: 0) {
            DotfilesTopBar(theme: theme) {
                HStack(spacing: 10) {
                    Text("Themes")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.fgOnBgDimColor)

                    if let activeEntry {
                        DotfilesStatusPill(
                            "Active: \(activeEntry.name)",
                            semantic: .green,
                            systemImage: "checkmark.circle.fill",
                            theme: theme
                        )
                        .accessibilityLabel("Active theme: \(activeEntry.name)")
                    }
                }
            }

            HStack(spacing: 0) {
                sidebarPane
                    .frame(width: 235)
                    .background(theme.bgDimColor)

                Rectangle()
                    .fill(theme.dividerColor)
                    .frame(width: 1)

                detailContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(theme.bgColor)
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .environment(\.dotfilesTheme, theme)
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.accentColor)
        .foregroundStyle(theme.fgOnBgColor)
        .frame(minWidth: 640, minHeight: 460)
        .sheet(isPresented: Binding(
            get: { model.createDraft != nil },
            set: { if !$0 { model.dismissCreateDraft() } }
        )) {
            if let draft = model.createDraft {
                CreateThemeSheet(model: model, draft: draft)
                    .interactiveDismissDisabled(model.isSavingDraft)
            }
        }
        .confirmationDialog(
            "Delete Custom Theme?",
            isPresented: Binding(
                get: { model.pendingDeleteTheme != nil },
                set: { if !$0 { model.pendingDeleteTheme = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let target = model.pendingDeleteTheme {
                Button("Delete “\(target.name)”", role: .destructive) {
                    model.deleteCustomTheme(target)
                }
            }
            Button("Cancel", role: .cancel) {
                model.pendingDeleteTheme = nil
            }
        } message: {
            Text("This removes the custom theme and any unreferenced wallpapers copied for it. If it is currently active, Core will switch back to Everforest Dark.")
        }
        .confirmationDialog(
            "Delete Wallpaper?",
            isPresented: Binding(
                get: { model.pendingDeleteWallpaper != nil },
                set: { if !$0 { model.pendingDeleteWallpaper = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let pending = model.pendingDeleteWallpaper {
                Button("Delete “\(pending.item.displayName)”", role: .destructive) {
                    model.removeWallpaper(pending.item, fromThemeID: pending.themeID)
                }
            }
            Button("Cancel", role: .cancel) {
                model.pendingDeleteWallpaper = nil
            }
        } message: {
            if let pending = model.pendingDeleteWallpaper {
                Text("This permanently removes “\(pending.item.displayName)” from this theme's wallpaper shelf.")
            }
        }
    }

    // MARK: - Sidebar

    private var sidebarPane: some View {
        VStack(spacing: 0) {
            Picker("Filter", selection: $model.filter) {
                ForEach(ThemeModeFilter.allCases) { f in
                    Text(f.label).tag(f)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("Filter themes by appearance")
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 8)

            List(selection: Binding<String?>(
                get: { model.selectedThemeID },
                set: { if let id = $0 { model.selectedThemeID = id } }
            )) {
                Section("Built-in") {
                    ForEach(model.filteredBuiltInThemes) { entry in
                        sidebarRow(for: entry)
                            .tag(entry.id)
                    }
                }

                if !model.filteredCustomThemes.isEmpty {
                    Section("Custom") {
                        ForEach(model.filteredCustomThemes) { entry in
                            sidebarRow(for: entry)
                                .tag(entry.id)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)

            createThemeDropZone
        }
    }

    private func sidebarRow(for entry: ThemeEntry) -> some View {
        let theme = model.theme
        let isActive = entry.id == model.snapshot.activeThemeID
        let isDropTarget = model.targetedSidebarThemeID == entry.id
        let wallpaperCount = model.snapshot.wallpapers(for: entry.id).count

        return HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(ThemesViewModel.color(fromHex: entry.bg))
                    .frame(width: 28, height: 22)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(ThemesViewModel.color(fromHex: entry.bg3), lineWidth: 0.75)
                    )
                HStack(spacing: 3) {
                    Circle()
                        .fill(ThemesViewModel.color(fromHex: entry.accentHex))
                        .frame(width: 7, height: 7)
                    Circle()
                        .fill(ThemesViewModel.color(fromHex: entry.fg))
                        .frame(width: 5, height: 5)
                        .opacity(0.85)
                }
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(entry.name)
                    .font(.callout.weight(isActive ? .semibold : .regular))
                    .foregroundStyle(theme.fgOnBgDimColor)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(entry.mode.label)
                    if wallpaperCount > 1 {
                        Text("· \(wallpaperCount) wallpapers")
                    }
                }
                .font(.caption2)
                .foregroundStyle(theme.fgMutedColor)
            }

            Spacer(minLength: 4)

            if isActive {
                Circle()
                    .fill(theme.statusForegroundColor(for: .green))
                    .frame(width: 7, height: 7)
                    .help("Active theme")
                    .accessibilityLabel("Active")
            }
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 4)
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                .fill(isDropTarget ? theme.accentColor.opacity(0.18) : .clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                .stroke(isDropTarget ? theme.accentColor : .clear, lineWidth: 1.5)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(entry.name), \(entry.mode.label)\(isActive ? ", active" : "")")
        .onDrop(of: [.fileURL], isTargeted: Binding(
            get: { model.targetedSidebarThemeID == entry.id },
            set: { targeted in
                if targeted {
                    model.targetedSidebarThemeID = entry.id
                } else if model.targetedSidebarThemeID == entry.id {
                    model.targetedSidebarThemeID = nil
                }
            }
        )) { providers in
            ThemesViewModel.extractDroppedFileURLs(from: providers) { urls in
                model.importWallpapers(urls, intoThemeID: entry.id)
            }
            return true
        }
    }

    private var createThemeDropZone: some View {
        let theme = model.theme
        return VStack(spacing: 0) {
            Rectangle()
                .fill(theme.dividerColor)
                .frame(height: 1)

            Button {
                model.pickImageFiles(allowMultiple: false, title: "Choose Wallpaper to Generate Theme") { urls in
                    if let first = urls.first {
                        model.beginCreateTheme(fromImageURL: first)
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if model.isExtractingDraft {
                        ProgressView()
                            .controlSize(.small)
                            .frame(width: 18, height: 18)
                    } else {
                        Image(systemName: model.isCreateDropTargeted ? "sparkles.rectangle.stack.fill" : "plus.viewfinder")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(theme.accentForegroundColor)
                            .accessibilityHidden(true)
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        Text(model.isExtractingDraft ? "Extracting Palette…" : "Create Theme")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.fgOnBg1Color)
                        Text(model.isExtractingDraft ? "Analyzing wallpaper colors" : "Drop wallpaper or click")
                            .font(.caption2)
                            .foregroundStyle(theme.fgMutedColor)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(model.isCreateDropTargeted ? theme.accentColor.opacity(0.18) : theme.bg1Color)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(
                            model.isCreateDropTargeted ? theme.accentColor : theme.cardBorderColor,
                            style: StrokeStyle(lineWidth: model.isCreateDropTargeted ? 1.75 : 1, dash: [4, 3])
                        )
                )
            }
            .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 9))
            .disabled(model.isExtractingDraft)
            .opacity(model.isExtractingDraft ? 0.72 : 1.0)
            .accessibilityLabel(model.isExtractingDraft ? "Extracting palette from wallpaper" : "Create custom theme from wallpaper")
            .padding(10)
            .background(theme.bgDimColor)
            .onDrop(of: [.fileURL], isTargeted: $model.isCreateDropTargeted) { providers in
                guard !model.isExtractingDraft else { return false }
                ThemesViewModel.extractDroppedFileURLs(from: providers) { urls in
                    if let first = urls.first {
                        model.beginCreateTheme(fromImageURL: first)
                    }
                }
                return true
            }
        }
    }

    // MARK: - Detail Pane

    @ViewBuilder
    private var detailContent: some View {
        let theme = model.theme
        if let entry = model.selectedTheme {
            VStack(spacing: 0) {
                detailHeader(for: entry)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                    .background(theme.bgColor)
                    .zIndex(2)

                Rectangle()
                    .fill(theme.dividerColor)
                    .frame(height: 1)

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        heroPreview(for: entry)
                        paletteStrip(for: entry)
                        wallpaperShelf(for: entry)
                    }
                    .padding(20)
                }

                footerBar
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "paintpalette")
                    .font(.largeTitle)
                    .foregroundStyle(theme.fgMutedColor)
                    .accessibilityHidden(true)
                Text("No Themes Found")
                    .font(.headline)
                    .foregroundStyle(theme.fgOnBgColor)
                Text("Could not locate themes/palettes.json in your dotfiles directory.")
                    .font(.callout)
                    .foregroundStyle(theme.fgMutedColor)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func detailHeader(for entry: ThemeEntry) -> some View {
        let theme = model.theme
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(entry.name)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(theme.fgOnBgColor)
                    if model.isSelectedThemeActive {
                        DotfilesStatusPill(
                            "Active",
                            semantic: .green,
                            systemImage: "checkmark.circle.fill",
                            theme: theme
                        )
                    }
                    if entry.isCustom {
                        Text("Custom")
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(theme.bg2Color)
                            .foregroundStyle(theme.fgMutedColor)
                            .clipShape(Capsule())
                    }
                }
                Text("\(entry.mode.label) · Accent: \(entry.accent.capitalized) · \(entry.id)")
                    .font(.caption)
                    .foregroundStyle(theme.fgMutedColor)
            }

            Spacer()

            if entry.isCustom {
                Button(role: .destructive) {
                    model.pendingDeleteTheme = entry
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .buttonStyle(SuiteButtonStyle(.danger, size: .regular, theme: theme))
                .help("Delete custom theme")
                .accessibilityLabel("Delete custom theme \(entry.name)")
                .disabled(model.isApplying)
            }

            Button {
                model.applyTheme(id: entry.id)
            } label: {
                if model.isApplying {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Applying…")
                    }
                } else {
                    Text(model.isSelectedThemeActive ? "Re-apply Theme" : "Apply Theme")
                }
            }
            .buttonStyle(SuiteButtonStyle(.primary, size: .regular, theme: theme))
            .disabled(model.isApplying)
        }
    }

    private func heroPreview(for entry: ThemeEntry) -> some View {
        let theme = model.theme
        let activeWallpaper = model.selectedThemeActiveWallpaper
        let cachedImage = activeWallpaper.flatMap {
            WallpaperThumbnailCache.shared.cachedImage(for: $0.fileURL, maxPixelSize: 960)
        }

        return ZStack(alignment: .bottomLeading) {
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: 210)
                .overlay {
                    if let nsImage = cachedImage {
                        Image(nsImage: nsImage)
                            .resizable()
                            .scaledToFill()
                            .allowsHitTesting(false)
                    } else {
                        LinearGradient(
                            colors: [
                                ThemesViewModel.color(fromHex: entry.bgDim),
                                ThemesViewModel.color(fromHex: entry.bg2)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        .allowsHitTesting(false)
                    }
                }
                .clipped()
                .task(id: activeWallpaper?.fileURL) {
                    if let wp = activeWallpaper {
                        WallpaperThumbnailCache.shared.loadImage(for: wp.fileURL, maxPixelSize: 960)
                    }
                }

            if let wp = activeWallpaper {
                HStack(spacing: 6) {
                    Image(systemName: "photo")
                        .font(.caption2)
                        .accessibilityHidden(true)
                    Text(wp.displayName)
                        .font(.caption.weight(.medium))
                    if wp.isBuiltIn {
                        Text("Built-in")
                            .font(.caption2)
                            .opacity(0.85)
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.black.opacity(0.62), in: Capsule())
                .padding(10)
                .allowsHitTesting(false)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(theme.cardBorderColor, lineWidth: 1)
                .allowsHitTesting(false)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Wallpaper preview for \(entry.name)\(activeWallpaper.map { ", \($0.displayName)" } ?? "")")
    }

    private func paletteStrip(for entry: ThemeEntry) -> some View {
        let theme = model.theme
        let swatches: [(String, String)] = [
            ("bg", entry.bg),
            ("fg", entry.fg),
            ("red", entry.red),
            ("orange", entry.orange),
            ("yellow", entry.yellow),
            ("green", entry.green),
            ("aqua", entry.aqua),
            ("blue", entry.blue),
            ("purple", entry.purple)
        ]

        return HStack(spacing: 8) {
            ForEach(swatches, id: \.0) { label, hex in
                VStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                        .fill(ThemesViewModel.color(fromHex: hex))
                        .frame(height: 22)
                        .overlay(
                            RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                                .stroke(theme.cardBorderColor, lineWidth: 0.75)
                        )
                    Text(label)
                        .font(.system(size: 10))
                        .foregroundStyle(theme.fgMutedColor)
                }
                .help("\(label): \(hex)")
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(label) color \(hex)")
            }
        }
    }

    private func wallpaperShelf(for entry: ThemeEntry) -> some View {
        let theme = model.theme
        let wallpapers = model.selectedThemeWallpapers
        let selectedID = model.selectedThemeActiveWallpaper?.id
        let columns = [GridItem(.adaptive(minimum: 144, maximum: 185), spacing: 12)]

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Wallpapers for \(entry.name)")
                    .font(.headline)
                    .foregroundStyle(theme.fgOnBgColor)
                Spacer()
                Text("Drop images here to add to this theme")
                    .font(.caption)
                    .foregroundStyle(theme.fgMutedColor)
            }

            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(wallpapers) { item in
                    wallpaperCard(item: item, isSelected: item.id == selectedID, themeID: entry.id)
                }

                addWallpaperCard(forThemeID: entry.id)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(model.isShelfDropTargeted ? theme.accentColor.opacity(0.12) : theme.bg1Color)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        model.isShelfDropTargeted ? theme.accentColor : theme.cardBorderColor,
                        lineWidth: model.isShelfDropTargeted ? 2 : 1
                    )
            )
            .onDrop(of: [.fileURL], isTargeted: $model.isShelfDropTargeted) { providers in
                ThemesViewModel.extractDroppedFileURLs(from: providers) { urls in
                    model.importWallpapers(urls, intoThemeID: entry.id)
                }
                return true
            }
        }
    }

    private func wallpaperCard(item: WallpaperItem, isSelected: Bool, themeID: String) -> some View {
        let theme = model.theme
        let canDelete = !item.isBuiltIn && (
            !(model.selectedTheme?.isCustom ?? false) || model.selectedThemeWallpapers.count > 1
        )
        let cachedThumb = WallpaperThumbnailCache.shared.cachedImage(for: item.fileURL, maxPixelSize: 360)

        return ZStack(alignment: .topTrailing) {
            Button {
                model.selectWallpaper(item, forThemeID: themeID)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    ZStack(alignment: .bottomLeading) {
                        Color.clear
                            .frame(height: 86)
                            .frame(maxWidth: .infinity)
                            .overlay {
                                if let thumb = cachedThumb {
                                    Image(nsImage: thumb)
                                        .resizable()
                                        .scaledToFill()
                                        .allowsHitTesting(false)
                                } else {
                                    Rectangle()
                                        .fill(theme.bg2Color)
                                        .allowsHitTesting(false)
                                }
                            }
                            .clipped()

                        if item.isBuiltIn {
                            Text("Default")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.black.opacity(0.62), in: Capsule())
                                .padding(6)
                                .allowsHitTesting(false)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(isSelected ? theme.accentColor : theme.cardBorderColor, lineWidth: isSelected ? 2.5 : 1)
                            .allowsHitTesting(false)
                    )

                    HStack(spacing: 4) {
                        Text(item.displayName)
                            .font(.caption.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(theme.fgOnBg1Color)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(theme.accentForegroundColor)
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
            .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 8))
            .accessibilityLabel("\(item.displayName)\(isSelected ? ", selected" : "")")
            .task(id: item.fileURL) {
                WallpaperThumbnailCache.shared.loadImage(for: item.fileURL, maxPixelSize: 360)
            }

            if canDelete {
                Button(role: .destructive) {
                    model.pendingDeleteWallpaper = PendingDeleteWallpaper(item: item, themeID: themeID)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white, .black.opacity(0.75))
                        .frame(
                            minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                            minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 12))
                .padding(3)
                .help("Delete wallpaper…")
                .accessibilityLabel("Delete wallpaper \(item.displayName)")
            }
        }
        .contextMenu {
            Button("Select Wallpaper") {
                model.selectWallpaper(item, forThemeID: themeID)
            }
            if canDelete {
                Divider()
                Button("Delete Wallpaper…", role: .destructive) {
                    model.pendingDeleteWallpaper = PendingDeleteWallpaper(item: item, themeID: themeID)
                }
            }
        }
    }

    private func addWallpaperCard(forThemeID themeID: String) -> some View {
        let theme = model.theme
        return Button {
            model.pickImageFiles(allowMultiple: true, title: "Add Wallpaper to Theme") { urls in
                if !urls.isEmpty {
                    model.importWallpapers(urls, intoThemeID: themeID)
                }
            }
        } label: {
            VStack(spacing: 6) {
                Image(systemName: "photo.badge.plus")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(theme.accentForegroundColor)
                    .accessibilityHidden(true)
                Text("Add Wallpaper")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(theme.fgOnBg1Color)
                Text("Drop or browse")
                    .font(.caption2)
                    .foregroundStyle(theme.fgMutedColor)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 108)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(theme.bgColor.opacity(0.65))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(theme.cardBorderColor, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            )
        }
        .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 8))
        .accessibilityLabel("Add wallpaper to theme")
    }

    // MARK: - Footer Status Bar

    @ViewBuilder
    private var footerBar: some View {
        let theme = model.theme
        if model.isApplying || !model.targetStatuses.isEmpty || model.statusNotice != nil {
            VStack(spacing: 0) {
                Rectangle()
                    .fill(theme.dividerColor)
                    .frame(height: 1)

                VStack(alignment: .leading, spacing: 6) {
                    if let notice = model.statusNotice {
                        HStack(spacing: 6) {
                            Image(systemName: noticeIcon(for: notice.tone))
                                .foregroundStyle(noticeColor(for: notice.tone))
                                .font(.caption)
                                .accessibilityHidden(true)
                            Text(notice.message)
                                .font(.caption)
                                .foregroundStyle(theme.fgOnBgDimColor)
                                .lineLimit(2)
                            Spacer()
                            if let macosEv = model.targetStatuses["macos"],
                               macosEv.status == "warn",
                               macosEv.detail.localizedCaseInsensitiveContains("Full Disk Access"),
                               let url = CorePermission.fullDiskAccess.settingsURL {
                                Button("Open Full Disk Access") {
                                    NSWorkspace.shared.open(url)
                                }
                                .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                            }
                        }
                    }

                    if !model.targetStatuses.isEmpty {
                        DotfilesFlowLayout(spacing: 6, lineSpacing: 6) {
                            ForEach(ThemesViewModel.orderedTargets, id: \.self) { target in
                                if let ev = model.targetStatuses[target] {
                                    DotfilesStatusPill(
                                        target,
                                        semantic: targetSemantic(for: ev.status),
                                        systemImage: targetSymbol(for: ev.status),
                                        theme: theme
                                    )
                                    .help(ev.detail)
                                    .accessibilityLabel("\(target): \(ev.status)")
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(theme.bgDimColor)
            }
        }
    }

    private func noticeIcon(for tone: ThemesNotice.Tone) -> String {
        switch tone {
        case .info: return "info.circle.fill"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    private func noticeColor(for tone: ThemesNotice.Tone) -> Color {
        let theme = model.theme
        switch tone {
        case .info: return theme.statusForegroundColor(for: .blue)
        case .success: return theme.statusForegroundColor(for: .green)
        case .warning: return theme.statusForegroundColor(for: .yellow)
        case .error: return theme.statusForegroundColor(for: .red)
        }
    }

    private func targetSymbol(for status: String) -> String {
        switch status {
        case "done": return "checkmark"
        case "warn": return "exclamationmark"
        case "error": return "xmark"
        default: return "ellipsis"
        }
    }

    private func targetSemantic(for status: String) -> DotfilesSemanticColor {
        switch status {
        case "done": return .green
        case "warn": return .yellow
        case "error": return .red
        default: return .blue
        }
    }
}
