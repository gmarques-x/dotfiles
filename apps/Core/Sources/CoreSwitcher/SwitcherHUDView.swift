import AppKit
import CoreConfig
import SwiftUI

@MainActor
@Observable
public final class SwitcherHUDViewModel {
    public var state = SwitcherState()
    public var config = SwitcherConfig()
    public var screenRecordingGranted = true
    public var keyboardLayoutSnapshot: KeyboardLayoutSnapshot = KeyboardLayoutResolver.shared.currentSnapshot
    public var keyboardLayoutRevision: Int = KeyboardLayoutResolver.shared.currentRevision
    public var maxPanelWidth: CGFloat = 1440
    public var maxPanelHeight: CGFloat = 800
    public let thumbnailCache: WindowThumbnailCache

    public var onSelectIndex: ((Int) -> Void)?
    public var onCommitIndex: ((Int) -> Void)?

    private var hoverGate = HoverDeadzoneGate(threshold: 6.0)

    public init(thumbnailCache: WindowThumbnailCache) {
        self.thumbnailCache = thumbnailCache
    }

    public func applyKeyboardLayout(_ snapshot: KeyboardLayoutSnapshot) {
        keyboardLayoutSnapshot = snapshot
        keyboardLayoutRevision = snapshot.revision
    }

    public var layoutMetrics: SwitcherHUDLayoutMetrics {
        SwitcherHUDLayoutMetrics(
            itemCount: state.items.count,
            configuredThumbnailWidth: config.thumbnailWidth,
            configuredMaxColumns: config.maxColumns,
            maxPanelWidth: maxPanelWidth,
            maxPanelHeight: maxPanelHeight,
            showScreenRecordingWarning: !screenRecordingGranted
        )
    }

    public var effectiveColumnCount: Int {
        layoutMetrics.columnCount
    }

    public func suppressHoverSelection(at pointerLocation: CGPoint) {
        hoverGate.suppressUntilMove(from: pointerLocation)
    }

    public func handleCardHover(index: Int, pointerLocation: CGPoint) {
        guard hoverGate.evaluate(pointerLocation: pointerLocation) else { return }
        guard state.selectedIndex != index else { return }
        onSelectIndex?(index)
    }
}

public struct SwitcherHUDView: View {
    @Bindable var model: SwitcherHUDViewModel

    public init(model: SwitcherHUDViewModel) {
        self.model = model
    }

