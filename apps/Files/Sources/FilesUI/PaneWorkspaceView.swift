import AppKit
import EditorUI
import FilesCore
import SwiftUI

/// Flat ZStack pane layout engine.
/// Every pane keeps its identity across splits, quad transitions, swaps, and zoom/restore,
/// enabling silky 120Hz cursor tracking and spring-animated live gliding of displaced panes.
public struct PaneWorkspaceView: View {
    @Bindable var store: WorkspaceStore
    let theme: DotfilesThemePalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(store: WorkspaceStore, theme: DotfilesThemePalette) {
        self.store = store
        self.theme = theme
    }

    public var body: some View {
        GeometryReader { geo in
            let innerSize = CGSize(width: max(0, geo.size.width - 12), height: max(0, geo.size.height - 12))
            let activeTree = store.dragController.previewTree ?? store.rootNode
            let embeddedSession = store.embeddedEditorSession
            let isZoomed = store.isZoomed && embeddedSession == nil
            let layout = SplitLayoutGeometry.compute(
                node: activeTree,
                in: CGRect(origin: .zero, size: innerSize),
                gap: 6,
                zoomedPaneID: isZoomed ? store.zoomedPaneID : nil
            )
            let gap: CGFloat = 6
            let embeddedRatio = CGFloat(SplitNode.clampRatio(store.embeddedEditorSplitRatio))
            let availableEmbeddedWidth = max(0, innerSize.width - gap)
            let leftPaneWidth = (availableEmbeddedWidth * embeddedRatio).rounded(.toNearestOrAwayFromZero)
            let rightEditorWidth = max(0, availableEmbeddedWidth - leftPaneWidth)
            let leftEmbeddedRect = CGRect(x: 0, y: 0, width: leftPaneWidth, height: innerSize.height)
            let rightEmbeddedRect = CGRect(x: leftPaneWidth + gap, y: 0, width: rightEditorWidth, height: innerSize.height)
            let embeddedDividerFrame = CGRect(x: leftPaneWidth, y: 0, width: gap, height: innerSize.height)

            let draggingID = embeddedSession == nil ? store.dragController.draggingPaneID : nil
            let translation = store.dragController.dragTranslation

            ZStack(alignment: .topLeading) {
                // Live landing-slot placeholder behind the dragged pane
                if let draggingID, let slotRect = layout.paneRects[draggingID] {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(theme.accentColor.opacity(0.12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(
                                    theme.accentColor.opacity(0.72),
                                    style: StrokeStyle(lineWidth: 2, dash: [7, 5])
                                )
                        )
                        .frame(width: max(0, slotRect.width), height: max(0, slotRect.height))
                        .offset(x: slotRect.minX, y: slotRect.minY)
                        .animation(
                            DotfilesMotion.animation(.spring(response: 0.30, dampingFraction: 0.82), reduceMotion: reduceMotion),
                            value: slotRect
                        )
                        .transition(.opacity)
                        .zIndex(1)
                }

                // Flat pane rendering: identity preserved across every tree mutation
                ForEach(store.panes, id: \.id) { pane in
                    let isBeingDragged = (pane.id == draggingID)
                    let isEmbeddedSource = embeddedSession?.sourcePaneID == pane.id
                    let isHiddenByEmbedded = embeddedSession != nil && !isEmbeddedSource
                    let isHiddenByZoom = isHiddenByEmbedded || (isZoomed && store.zoomedPaneID != pane.id)
                    let isZoomedTarget = isZoomed && store.zoomedPaneID == pane.id

                    let baseRect: CGRect = {
                        if isEmbeddedSource {
                            return leftEmbeddedRect
                        }
                        if isBeingDragged {
                            return store.dragController.baseRects[pane.id] ?? layout.paneRects[pane.id] ?? .zero
                        }
                        return layout.paneRects[pane.id] ?? .zero
                    }()

                    let originX = isBeingDragged ? (baseRect.minX + translation.width) : baseRect.minX
                    let originY = isBeingDragged ? (baseRect.minY + translation.height) : baseRect.minY

                    PaneContainerView(
                        store: store,
                        pane: pane,
                        theme: theme,
                        paneWidth: baseRect.width,
                        isDraggingSelf: isBeingDragged,
                        isHiddenByZoom: isHiddenByZoom
                    )
                    .frame(width: max(0, baseRect.width), height: max(0, baseRect.height))
                    .scaleEffect(isBeingDragged ? 0.96 : (isHiddenByZoom ? 0.97 : 1.0))
                    .shadow(
                        color: .black.opacity(isBeingDragged ? 0.42 : 0.0),
                        radius: isBeingDragged ? 24 : 0,
                        x: 0,
                        y: isBeingDragged ? 12 : 0
                    )
                    .opacity(isHiddenByZoom ? 0 : (isBeingDragged ? 0.96 : 1.0))
                    .allowsHitTesting(!isHiddenByZoom && (!store.dragController.isDragging || isBeingDragged))
                    .offset(x: originX, y: originY)
                    .zIndex(isBeingDragged ? 100 : (pane.id == store.settlingPaneID ? 90 : (isEmbeddedSource || isZoomedTarget ? 50 : 10)))
                    .animation(
                        DotfilesMotion.animation(.spring(response: 0.18, dampingFraction: 0.88), reduceMotion: reduceMotion),
                        value: isBeingDragged
                    )
                    .animation(
                        DotfilesMotion.animation(.spring(response: 0.30, dampingFraction: 0.86), reduceMotion: reduceMotion),
                        value: isHiddenByZoom
                    )
                }

                // Embedded side-by-side Editor pane on the right
                if let embeddedSession {
                    EmbeddedEditorView(
                        model: embeddedSession.model,
                        theme: theme.asEditorPalette
                    )
                    .frame(width: max(0, rightEmbeddedRect.width), height: max(0, rightEmbeddedRect.height))
                    .offset(x: rightEmbeddedRect.minX, y: rightEmbeddedRect.minY)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98, anchor: .trailing)))
                    .zIndex(55)

                    EmbeddedDividerHandle(
                        frame: embeddedDividerFrame,
                        totalWidth: innerSize.width,
                        store: store,
                        theme: theme
                    )
                    .zIndex(60)
                }

                // Draggable split dividers (hidden while dragging a pane, zoomed, or editing side-by-side)
                if !store.dragController.isDragging && !isZoomed && embeddedSession == nil {
                    ForEach(layout.dividers) { divider in
                        SplitDividerHandle(divider: divider, store: store, theme: theme)
                            .zIndex(30)
                    }
                }
            }
            .frame(width: innerSize.width, height: innerSize.height, alignment: .topLeading)
            .background(
                WorkspaceFrameReporter { provider in
                    store.workspaceWindowFrameProvider = provider
                }
            )
            .coordinateSpace(name: "workspace")
            .padding(6)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .background(theme.bgDimColor)
            .onAppear {
                if store.workspaceSize != innerSize {
                    store.workspaceSize = innerSize
                }
            }
            .onChange(of: geo.size) { _, newSize in
                let inner = CGSize(width: max(0, newSize.width - 12), height: max(0, newSize.height - 12))
                if store.workspaceSize != inner {
                    store.workspaceSize = inner
                }
            }
        }
    }
}

