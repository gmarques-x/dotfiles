import EditorCore
import SwiftUI

public struct EditorPaneWorkspaceView: View {
    @Bindable var store: EditorWorkspaceStore
    let theme: EditorThemePalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(store: EditorWorkspaceStore, theme: EditorThemePalette) {
        self.store = store
        self.theme = theme
    }

    public var body: some View {
        GeometryReader { geo in
            let innerSize = CGSize(width: max(0, geo.size.width - 12), height: max(0, geo.size.height - 12))
            let activeTree = store.dragController.previewTree ?? store.rootNode
            let isZoomed = store.isZoomed
            let layout = EditorLayoutGeometry.compute(
                node: activeTree,
                in: CGRect(origin: .zero, size: innerSize),
                gap: 6,
                zoomedPaneID: isZoomed ? store.zoomedPaneID : nil
            )
            let draggingID = store.dragController.draggingPaneID
            let translation = store.dragController.dragTranslation

            ZStack(alignment: .topLeading) {
                if let draggingID, let slotRect = layout.paneRects[draggingID] {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(theme.accentColor.opacity(0.12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(theme.accentColor.opacity(0.72), style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                        )
                        .frame(width: max(0, slotRect.width), height: max(0, slotRect.height))
                        .offset(x: slotRect.minX, y: slotRect.minY)
                        .animation(
                            DotfilesMotion.animation(.spring(response: 0.24, dampingFraction: 0.86), reduceMotion: reduceMotion),
                            value: slotRect
                        )
                        .zIndex(1)
                }

                ForEach(store.panes, id: \.id) { pane in
                    let isBeingDragged = (pane.id == draggingID)
                    let baseRect = isBeingDragged
                        ? (store.dragController.baseRects[pane.id] ?? layout.paneRects[pane.id] ?? .zero)
                        : (layout.paneRects[pane.id] ?? .zero)
                    let originX = isBeingDragged ? (baseRect.minX + translation.width) : baseRect.minX
                    let originY = isBeingDragged ? (baseRect.minY + translation.height) : baseRect.minY
                    let isHiddenByZoom = isZoomed && store.zoomedPaneID != pane.id
                    let isZoomedTarget = isZoomed && store.zoomedPaneID == pane.id

                    EditorPaneContainerView(
                        store: store,
                        pane: pane,
                        theme: theme,
                        isDraggingSelf: isBeingDragged,
                        isHiddenByZoom: isHiddenByZoom
                    )
                    .frame(width: max(0, baseRect.width), height: max(0, baseRect.height))
                    .scaleEffect(isBeingDragged ? 0.96 : (isHiddenByZoom ? 0.97 : 1.0))
                    .shadow(color: .black.opacity(isBeingDragged ? 0.42 : 0.0), radius: isBeingDragged ? 24 : 0, y: isBeingDragged ? 12 : 0)
                    .opacity(isHiddenByZoom ? 0 : (isBeingDragged ? 0.96 : 1.0))
                    .allowsHitTesting(!isHiddenByZoom && (!store.dragController.isDragging || isBeingDragged))
                    .offset(x: originX, y: originY)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.94)))
                    .zIndex(isBeingDragged ? 100 : (pane.id == store.settlingPaneID ? 90 : (isZoomedTarget ? 50 : 10)))
                    .animation(
                        DotfilesMotion.animation(.spring(response: 0.18, dampingFraction: 0.88), reduceMotion: reduceMotion),
                        value: isBeingDragged
                    )
                    .animation(
                        DotfilesMotion.animation(.spring(response: 0.30, dampingFraction: 0.86), reduceMotion: reduceMotion),
                        value: isHiddenByZoom
                    )
                }

                if !store.dragController.isDragging && !isZoomed {
                    ForEach(layout.dividers) { divider in
                        EditorSplitDividerHandle(divider: divider, store: store, theme: theme)
                            .zIndex(30)
                    }
                }
            }
            .frame(width: innerSize.width, height: innerSize.height, alignment: .topLeading)
            .background(
                EditorWorkspaceFrameReporter { provider in
                    store.workspaceWindowFrameProvider = provider
                }
            )
            .coordinateSpace(name: "editorWorkspace")
            .padding(6)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .background(theme.bgDimColor)
            .onAppear {
                if store.workspaceSize != innerSize { store.workspaceSize = innerSize }
            }
            .onChange(of: geo.size) { _, newSize in
                let inner = CGSize(width: max(0, newSize.width - 12), height: max(0, newSize.height - 12))
                if store.workspaceSize != inner { store.workspaceSize = inner }
            }
        }
    }
}

private struct EditorSplitDividerHandle: View {
    let divider: EditorDividerGeometry
    @Bindable var store: EditorWorkspaceStore
    let theme: EditorThemePalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isHovered = store.hoveredDividerID == divider.id
        let isDragging = store.activeDividerDragSplitID == divider.id
        let hitW: CGFloat = divider.axis == .horizontal ? max(divider.frame.width, 10) : divider.frame.width
        let hitH: CGFloat = divider.axis == .vertical ? max(divider.frame.height, 10) : divider.frame.height

        ZStack {
            Color.clear.contentShape(Rectangle())
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(isDragging || isHovered ? theme.accentColor.opacity(0.85) : Color.clear)
                .frame(
                    width: divider.axis == .horizontal ? 2.5 : max(24, divider.frame.width * 0.25),
                    height: divider.axis == .vertical ? 2.5 : max(24, divider.frame.height * 0.25)
                )
        }
        .frame(width: max(0, hitW), height: max(0, hitH))
        .background(EditorCursorArea(divider.axis == .horizontal ? .resizeLeftRight : .resizeUpDown))
        .offset(x: divider.frame.midX - max(0, hitW) / 2, y: divider.frame.midY - max(0, hitH) / 2)
        .onHover { h in
            if h { store.hoveredDividerID = divider.id } else if store.hoveredDividerID == divider.id { store.hoveredDividerID = nil }
        }
        .onTapGesture(count: 2) {
            DotfilesMotion.withReducedMotion(
                reduceMotion,
                animation: .spring(response: 0.28, dampingFraction: 0.86)
            ) {
                store.rootNode = store.rootNode.updatingRatio(splitID: divider.id, ratio: 0.5)
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .named("editorWorkspace"))
                .onChanged { value in
                    if store.activeDividerDragSplitID != divider.id {
                        store.activeDividerDragSplitID = divider.id
                        store.activeDividerDragStartRatio = divider.ratio
                    }
                    let delta: Double = (divider.axis == .horizontal)
                        ? Double(value.translation.width / max(1, divider.containerBounds.width - 6))
                        : Double(value.translation.height / max(1, divider.containerBounds.height - 6))
                    store.rootNode = store.rootNode.updatingRatio(splitID: divider.id, ratio: store.activeDividerDragStartRatio + delta)
                }
                .onEnded { _ in store.activeDividerDragSplitID = nil }
        )
    }
}