    public var body: some View {
        let metrics = model.layoutMetrics
        let columns = Array(
            repeating: GridItem(.fixed(metrics.cardWidth), spacing: SwitcherHUDLayoutMetrics.gridSpacing, alignment: .top),
            count: metrics.columnCount
        )
        let _ = model.keyboardLayoutRevision
        let footerShortcuts = SwitcherFooterHints.hints(
            for: model.state.selectedItem,
            layout: model.keyboardLayoutSnapshot
        )

        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "macwindow.on.rectangle")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                Text("Window Switcher")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)

                Spacer(minLength: 12)

                Text("\(model.state.items.count) \(model.state.items.count == 1 ? "window" : "windows")")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .frame(width: metrics.footerWidth)

            Divider()
                .frame(width: metrics.footerWidth)

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: metrics.hasVerticalOverflow) {
                    LazyVGrid(columns: columns, spacing: SwitcherHUDLayoutMetrics.gridSpacing) {
                        ForEach(Array(model.state.items.enumerated()), id: \.element.id) { index, item in
                            SwitcherCardView(
                                item: item,
                                isSelected: index == model.state.selectedIndex,
                                metrics: metrics,
                                showAppIcon: model.config.showAppIcons,
                                thumbnail: thumbnail(for: item),
                                isLoadingThumbnail: isLoadingThumbnail(for: item)
                            )
                            .id(item.id)
                            .onContinuousHover(coordinateSpace: .local) { phase in
                                if case .active = phase {
                                    model.handleCardHover(index: index, pointerLocation: NSEvent.mouseLocation)
                                }
                            }
                            .onTapGesture {
                                model.onCommitIndex?(index)
                            }
                        }
                    }
                    .padding(SwitcherHUDLayoutMetrics.gridInset)
                    .padding(.bottom, metrics.hasVerticalOverflow ? 8 : 0)
                }
                .frame(width: metrics.gridWidth, height: metrics.scrollHeight)
                .mask(
                    Group {
                        if metrics.hasVerticalOverflow {
                            LinearGradient(
                                stops: [
                                    .init(color: .black, location: 0.0),
                                    .init(color: .black, location: 0.92),
                                    .init(color: .clear, location: 1.0)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        } else {
                            Rectangle()
                        }
                    }
                )
                .onAppear {
                    scrollToSelected(proxy: proxy, animated: false)
                }
                .onChange(of: model.state.selectedIndex) { _, _ in
                    scrollToSelected(proxy: proxy, animated: true)
                }
                .onChange(of: model.state.items.count) { _, _ in
                    scrollToSelected(proxy: proxy, animated: true)
                }
            }

            VStack(spacing: 8) {
                Divider()

                if !model.screenRecordingGranted {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.orange)
                        Text("Grant Screen Recording in Settings for live previews.")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.orange.opacity(0.12))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.orange.opacity(0.55), lineWidth: 1)
                    )
                    .accessibilityElement(children: .combine)
                }

                FooterFlowLayout(horizontalSpacing: 12, verticalSpacing: 6) {
                    ForEach(footerShortcuts) { shortcut in
                        FooterShortcutHintView(shortcut: shortcut)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .frame(width: metrics.footerWidth)
        }
        .padding(SwitcherHUDLayoutMetrics.hudPadding)
        .background(
            .regularMaterial,
            in: RoundedRectangle(cornerRadius: SwitcherHUDLayoutMetrics.hudCornerRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: SwitcherHUDLayoutMetrics.hudCornerRadius, style: .continuous)
                .strokeBorder(
                    model.screenRecordingGranted
                        ? Color.primary.opacity(0.16)
                        : Color.orange.opacity(0.65),
                    lineWidth: 1
                )
        )
    }

    private func scrollToSelected(proxy: ScrollViewProxy, animated: Bool) {
        guard let selectedID = model.state.selectedItem?.id else { return }
        if animated {
            withAnimation(.easeOut(duration: 0.12)) {
                proxy.scrollTo(selectedID, anchor: .center)
            }
        } else {
            proxy.scrollTo(selectedID, anchor: .center)
        }
    }

    private func thumbnail(for item: SwitcherItem) -> NSImage? {
        switch item {
        case .window(let win):
            return model.thumbnailCache.thumbnail(for: win.windowID)
        case .windowlessApp:
            return nil
        }
    }

    private func isLoadingThumbnail(for item: SwitcherItem) -> Bool {
        guard model.screenRecordingGranted else { return false }
        switch item {
        case .window(let win):
            return model.thumbnailCache.isLoading(windowID: win.windowID)
        case .windowlessApp:
            return false
        }
    }
}

private struct FooterShortcutHintView: View {
    let shortcut: SwitcherFooterShortcut

    var body: some View {
        HStack(spacing: 5) {
            Text(shortcut.key)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(.primary)
                .frame(minWidth: 20, minHeight: 20)
                .padding(.horizontal, 5)
                .background(
                    RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.85))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.75)
                )

            Text(shortcut.label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .opacity(shortcut.isEnabled ? 1.0 : 0.40)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(shortcut.accessibilityLabel)
        .accessibilityAddTraits(shortcut.isEnabled ? [] : .isStaticText)
    }
}

private struct FooterFlowLayout: Layout {
    let horizontalSpacing: CGFloat
    let verticalSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = computeRows(maxWidth: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.enumerated().reduce(CGFloat(0)) { partial, entry in
            partial + entry.element.height + (entry.offset > 0 ? verticalSpacing : 0)
        }
        return CGSize(width: min(width, proposal.width ?? width), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = computeRows(maxWidth: bounds.width, subviews: subviews)
        var y = bounds.minY
        for row in rows {
            var x = bounds.minX + floor((bounds.width - row.width) / 2)
            for item in row.items {
                let itemY = y + floor((row.height - item.size.height) / 2)
                subviews[item.index].place(
                    at: CGPoint(x: x, y: itemY),
                    proposal: ProposedViewSize(item.size)
                )
                x += item.size.width + horizontalSpacing
            }
            y += row.height + verticalSpacing
        }
    }

    private struct RowItem {
        let index: Int
        let size: CGSize
    }

    private struct Row {
        var items: [RowItem] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func computeRows(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()

        for (index, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)
            let addedWidth = current.items.isEmpty ? size.width : (current.width + horizontalSpacing + size.width)
            if !current.items.isEmpty && addedWidth > maxWidth {
                rows.append(current)
                current = Row(items: [RowItem(index: index, size: size)], width: size.width, height: size.height)
            } else {
                current.items.append(RowItem(index: index, size: size))
                current.width = addedWidth
                current.height = max(current.height, size.height)
            }
        }
        if !current.items.isEmpty {
            rows.append(current)
        }
        return rows
    }
}

private struct SwitcherCardView: View {
    let item: SwitcherItem
    let isSelected: Bool
    let metrics: SwitcherHUDLayoutMetrics
    let showAppIcon: Bool
    let thumbnail: NSImage?
    let isLoadingThumbnail: Bool