private struct SplitDividerHandle: View {
    let divider: DividerGeometry
    @Bindable var store: WorkspaceStore
    let theme: DotfilesThemePalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isHovered = store.hoveredDividerID == divider.id
        let isDragging = store.activeDividerDragSplitID == divider.id
        let hitW: CGFloat = divider.axis == .horizontal ? max(divider.frame.width, 10) : divider.frame.width
        let hitH: CGFloat = divider.axis == .vertical ? max(divider.frame.height, 10) : divider.frame.height

        ZStack {
            Color.clear
                .contentShape(Rectangle())
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(isDragging || isHovered ? theme.accentColor.opacity(0.85) : Color.clear)
                .frame(
                    width: divider.axis == .horizontal ? 2.5 : max(24, divider.frame.width * 0.25),
                    height: divider.axis == .vertical ? 2.5 : max(24, divider.frame.height * 0.25)
                )
        }
        .frame(width: max(0, hitW), height: max(0, hitH))
        .background(CursorArea(divider.axis == .horizontal ? .resizeLeftRight : .resizeUpDown))
        .offset(x: divider.frame.midX - max(0, hitW) / 2, y: divider.frame.midY - max(0, hitH) / 2)
        .onHover { hovering in
            if hovering {
                store.hoveredDividerID = divider.id
            } else if store.hoveredDividerID == divider.id {
                store.hoveredDividerID = nil
            }
        }
        .onTapGesture(count: 2) {
            DotfilesMotion.withReducedMotion(
                reduceMotion,
                animation: .spring(response: 0.30, dampingFraction: 0.85)
            ) {
                store.rootNode = store.rootNode.updatingRatio(splitID: divider.id, ratio: 0.5)
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .named("workspace"))
                .onChanged { value in
                    if store.activeDividerDragSplitID != divider.id {
                        store.activeDividerDragSplitID = divider.id
                        store.activeDividerDragStartRatio = divider.ratio
                    }
                    let deltaRatio: Double
                    switch divider.axis {
                    case .horizontal:
                        let avail = max(1, divider.containerBounds.width - 6)
                        deltaRatio = Double(value.translation.width / avail)
                    case .vertical:
                        let avail = max(1, divider.containerBounds.height - 6)
                        deltaRatio = Double(value.translation.height / avail)
                    }
                    store.rootNode = store.rootNode.updatingRatio(
                        splitID: divider.id,
                        ratio: store.activeDividerDragStartRatio + deltaRatio
                    )
                }
                .onEnded { _ in
                    store.activeDividerDragSplitID = nil
                }
        )
    }
}

