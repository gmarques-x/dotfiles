import AppKit
import CoreThemes
import SwiftUI
import UniformTypeIdentifiers

/// Native macOS Themes manager window embedded inside Core.app.
public struct ThemesView: View {
    @Bindable var model: ThemesViewModel

    public init(model: ThemesViewModel) {
        self.model = model
    }

    public var body: some View {
        NavigationSplitView {
            sidebarContent
                .navigationSplitViewColumnWidth(min: 185, ideal: 235, max: 280)
                .scrollContentBackground(.hidden)
                .background(model.theme.bgDimColor)
                .safeAreaInset(edge: .bottom) {
                    createThemeDropZone
                }
        } detail: {
            detailContent
                .background(model.theme.bgColor)
        }
        .environment(\.dotfilesTheme, model.theme)
        .preferredColorScheme(model.theme.colorScheme)
        .tint(model.theme.accentColor)
        .foregroundStyle(model.theme.fgColor)
        .frame(minWidth: 640, minHeight: 460)
        .sheet(isPresented: Binding(
            get: { model.createDraft != nil },
            set: { if !$0 { model.createDraft = nil } }
        )) {
            if let draft = model.createDraft {
                CreateThemeSheet(model: model, draft: draft)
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
    }

    // MARK: - Sidebar

    private var sidebarContent: some View {
        VStack(spacing: 0) {
            Picker("Filter", selection: $model.filter) {
                ForEach(ThemeModeFilter.allCases) { f in
                    Text(f.label).tag(f)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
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
        }
    }

    private func sidebarRow(for entry: ThemeEntry) -> some View {
        let isActive = entry.id == model.snapshot.activeThemeID
        let isDropTarget = model.targetedSidebarThemeID == entry.id
        let wallpaperCount = model.snapshot.wallpapers(for: entry.id).count

        return HStack(spacing: 9) {
            // Compact palette chip (bg + accent + secondary)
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

            VStack(alignment: .leading, spacing: 1) {
                Text(entry.name)
                    .font(.callout.weight(isActive ? .semibold : .regular))
                    .foregroundStyle(model.theme.fgColor)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(entry.mode.label)
                    if wallpaperCount > 1 {
                        Text("· \(wallpaperCount) wallpapers")
                    }
                }
                .font(.caption2)
                .foregroundStyle(model.theme.grey2Color)
            }

            Spacer(minLength: 4)

            if isActive {
                Circle()
                    .fill(model.theme.greenColor)
                    .frame(width: 7, height: 7)
                    .help("Active theme")
            }
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 4)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isDropTarget ? model.theme.accentColor.opacity(0.18) : .clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(isDropTarget ? model.theme.accentColor : .clear, lineWidth: 1.5)
        )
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
        VStack(spacing: 0) {
            Divider().overlay(model.theme.bg2Color)
            Button {
                model.pickImageFiles(allowMultiple: false, title: "Choose Wallpaper to Generate Theme") { urls in
                    if let first = urls.first {
                        model.beginCreateTheme(fromImageURL: first)
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: model.isCreateDropTargeted ? "sparkles.rectangle.stack.fill" : "plus.viewfinder")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(model.theme.accentColor)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(model.isExtractingDraft ? "Extracting Palette…" : "Create Theme")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(model.theme.fgColor)
                        Text("Drop wallpaper or click")
                            .font(.caption2)
                            .foregroundStyle(model.theme.grey2Color)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(model.isCreateDropTargeted ? model.theme.accentColor.opacity(0.18) : model.theme.bg1Color.opacity(0.75))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(
                            model.isCreateDropTargeted ? model.theme.accentColor : model.theme.bg3Color.opacity(0.8),
                            style: StrokeStyle(lineWidth: model.isCreateDropTargeted ? 1.75 : 1, dash: [4, 3])
                        )
                )
            }
            .buttonStyle(.plain)
            .padding(10)
            .background(model.theme.bgDimColor)
            .onDrop(of: [.fileURL], isTargeted: $model.isCreateDropTargeted) { providers in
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
        if let entry = model.selectedTheme {
            VStack(spacing: 0) {
                detailHeader(for: entry)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                    .background(model.theme.bgColor)
                    .zIndex(2)

                Divider().overlay(model.theme.bg2Color)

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
            .navigationTitle(entry.name)
        } else {
            ContentUnavailableView(
                "No Themes Found",
                systemImage: "paintpalette",
                description: Text("Could not locate themes/palettes.json in your dotfiles directory.")
            )
        }
    }

    private func detailHeader(for entry: ThemeEntry) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(entry.name)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(model.theme.fgColor)
                    if model.isSelectedThemeActive {
                        Label("Active", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(model.theme.greenColor.opacity(0.18))
                            .foregroundStyle(model.theme.greenColor)
                            .clipShape(Capsule())
                    }
                    if entry.isCustom {
                        Text("Custom")
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(model.theme.bg2Color)
                            .foregroundStyle(model.theme.grey2Color)
                            .clipShape(Capsule())
                    }
                }
                Text("\(entry.mode.label) · Accent: \(entry.accent.capitalized) · \(entry.id)")
                    .font(.caption)
                    .foregroundStyle(model.theme.grey2Color)
            }

            Spacer()

            if entry.isCustom {
                Button(role: .destructive) {
                    model.pendingDeleteTheme = entry
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.bordered)
                .help("Delete custom theme")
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
            .buttonStyle(.borderedProminent)
            .disabled(model.isApplying)
        }
    }

    private func heroPreview(for entry: ThemeEntry) -> some View {
        let activeWallpaper = model.selectedThemeActiveWallpaper
        return ZStack(alignment: .bottomLeading) {
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: 210)
                .overlay {
                    if let wp = activeWallpaper,
                       let nsImage = WallpaperThumbnailCache.shared.image(for: wp.fileURL, maxPixelSize: 960) {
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

            if let wp = activeWallpaper {
                HStack(spacing: 6) {
                    Image(systemName: "photo")
                        .font(.caption2)
                    Text(wp.displayName)
                        .font(.caption.weight(.medium))
                    if wp.isBuiltIn {
                        Text("Built-in")
                            .font(.caption2)
                            .opacity(0.75)
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.black.opacity(0.52), in: Capsule())
                .padding(10)
                .allowsHitTesting(false)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(model.theme.bg3Color.opacity(0.7), lineWidth: 1)
                .allowsHitTesting(false)
        )
    }

    private func paletteStrip(for entry: ThemeEntry) -> some View {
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
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(ThemesViewModel.color(fromHex: hex))
                        .frame(height: 22)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(model.theme.bg3Color.opacity(0.6), lineWidth: 0.75)
                        )
                    Text(label)
                        .font(.system(size: 10))
                        .foregroundStyle(model.theme.grey2Color)
                }
                .help("\(label): \(hex)")
            }
        }
    }

    private func wallpaperShelf(for entry: ThemeEntry) -> some View {
        let wallpapers = model.selectedThemeWallpapers
        let selectedID = model.selectedThemeActiveWallpaper?.id
        let columns = [GridItem(.adaptive(minimum: 144, maximum: 185), spacing: 12)]

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Wallpapers for \(entry.name)")
                    .font(.headline)
                    .foregroundStyle(model.theme.fgColor)
                Spacer()
                Text("Drop images here to add to this theme")
                    .font(.caption)
                    .foregroundStyle(model.theme.grey2Color)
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
                    .fill(model.isShelfDropTargeted ? model.theme.accentColor.opacity(0.10) : model.theme.bg1Color.opacity(0.55))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        model.isShelfDropTargeted ? model.theme.accentColor : model.theme.bg2Color,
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
        let canDelete = !item.isBuiltIn && (
            !(model.selectedTheme?.isCustom ?? false) || model.selectedThemeWallpapers.count > 1
        )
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
                                if let thumb = WallpaperThumbnailCache.shared.image(for: item.fileURL, maxPixelSize: 360) {
                                    Image(nsImage: thumb)
                                        .resizable()
                                        .scaledToFill()
                                        .allowsHitTesting(false)
                                } else {
                                    Rectangle()
                                        .fill(model.theme.bg2Color)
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
                                .background(.black.opacity(0.55), in: Capsule())
                                .padding(6)
                                .allowsHitTesting(false)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(isSelected ? model.theme.accentColor : model.theme.bg3Color.opacity(0.5), lineWidth: isSelected ? 2.5 : 1)
                            .allowsHitTesting(false)
                    )

                    HStack(spacing: 4) {
                        Text(item.displayName)
                            .font(.caption.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(model.theme.fgColor)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(model.theme.accentColor)
                        }
                    }
                }
            }
            .buttonStyle(.plain)

            if canDelete && model.hoveredWallpaperID == item.id {
                Button {
                    model.removeWallpaper(item, fromThemeID: themeID)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.white, .black.opacity(0.65))
                }
                .buttonStyle(.plain)
                .padding(5)
                .help("Remove wallpaper from shelf")
            }
        }
        .onHover { hovering in
            if hovering {
                model.hoveredWallpaperID = item.id
            } else if model.hoveredWallpaperID == item.id {
                model.hoveredWallpaperID = nil
            }
        }
    }

    private func addWallpaperCard(forThemeID themeID: String) -> some View {
        Button {
            model.pickImageFiles(allowMultiple: true, title: "Add Wallpaper to Theme") { urls in
                if !urls.isEmpty {
                    model.importWallpapers(urls, intoThemeID: themeID)
                }
            }
        } label: {
            VStack(spacing: 6) {
                Image(systemName: "photo.badge.plus")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(model.theme.accentColor)
                Text("Add Wallpaper")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(model.theme.fgColor)
                Text("Drop or browse")
                    .font(.caption2)
                    .foregroundStyle(model.theme.grey2Color)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 108)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(model.theme.bgColor.opacity(0.5))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(model.theme.bg3Color, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Footer Status Bar

    @ViewBuilder
    private var footerBar: some View {
        if model.isApplying || !model.targetStatuses.isEmpty || model.statusNotice != nil {
            VStack(spacing: 0) {
                Divider().overlay(model.theme.bg2Color)
                VStack(alignment: .leading, spacing: 6) {
                    if let notice = model.statusNotice {
                        HStack(spacing: 6) {
                            Image(systemName: noticeIcon(for: notice.tone))
                                .foregroundStyle(noticeColor(for: notice.tone))
                                .font(.caption)
                            Text(notice.message)
                                .font(.caption)
                                .foregroundStyle(model.theme.fgColor)
                                .lineLimit(2)
                            Spacer()
                            if let macosEv = model.targetStatuses["macos"],
                               macosEv.status == "warn",
                               macosEv.detail.localizedCaseInsensitiveContains("Full Disk Access"),
                               let url = CorePermission.fullDiskAccess.settingsURL {
                                Button("Open Full Disk Access") {
                                    NSWorkspace.shared.open(url)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                    }

                    if !model.targetStatuses.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(ThemesViewModel.orderedTargets, id: \.self) { target in
                                if let ev = model.targetStatuses[target] {
                                    HStack(spacing: 3) {
                                        Image(systemName: targetSymbol(for: ev.status))
                                            .font(.system(size: 9, weight: .bold))
                                        Text(target)
                                            .font(.system(size: 10, weight: .medium))
                                    }
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(targetColor(for: ev.status).opacity(0.16))
                                    .foregroundStyle(targetColor(for: ev.status))
                                    .clipShape(Capsule())
                                    .help(ev.detail)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(model.theme.bgDimColor)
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
        switch tone {
        case .info: return model.theme.blueColor
        case .success: return model.theme.greenColor
        case .warning: return model.theme.yellowColor
        case .error: return model.theme.redColor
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

    private func targetColor(for status: String) -> Color {
        switch status {
        case "done": return model.theme.greenColor
        case "warn": return model.theme.yellowColor
        case "error": return model.theme.redColor
        default: return model.theme.grey2Color
        }
    }
}