    var body: some View {
        let presentation = SwitcherCardPresentation(item: item)
        let previewRadius = SwitcherHUDLayoutMetrics.previewCornerRadius
        let cardRadius = SwitcherHUDLayoutMetrics.cardCornerRadius
        let thumbRadius = SwitcherHUDLayoutMetrics.thumbnailCornerRadius

        VStack(alignment: .leading, spacing: SwitcherHUDLayoutMetrics.cardFooterSpacing) {
            ZStack {
                RoundedRectangle(cornerRadius: previewRadius, style: .continuous)
                    .fill(Color.primary.opacity(0.05))

                switch item {
                case .window(let win):
                    ZStack {
                        if let thumbnail {
                            Image(nsImage: thumbnail)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(maxWidth: metrics.previewWidth - 8, maxHeight: metrics.previewHeight - 8)
                                .clipShape(RoundedRectangle(cornerRadius: thumbRadius, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: thumbRadius, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5)
                                )
                                .transition(.opacity)
                        } else {
                            ZStack {
                                if isLoadingThumbnail {
                                    ThumbnailShimmerView()
                                        .clipShape(RoundedRectangle(cornerRadius: previewRadius, style: .continuous))
                                }
                                appIconImage(for: win.pid)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: 54, height: 54)
                                    .opacity(isLoadingThumbnail ? 0.72 : 0.90)
                            }
                            .transition(.opacity)
                        }
                    }
                    .animation(.easeInOut(duration: 0.12), value: thumbnail != nil)

                case .windowlessApp(let app):
                    appIconImage(for: app.pid)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 54, height: 54)
                        .opacity(0.90)
                }

                if let badgeText = presentation.badgeText {
                    VStack {
                        HStack {
                            Spacer()
                            badge(badgeText)
                        }
                        Spacer()
                    }
                    .padding(6)
                }
            }
            .frame(width: metrics.previewWidth, height: metrics.previewHeight)
            .overlay(
                RoundedRectangle(cornerRadius: previewRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
            )

            HStack(spacing: 6) {
                if showAppIcon {
                    appIconImage(for: item.pid)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 18, height: 18)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        if isSelected {
                            Circle()
                                .fill(Color.accentColor)
                                .frame(width: 6, height: 6)
                                .accessibilityHidden(true)
                        }
                        Text(presentation.primaryTitle)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    Text(presentation.secondaryTitle)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(presentation.isSecondaryMuted ? .tertiary : .secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 2)
            .frame(height: SwitcherHUDLayoutMetrics.cardFooterHeight, alignment: .center)
        }
        .padding(SwitcherHUDLayoutMetrics.cardPadding)
        .frame(width: metrics.cardWidth)
        .background(
            RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                .strokeBorder(
                    isSelected ? Color.accentColor : Color.primary.opacity(0.12),
                    lineWidth: isSelected ? 2 : 1
                )
        )
        .animation(.easeOut(duration: 0.10), value: isSelected)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(presentation.accessibilityLabel)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(
                isSelected
                    ? Color.accentColor
                    : Color(nsColor: .controlBackgroundColor).opacity(0.90),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        isSelected ? Color.accentColor : Color.primary.opacity(0.16),
                        lineWidth: 0.75
                    )
            )
    }

    private func appIconImage(for pid: Int32) -> Image {
        if let app = NSRunningApplication(processIdentifier: pid), let icon = app.icon {
            return Image(nsImage: icon)
        }
        return Image(systemName: "macwindow")
    }
}

private struct ThumbnailShimmerView: View {
    var body: some View {
        TimelineView(.animation) { timeline in
            let cycle: Double = 1.15
            let progress = timeline.date.timeIntervalSinceReferenceDate
                .truncatingRemainder(dividingBy: cycle) / cycle
            let normalized = progress < 0 ? progress + 1.0 : progress
            let phase = CGFloat(normalized * 2.4 - 1.0)

            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                LinearGradient(
                    colors: [
                        Color.clear,
                        Color.accentColor.opacity(0.16),
                        Color.clear
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .frame(width: width * 0.75)
                .offset(x: phase * width * 1.4)
            }
            .clipped()
        }
    }
}