private struct EmbeddedDividerHandle: View {
    let frame: CGRect
    let totalWidth: CGFloat
    @Bindable var store: WorkspaceStore
    let theme: DotfilesThemePalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isHovered = store.hoveredEmbeddedDivider
        let isDragging = store.isDraggingEmbeddedDivider
        let hitW = max(frame.width, 10)

        ZStack {
            Color.clear
                .contentShape(Rectangle())
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(isDragging || isHovered ? theme.accentColor.opacity(0.85) : theme.bg3Color.opacity(0.4))
                .frame(width: 2.5, height: max(24, frame.height * 0.25))
        }
        .frame(width: max(0, hitW), height: max(0, frame.height))
        .background(CursorArea(.resizeLeftRight))
        .offset(x: frame.midX - max(0, hitW) / 2, y: frame.minY)
        .onHover { hovering in
            store.hoveredEmbeddedDivider = hovering
        }
        .onTapGesture(count: 2) {
            DotfilesMotion.withReducedMotion(
                reduceMotion,
                animation: .spring(response: 0.28, dampingFraction: 0.86)
            ) {
                store.embeddedEditorSplitRatio = 0.5
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .named("workspace"))
                .onChanged { value in
                    if !store.isDraggingEmbeddedDivider {
                        store.isDraggingEmbeddedDivider = true
                        store.activeEmbeddedDividerDragStartRatio = store.embeddedEditorSplitRatio
                    }
                    let avail = max(1, totalWidth - 6)
                    let deltaRatio = Double(value.translation.width / avail)
                    store.embeddedEditorSplitRatio = SplitNode.clampRatio(
                        store.activeEmbeddedDividerDragStartRatio + deltaRatio
                    )
                }
                .onEnded { _ in
                    store.isDraggingEmbeddedDivider = false
                }
        )
    }
}
