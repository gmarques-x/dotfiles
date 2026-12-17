import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import CoreConfig
@testable import CoreEventEngine
@testable import CoreSwitcher

@Test func mruSortingPlacesMostRecentFirstAndPreviousAtIndexOne() {
    let w1 = SwitcherItem.window(WindowSnapshot(windowID: 1, pid: 10, bundleIdentifier: "a", appName: "A", title: "One", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let w2 = SwitcherItem.window(WindowSnapshot(windowID: 2, pid: 20, bundleIdentifier: "b", appName: "B", title: "Two", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let a3 = SwitcherItem.windowlessApp(AppSnapshot(pid: 30, bundleIdentifier: "c", appName: "Finder", isHidden: false))

    let tracker = SwitcherMRUTracker()
    tracker.recordFocus(itemID: a3.id)
    tracker.recordFocus(itemID: w1.id)
    tracker.recordFocus(itemID: w2.id)

    let sorted = tracker.sort([w1, w2, a3])
    #expect(sorted.map(\.id) == [w2.id, w1.id, a3.id])
}

@Test func mruSortingMatchesAppFallbackToDiscoveredWindowWithoutPromotingSiblings() {
    let wA1 = SwitcherItem.window(WindowSnapshot(windowID: 1, pid: 10, bundleIdentifier: "a", appName: "AppA", title: "Main", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let wA2 = SwitcherItem.window(WindowSnapshot(windowID: 2, pid: 10, bundleIdentifier: "a", appName: "AppA", title: "Secondary", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let wB = SwitcherItem.window(WindowSnapshot(windowID: 3, pid: 20, bundleIdentifier: "b", appName: "AppB", title: "B", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let wC = SwitcherItem.window(WindowSnapshot(windowID: 4, pid: 30, bundleIdentifier: "c", appName: "AppC", title: "C", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))

    let tracker = SwitcherMRUTracker()
    tracker.recordFocus(itemID: wC.id)
    tracker.recordFocus(itemID: "a-10")
    tracker.recordFocus(itemID: wB.id)

    let sorted = tracker.sort([wC, wA1, wA2, wB])
    #expect(sorted.map(\.id) == [wB.id, wA1.id, wC.id, wA2.id])
}

@Test func mruSortingPreservesRecencyWhenWindowedAppBecomesWindowlessAndDoesNotPromoteUnfocusedSiblings() {
    let wA1 = SwitcherItem.window(WindowSnapshot(windowID: 1, pid: 10, bundleIdentifier: "a", appName: "AppA", title: "Main", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let wA2 = SwitcherItem.window(WindowSnapshot(windowID: 2, pid: 10, bundleIdentifier: "a", appName: "AppA", title: "Other", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let wB = SwitcherItem.window(WindowSnapshot(windowID: 3, pid: 20, bundleIdentifier: "b", appName: "AppB", title: "B", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let wC = SwitcherItem.window(WindowSnapshot(windowID: 4, pid: 30, bundleIdentifier: "c", appName: "AppC", title: "C", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let aAWindowless = SwitcherItem.windowlessApp(AppSnapshot(pid: 10, bundleIdentifier: "a", appName: "AppA", isHidden: false))

    let tracker = SwitcherMRUTracker()
    tracker.recordWindowFocus(windowID: 4, pid: 30)
    tracker.recordWindowFocus(windowID: 1, pid: 10)
    tracker.recordWindowFocus(windowID: 3, pid: 20)

    #expect(tracker.sort([wA2, wC, wA1, wB]).map(\.id) == [wB.id, wA1.id, wC.id, wA2.id])
    #expect(tracker.sort([wC, aAWindowless, wB]).map(\.id) == [wB.id, aAWindowless.id, wC.id])
}

@Test func resolveFocusedWindowIDUsesDirectPIDAndCGFallbackWhenSystemAXFails() {
    let resolvedDirect = WindowDiscoveryService.resolveFocusedWindowID(
        preferredPID: 100,
        systemFocusedWindowID: { nil },
        frontmostPID: { 100 },
        axWindowIDForPID: { pid in pid == 100 ? 777 : nil },
        cgWindowIDForPID: { _ in 999 }
    )
    #expect(resolvedDirect == 777)

    let resolvedFrontAX = WindowDiscoveryService.resolveFocusedWindowID(
        preferredPID: nil,
        systemFocusedWindowID: { nil },
        frontmostPID: { 200 },
        axWindowIDForPID: { pid in pid == 200 ? 888 : nil },
        cgWindowIDForPID: { _ in nil }
    )
    #expect(resolvedFrontAX == 888)

    let resolvedCG = WindowDiscoveryService.resolveFocusedWindowID(
        preferredPID: 300,
        systemFocusedWindowID: { nil },
        frontmostPID: { 300 },
        axWindowIDForPID: { _ in nil },
        cgWindowIDForPID: { pid in pid == 300 ? 555 : nil }
    )
    #expect(resolvedCG == 555)

    let resolvedWindowless = WindowDiscoveryService.resolveFocusedWindowID(
        preferredPID: 400,
        systemFocusedWindowID: { 1234 },
        frontmostPID: { 400 },
        axWindowIDForPID: { _ in nil },
        cgWindowIDForPID: { _ in nil }
    )
    #expect(resolvedWindowless == nil)
}

@Test func initialSelectionIndexSelectsPreviousAppWhenCurrentIsFirstAndZeroWhenCurrentIsExcluded() {
    let wB = SwitcherItem.window(WindowSnapshot(windowID: 2, pid: 20, bundleIdentifier: "b", appName: "B", title: "B", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let wA = SwitcherItem.window(WindowSnapshot(windowID: 1, pid: 10, bundleIdentifier: "a", appName: "A", title: "A", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let wC = SwitcherItem.window(WindowSnapshot(windowID: 3, pid: 30, bundleIdentifier: "c", appName: "C", title: "C", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))

    #expect(SwitcherState.initialSelectionIndex(for: [wB, wA, wC], activeItemID: "w-2", activePID: 20, backward: false) == 1)
    #expect(SwitcherState.initialSelectionIndex(for: [wB, wA, wC], activeItemID: "a-20", activePID: 20, backward: false) == 1)
    #expect(SwitcherState.initialSelectionIndex(for: [wB, wA, wC], activeItemID: nil, activePID: 999, backward: false) == 0)
    #expect(SwitcherState.initialSelectionIndex(for: [wB, wA, wC], activeItemID: "a-40", activePID: 40, backward: false) == 0)
    #expect(SwitcherState.initialSelectionIndex(for: [wB, wA, wC], activeItemID: "w-2", activePID: 20, backward: true) == 2)
    #expect(SwitcherState.initialSelectionIndex(for: [wB], activeItemID: "w-2", activePID: 20, backward: false) == 0)
}

@Test func switchingFromAToBThenCmdTabSelectsAFirstAndOrdersMostRecentFirst() {
    let wA = SwitcherItem.window(WindowSnapshot(windowID: 101, pid: 10, bundleIdentifier: "a", appName: "AppA", title: "A", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let wB = SwitcherItem.window(WindowSnapshot(windowID: 202, pid: 20, bundleIdentifier: "b", appName: "AppB", title: "B", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 2))
    let wC = SwitcherItem.window(WindowSnapshot(windowID: 303, pid: 30, bundleIdentifier: "c", appName: "AppC", title: "C", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let aMail = SwitcherItem.windowlessApp(AppSnapshot(pid: 40, bundleIdentifier: "mail", appName: "Mail", isHidden: false))

    let env = FakeSwitcherEnvironment(
        items: [wC, wB, wA, aMail],
        focusedWindowByPID: [10: 101, 20: 202, 30: 303],
        frontmostPID: 10
    )
    let hud = RecordingHUDPresenter()
    let controller = SwitcherController(
        config: SwitcherConfig(enabled: true),
        discovery: env,
        frontmostAppPIDProvider: { env.frontmostPID },
        ownPID: 9999,
        itemActivator: { item in
            env.recordActivation(item)
        },
        hudPresenter: hud,
        asyncActionRunner: { $0() },
        focusWorkerRunner: { $0() }
    )

    env.frontmostPID = 30
    controller.recordExternalAppActivation(pid: 30)
    env.frontmostPID = 10
    controller.recordExternalAppActivation(pid: 10)
    env.frontmostPID = 20
    controller.recordExternalAppActivation(pid: 20)

    let cmdTabDown = KeyEvent(kind: .keyDown, keyCode: 48, modifiers: .command, isAutoRepeat: false, timestampNs: 1, userData: 0)
    let cmdRelease = KeyEvent(kind: .flagsChanged, keyCode: 55, modifiers: [], isAutoRepeat: false, timestampNs: 2, userData: 0)

    #expect(controller.handleKeyEvent(cmdTabDown) == true)
    #expect(hud.lastPresentedState?.items.map(\.id) == [wB.id, wA.id, wC.id, aMail.id])
    #expect(hud.lastPresentedState?.selectedIndex == 1)
    #expect(hud.lastPresentedState?.selectedItem?.id == wA.id)

    _ = controller.handleKeyEvent(cmdRelease)
    #expect(env.activatedItems.map(\.id) == [wA.id])

    env.frontmostPID = 10
    controller.recordExternalAppActivation(pid: 10)

    #expect(controller.handleKeyEvent(cmdTabDown) == true)
    #expect(hud.lastPresentedState?.items.map(\.id) == [wA.id, wB.id, wC.id, aMail.id])
    #expect(hud.lastPresentedState?.selectedIndex == 1)
    #expect(hud.lastPresentedState?.selectedItem?.id == wB.id)

    _ = controller.handleKeyEvent(cmdRelease)
    #expect(env.activatedItems.map(\.id) == [wA.id, wB.id])
}

@Test func fastCmdTabReleaseDuringAsyncDiscoveryCommitsSwitchToPreviousAppWithoutFlashingHUD() {
    let wA = SwitcherItem.window(WindowSnapshot(windowID: 101, pid: 10, bundleIdentifier: "a", appName: "AppA", title: "A", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let wB = SwitcherItem.window(WindowSnapshot(windowID: 202, pid: 20, bundleIdentifier: "b", appName: "AppB", title: "B", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let wC = SwitcherItem.window(WindowSnapshot(windowID: 303, pid: 30, bundleIdentifier: "c", appName: "AppC", title: "C", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))

    let env = FakeSwitcherEnvironment(
        items: [wC, wA, wB],
        focusedWindowByPID: [10: 101, 20: 202, 30: 303],
        frontmostPID: 20
    )
    let hud = RecordingHUDPresenter()
    let deferredQueue = ManualRunnerQueue()

    let controller = SwitcherController(
        config: SwitcherConfig(enabled: true),
        discovery: env,
        frontmostAppPIDProvider: { env.frontmostPID },
        ownPID: 9999,
        itemActivator: { env.recordActivation($0) },
        hudPresenter: hud,
        asyncActionRunner: { deferredQueue.enqueue($0) },
        focusWorkerRunner: { $0() }
    )

    env.frontmostPID = 10
    controller.recordExternalAppActivation(pid: 10)
    env.frontmostPID = 20
    controller.recordExternalAppActivation(pid: 20)

    let cmdTabDown = KeyEvent(kind: .keyDown, keyCode: 48, modifiers: .command, isAutoRepeat: false, timestampNs: 1, userData: 0)
    let cmdRelease = KeyEvent(kind: .flagsChanged, keyCode: 55, modifiers: [], isAutoRepeat: false, timestampNs: 2, userData: 0)
    #expect(controller.handleKeyEvent(cmdTabDown) == true)
    _ = controller.handleKeyEvent(cmdRelease)

    deferredQueue.drainAll()

    #expect(hud.presentCount == 0)
    #expect(env.activatedItems.map(\.id) == [wA.id])
}

@Test func fastCmdTabFollowedByEscapeDuringAsyncDiscoveryCancelsCleanly() {
    let wA = SwitcherItem.window(WindowSnapshot(windowID: 101, pid: 10, bundleIdentifier: "a", appName: "AppA", title: "A", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let wB = SwitcherItem.window(WindowSnapshot(windowID: 202, pid: 20, bundleIdentifier: "b", appName: "AppB", title: "B", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))

    let env = FakeSwitcherEnvironment(
        items: [wA, wB],
        focusedWindowByPID: [10: 101, 20: 202],
        frontmostPID: 20
    )
    let hud = RecordingHUDPresenter()
    let deferredQueue = ManualRunnerQueue()

    let controller = SwitcherController(
        config: SwitcherConfig(enabled: true),
        discovery: env,
        frontmostAppPIDProvider: { env.frontmostPID },
        ownPID: 9999,
        itemActivator: { env.recordActivation($0) },
        hudPresenter: hud,
        asyncActionRunner: { deferredQueue.enqueue($0) },
        focusWorkerRunner: { $0() }
    )

    let cmdTabDown = KeyEvent(kind: .keyDown, keyCode: 48, modifiers: .command, isAutoRepeat: false, timestampNs: 1, userData: 0)
    let escDown = KeyEvent(kind: .keyDown, keyCode: 53, modifiers: .command, isAutoRepeat: false, timestampNs: 2, userData: 0)
    #expect(controller.handleKeyEvent(cmdTabDown) == true)
    #expect(controller.handleKeyEvent(escDown) == true)

    deferredQueue.drainAll()
    #expect(hud.presentCount == 0)
    #expect(env.activatedItems.isEmpty)
}

@Test func cmdTabIgnoresOwnPIDAndSelectsMostRecentRealAppFirst() {
    let wA = SwitcherItem.window(WindowSnapshot(windowID: 101, pid: 10, bundleIdentifier: "a", appName: "AppA", title: "A", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let wB = SwitcherItem.window(WindowSnapshot(windowID: 202, pid: 20, bundleIdentifier: "b", appName: "AppB", title: "B", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))

    let env = FakeSwitcherEnvironment(
        items: [wA, wB],
        focusedWindowByPID: [10: 101, 20: 202],
        frontmostPID: 20
    )
    let hud = RecordingHUDPresenter()
    let controller = SwitcherController(
        config: SwitcherConfig(enabled: true),
        discovery: env,
        frontmostAppPIDProvider: { env.frontmostPID },
        ownPID: 9999,
        itemActivator: { env.recordActivation($0) },
        hudPresenter: hud,
        asyncActionRunner: { $0() },
        focusWorkerRunner: { $0() }
    )

    env.frontmostPID = 10
    controller.recordExternalAppActivation(pid: 10)
    env.frontmostPID = 20
    controller.recordExternalAppActivation(pid: 20)

    // Core Settings (ownPID) becomes active; pressing Cmd+Tab should select App B (index 0), not skip it
    env.frontmostPID = 9999
    controller.recordExternalAppActivation(pid: 9999)

    let cmdTabDown = KeyEvent(kind: .keyDown, keyCode: 48, modifiers: .command, isAutoRepeat: false, timestampNs: 1, userData: 0)
    #expect(controller.handleKeyEvent(cmdTabDown) == true)
    #expect(hud.lastPresentedState?.items.map(\.id) == [wB.id, wA.id])
    #expect(hud.lastPresentedState?.selectedIndex == 0)
    #expect(hud.lastPresentedState?.selectedItem?.id == wB.id)
}

@Test func rapidSecondCmdTabBeforeMacOSFinishesSpaceSwitchDoesNotInvertMRUOrder() {
    let wA = SwitcherItem.window(WindowSnapshot(windowID: 101, pid: 10, bundleIdentifier: "a", appName: "AppA", title: "A", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let wB = SwitcherItem.window(WindowSnapshot(windowID: 202, pid: 20, bundleIdentifier: "b", appName: "AppB", title: "B", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 2))

    let env = FakeSwitcherEnvironment(
        items: [wA, wB],
        focusedWindowByPID: [10: 101, 20: 202],
        frontmostPID: 10
    )
    let hud = RecordingHUDPresenter()
    let controller = SwitcherController(
        config: SwitcherConfig(enabled: true),
        discovery: env,
        frontmostAppPIDProvider: { env.frontmostPID },
        ownPID: 9999,
        itemActivator: { env.recordActivation($0) },
        hudPresenter: hud,
        asyncActionRunner: { $0() },
        focusWorkerRunner: { $0() }
    )

    let cmdTabDown = KeyEvent(kind: .keyDown, keyCode: 48, modifiers: .command, isAutoRepeat: false, timestampNs: 1, userData: 0)
    let cmdRelease = KeyEvent(kind: .flagsChanged, keyCode: 55, modifiers: [], isAutoRepeat: false, timestampNs: 2, userData: 0)
    #expect(controller.handleKeyEvent(cmdTabDown) == true)
    _ = controller.handleKeyEvent(cmdRelease)
    #expect(env.activatedItems.map(\.id) == [wB.id])

    #expect(controller.handleKeyEvent(cmdTabDown) == true)
    #expect(hud.lastPresentedState?.items.map(\.id) == [wB.id, wA.id])
    #expect(hud.lastPresentedState?.selectedIndex == 1)
    #expect(hud.lastPresentedState?.selectedItem?.id == wA.id)
}

@Test func staleExternalActivationDoesNotOverwriteNewerActiveApp() {
    let wA = SwitcherItem.window(WindowSnapshot(windowID: 101, pid: 10, bundleIdentifier: "a", appName: "AppA", title: "A", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let wB = SwitcherItem.window(WindowSnapshot(windowID: 202, pid: 20, bundleIdentifier: "b", appName: "AppB", title: "B", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let wC = SwitcherItem.window(WindowSnapshot(windowID: 303, pid: 30, bundleIdentifier: "c", appName: "AppC", title: "C", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))

    let env = FakeSwitcherEnvironment(
        items: [wA, wB, wC],
        focusedWindowByPID: [10: 101, 20: 202, 30: 303],
        frontmostPID: 10
    )
    let hud = RecordingHUDPresenter()
    let focusQueue = ManualRunnerQueue()
    let controller = SwitcherController(
        config: SwitcherConfig(enabled: true),
        discovery: env,
        frontmostAppPIDProvider: { env.frontmostPID },
        ownPID: 9999,
        itemActivator: { env.recordActivation($0) },
        hudPresenter: hud,
        asyncActionRunner: { $0() },
        focusWorkerRunner: { focusQueue.enqueue($0) }
    )

    env.frontmostPID = 30
    controller.recordExternalAppActivation(pid: 30)
    focusQueue.drainAll()

    env.frontmostPID = 10
    controller.recordExternalAppActivation(pid: 10)
    env.frontmostPID = 20
    controller.recordExternalAppActivation(pid: 20)

    focusQueue.runLast()
    focusQueue.drainAll()

    let cmdTabDown = KeyEvent(kind: .keyDown, keyCode: 48, modifiers: .command, isAutoRepeat: false, timestampNs: 1, userData: 0)
    #expect(controller.handleKeyEvent(cmdTabDown) == true)
    #expect(hud.lastPresentedState?.items.first?.id == wB.id)
}

@Test func intraAppWindowFocusTracksRecencyAndIgnoresResigningBackgroundApp() {
    let wA1 = SwitcherItem.window(WindowSnapshot(windowID: 101, pid: 10, bundleIdentifier: "a", appName: "AppA", title: "Window 1", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let wA2 = SwitcherItem.window(WindowSnapshot(windowID: 102, pid: 10, bundleIdentifier: "a", appName: "AppA", title: "Window 2", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let wB = SwitcherItem.window(WindowSnapshot(windowID: 202, pid: 20, bundleIdentifier: "b", appName: "AppB", title: "B", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))

    let env = FakeSwitcherEnvironment(
        items: [wB, wA1, wA2],
        focusedWindowByPID: [10: 101, 20: 202],
        frontmostPID: 10
    )
    let hud = RecordingHUDPresenter()
    let controller = SwitcherController(
        config: SwitcherConfig(enabled: true),
        discovery: env,
        frontmostAppPIDProvider: { env.frontmostPID },
        ownPID: 9999,
        itemActivator: { env.recordActivation($0) },
        hudPresenter: hud,
        asyncActionRunner: { $0() },
        focusWorkerRunner: { $0() }
    )

    env.frontmostPID = 20
    controller.recordExternalAppActivation(pid: 20)
    env.frontmostPID = 10
    controller.recordExternalAppActivation(pid: 10)
    env.setFocusedWindow(102, forPID: 10)
    controller.recordExternalWindowFocus(windowID: 102, pid: 10)

    env.frontmostPID = 20
    controller.recordExternalAppActivation(pid: 20)
    controller.recordExternalWindowFocus(windowID: 101, pid: 10)

    let cmdTabDown = KeyEvent(kind: .keyDown, keyCode: 48, modifiers: .command, isAutoRepeat: false, timestampNs: 1, userData: 0)
    #expect(controller.handleKeyEvent(cmdTabDown) == true)
    #expect(hud.lastPresentedState?.items.map(\.id) == [wB.id, wA2.id, wA1.id])
    #expect(hud.lastPresentedState?.selectedIndex == 1)
    #expect(hud.lastPresentedState?.selectedItem?.id == wA2.id)
}

@Test func fastCmdTabWithExtraTabStepDuringAsyncDiscoveryCommitsThirdMostRecentItem() {
    let wA = SwitcherItem.window(WindowSnapshot(windowID: 101, pid: 10, bundleIdentifier: "a", appName: "AppA", title: "A", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let wB = SwitcherItem.window(WindowSnapshot(windowID: 202, pid: 20, bundleIdentifier: "b", appName: "AppB", title: "B", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let wC = SwitcherItem.window(WindowSnapshot(windowID: 303, pid: 30, bundleIdentifier: "c", appName: "AppC", title: "C", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))

    let env = FakeSwitcherEnvironment(
        items: [wA, wB, wC],
        focusedWindowByPID: [10: 101, 20: 202, 30: 303],
        frontmostPID: 30
    )
    let hud = RecordingHUDPresenter()
    let deferredQueue = ManualRunnerQueue()

    let controller = SwitcherController(
        config: SwitcherConfig(enabled: true),
        discovery: env,
        frontmostAppPIDProvider: { env.frontmostPID },
        ownPID: 9999,
        itemActivator: { env.recordActivation($0) },
        hudPresenter: hud,
        asyncActionRunner: { deferredQueue.enqueue($0) },
        focusWorkerRunner: { $0() }
    )

    env.frontmostPID = 10
    controller.recordExternalAppActivation(pid: 10)
    env.frontmostPID = 20
    controller.recordExternalAppActivation(pid: 20)
    env.frontmostPID = 30
    controller.recordExternalAppActivation(pid: 30)

    let cmdTabDown = KeyEvent(kind: .keyDown, keyCode: 48, modifiers: .command, isAutoRepeat: false, timestampNs: 1, userData: 0)
    let cmdRelease = KeyEvent(kind: .flagsChanged, keyCode: 55, modifiers: [], isAutoRepeat: false, timestampNs: 3, userData: 0)
    #expect(controller.handleKeyEvent(cmdTabDown) == true)
    #expect(controller.handleKeyEvent(cmdTabDown) == true)
    _ = controller.handleKeyEvent(cmdRelease)

    deferredQueue.drainAll()
    #expect(hud.presentCount == 0)
    #expect(env.activatedItems.map(\.id) == [wA.id])
}

@Test func filterRespectsOtherDesktopsMinimizedHiddenAndWindowlessFlags() {
    let normal = SwitcherItem.window(WindowSnapshot(windowID: 1, pid: 1, bundleIdentifier: "a", appName: "A", title: "Main", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let otherSpace = SwitcherItem.window(WindowSnapshot(windowID: 2, pid: 2, bundleIdentifier: "b", appName: "B", title: "Space2", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: true, spaceIndex: 2))
    let minimized = SwitcherItem.window(WindowSnapshot(windowID: 3, pid: 3, bundleIdentifier: "c", appName: "C", title: "Min", frame: .zero, isMinimized: true, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let hidden = SwitcherItem.window(WindowSnapshot(windowID: 4, pid: 4, bundleIdentifier: "d", appName: "D", title: "Hidden", frame: .zero, isMinimized: false, isHidden: true, isOnOtherDesktop: false, spaceIndex: 1))
    let windowless = SwitcherItem.windowlessApp(AppSnapshot(pid: 5, bundleIdentifier: "e", appName: "Finder", isHidden: false))

    let config = SwitcherConfig(enabled: true, includeOtherDesktops: false, includeMinimized: false, includeHidden: false, includeWindowlessApps: false, showAppIcons: true, thumbnailWidth: 260, maxColumns: 5)
    #expect(SwitcherFilter.filter([normal, otherSpace, minimized, hidden, windowless], config: config).map(\.id) == [normal.id])

    let allConfig = SwitcherConfig(enabled: true, includeOtherDesktops: true, includeMinimized: true, includeHidden: true, includeWindowlessApps: true, showAppIcons: true, thumbnailWidth: 260, maxColumns: 5)
    #expect(SwitcherFilter.filter([normal, otherSpace, minimized, hidden, windowless], config: allConfig).count == 5)
}

@Test func circularNavigationAndRemovingItemsClampsAndDismissesSafely() {
    let items = [1, 2].map { i in
        SwitcherItem.window(WindowSnapshot(windowID: UInt32(i), pid: Int32(i), bundleIdentifier: "b\(i)", appName: "App\(i)", title: "W\(i)", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    }
    var state = SwitcherState(items: items, selectedIndex: 1, isVisible: true)
    state.moveSelection(delta: 1)
    #expect(state.selectedIndex == 0)
    state.moveSelection(delta: -1)
    #expect(state.selectedIndex == 1)

    #expect(state.removeItem(id: "w-2") == true)
    #expect(state.selectedIndex == 0)
    #expect(state.isVisible == true)

    #expect(state.removeItem(id: "w-1") == true)
    #expect(state.items.isEmpty)
    #expect(state.isVisible == false)
}

@Test func multiMonitorActiveSpacesDoNotMarkSecondaryDisplayWindowAsOtherDesktop() {
    let activeSpaces: Set<UInt64> = [2, 5]
    #expect(SpaceMembershipResolver.isOnOtherDesktop(windowSpaces: [5], activeSpaces: activeSpaces, isMinimized: false, isHidden: false) == false)
    #expect(SpaceMembershipResolver.isOnOtherDesktop(windowSpaces: [7], activeSpaces: activeSpaces, isMinimized: false, isHidden: false) == true)
    #expect(SpaceMembershipResolver.isOnOtherDesktop(windowSpaces: [7], activeSpaces: activeSpaces, isMinimized: true, isHidden: false) == false)
}

@Test func toggleMinimizedUpdatesStateAndFiltersWhenMinimizedExcluded() {
    let w1 = SwitcherItem.window(WindowSnapshot(windowID: 1, pid: 10, bundleIdentifier: "a", appName: "A", title: "One", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let w2 = SwitcherItem.window(WindowSnapshot(windowID: 2, pid: 10, bundleIdentifier: "a", appName: "A", title: "Two", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))

    var stateKeep = SwitcherState(items: [w1, w2], selectedIndex: 0, isVisible: true)
    let minimized1 = stateKeep.toggleMinimized(id: "w-1", includeMinimized: true)
    #expect(minimized1 == true)
    if case .window(let updated) = stateKeep.items[0] {
        #expect(updated.isMinimized == true)
    } else {
        Issue.record("Expected window item")
    }
    let minimized2 = stateKeep.toggleMinimized(id: "w-1", includeMinimized: true)
    #expect(minimized2 == false)

    var stateDrop = SwitcherState(items: [w1, w2], selectedIndex: 0, isVisible: true)
    _ = stateDrop.toggleMinimized(id: "w-1", includeMinimized: false)
    #expect(stateDrop.items.map(\.id) == ["w-2"])
}

@Test func cmdTabAndModalActionsDoNotRunSynchronousDiscoveryOnEventTap() {
    let runnerInvoked = LockedFlag()
    let blockExecuted = LockedFlag()
    let controller = SwitcherController(
        config: SwitcherConfig(enabled: true),
        asyncActionRunner: { _ in
            runnerInvoked.setTrue()
        }
    )

    let cmdTab = KeyEvent(kind: .keyDown, keyCode: 48, modifiers: .command, isAutoRepeat: false, timestampNs: 1, userData: 0)
    #expect(controller.handleKeyEvent(cmdTab) == true)
    #expect(runnerInvoked.value == true)
    #expect(blockExecuted.value == false)
}

@Test func markHiddenUpdatesAllItemsForPidAndLeavesOthersUntouched() {
    let w1 = SwitcherItem.window(WindowSnapshot(windowID: 1, pid: 100, bundleIdentifier: "a", appName: "Safari", title: "Docs", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let w2 = SwitcherItem.window(WindowSnapshot(windowID: 2, pid: 100, bundleIdentifier: "a", appName: "Safari", title: "Mail", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let w3 = SwitcherItem.window(WindowSnapshot(windowID: 3, pid: 200, bundleIdentifier: "b", appName: "Xcode", title: "Project", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let a4 = SwitcherItem.windowlessApp(AppSnapshot(pid: 300, bundleIdentifier: "c", appName: "Finder", isHidden: false))

    var state = SwitcherState(items: [w1, w2, w3, a4], selectedIndex: 1, isVisible: true)

    #expect(state.markHidden(pid: 999) == false)
    #expect(state.markHidden(pid: 100) == true)
    #expect(state.items[0].isHidden == true)
    #expect(state.items[1].isHidden == true)
    #expect(state.items[2].isHidden == false)
    #expect(state.items[3].isHidden == false)
    #expect(state.selectedIndex == 1)
    #expect(state.isVisible == true)

    #expect(state.markHidden(pid: 300) == true)
    #expect(state.items[3].isHidden == true)
}

@Test func hoverDeadzoneGateSuppressesWithinThresholdAndResetsOnKeyboardStep() {
    var gate = HoverDeadzoneGate(threshold: 6.0)
    let origin = CGPoint(x: 400, y: 300)
    gate.suppressUntilMove(from: origin)

    #expect(gate.evaluate(pointerLocation: origin) == false)
    #expect(gate.evaluate(pointerLocation: CGPoint(x: 403, y: 304)) == false)
    #expect(gate.evaluate(pointerLocation: CGPoint(x: 406, y: 300)) == false)
    #expect(gate.isHoverEnabled == false)

    #expect(gate.evaluate(pointerLocation: CGPoint(x: 406.5, y: 300)) == true)
    #expect(gate.isHoverEnabled == true)
    #expect(gate.evaluate(pointerLocation: CGPoint(x: 407, y: 300)) == true)

    let keyboardPointer = CGPoint(x: 407, y: 300)
    gate.suppressUntilMove(from: keyboardPointer)
    #expect(gate.isHoverEnabled == false)
    #expect(gate.evaluate(pointerLocation: CGPoint(x: 410, y: 302)) == false)
    #expect(gate.evaluate(pointerLocation: CGPoint(x: 412, y: 305)) == true)
}

@Test func thumbnailWarmThrottlerEnforcesMinimumIntervalPerWindow() {
    var throttler = ThumbnailWarmThrottler(minInterval: 0.8)

    #expect(throttler.shouldWarm(windowID: 10, now: 100.0) == true)
    #expect(throttler.shouldWarm(windowID: 10, now: 100.4) == false)
    #expect(throttler.shouldWarm(windowID: 10, now: 100.79) == false)
    #expect(throttler.shouldWarm(windowID: 20, now: 100.4) == true)
    #expect(throttler.shouldWarm(windowID: 10, now: 100.8) == true)
}

@Test func footerHintsDisableWindowOnlyShortcutsForWindowlessApps() {
    let win = SwitcherItem.window(WindowSnapshot(windowID: 1, pid: 10, bundleIdentifier: "a", appName: "Safari", title: "Home", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let windowless = SwitcherItem.windowlessApp(AppSnapshot(pid: 20, bundleIdentifier: "b", appName: "Finder", isHidden: false))

    let windowHints = Dictionary(uniqueKeysWithValues: SwitcherFooterHints.shortcuts(for: win, layout: .fallback).map { ($0.key, $0.isEnabled) })
    #expect(windowHints["⇥"] == true)
    #expect(windowHints["W"] == true)
    #expect(windowHints["Q"] == true)
    #expect(windowHints["H"] == true)
    #expect(windowHints["M"] == true)
    #expect(windowHints["⎋"] == true)

    let appHints = Dictionary(uniqueKeysWithValues: SwitcherFooterHints.shortcuts(for: windowless, layout: .fallback).map { ($0.key, $0.isEnabled) })
    #expect(appHints["⇥"] == true)
    #expect(appHints["W"] == false)
    #expect(appHints["Q"] == true)
    #expect(appHints["H"] == true)
    #expect(appHints["M"] == false)
    #expect(appHints["⎋"] == true)

    let emptyHints = Dictionary(uniqueKeysWithValues: SwitcherFooterHints.shortcuts(for: nil, layout: .fallback).map { ($0.key, $0.isEnabled) })
    #expect(emptyHints["⇥"] == true)
    #expect(emptyHints["⎋"] == true)
    #expect(emptyHints["W"] == false)
    #expect(emptyHints["Q"] == false)
    #expect(emptyHints["H"] == false)
    #expect(emptyHints["M"] == false)
}

@Test func cardPresentationNormalizesTitlesBadgesAndAccessibilityLabels() {
    let emptyTitleWin = SwitcherItem.window(WindowSnapshot(windowID: 1, pid: 1, bundleIdentifier: "a", appName: "TextEdit", title: "   ", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let pEmpty = SwitcherCardPresentation(item: emptyTitleWin)
    #expect(pEmpty.primaryTitle == "TextEdit")
    #expect(pEmpty.secondaryTitle == "Untitled")
    #expect(pEmpty.isSecondaryMuted == true)
    #expect(pEmpty.badgeText == nil)
    #expect(pEmpty.accessibilityLabel == "TextEdit, Untitled")

    let duplicateTitleWin = SwitcherItem.window(WindowSnapshot(windowID: 2, pid: 2, bundleIdentifier: "b", appName: "Spotify", title: "spotify", frame: .zero, isMinimized: false, isHidden: true, isOnOtherDesktop: false, spaceIndex: 1))
    let pDup = SwitcherCardPresentation(item: duplicateTitleWin)
    #expect(pDup.primaryTitle == "Spotify")
    #expect(pDup.secondaryTitle == "Main window")
    #expect(pDup.isSecondaryMuted == true)
    #expect(pDup.badgeText == "Hidden")
    #expect(pDup.accessibilityLabel == "Spotify, Main window, Hidden")

    let normalWin = SwitcherItem.window(WindowSnapshot(windowID: 3, pid: 3, bundleIdentifier: "c", appName: "Xcode", title: "SwitcherHUDView.swift", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: true, spaceIndex: 2))
    let pNormal = SwitcherCardPresentation(item: normalWin)
    #expect(pNormal.primaryTitle == "Xcode")
    #expect(pNormal.secondaryTitle == "SwitcherHUDView.swift")
    #expect(pNormal.isSecondaryMuted == false)
    #expect(pNormal.badgeText == "Desktop 2")
    #expect(pNormal.accessibilityLabel == "Xcode, SwitcherHUDView.swift, Desktop 2")

    let windowlessHidden = SwitcherItem.windowlessApp(AppSnapshot(pid: 4, bundleIdentifier: "d", appName: "Finder", isHidden: true))
    let pWindowless = SwitcherCardPresentation(item: windowlessHidden)
    #expect(pWindowless.primaryTitle == "Finder")
    #expect(pWindowless.secondaryTitle == "No open windows")
    #expect(pWindowless.isSecondaryMuted == true)
    #expect(pWindowless.badgeText == "Hidden")
    #expect(pWindowless.accessibilityLabel == "Finder, No open windows, Hidden")
}

@MainActor
@Test func viewModelHoverHandlingRespectsDeadzoneAndAvoidsRedundantSelection() {
    let cache = WindowThumbnailCache()
    let vm = SwitcherHUDViewModel(thumbnailCache: cache)
    let items = [1, 2, 3].map { i in
        SwitcherItem.window(WindowSnapshot(windowID: UInt32(i), pid: Int32(i), bundleIdentifier: "b\(i)", appName: "App\(i)", title: "Window \(i)", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    }
    vm.state = SwitcherState(items: items, selectedIndex: 0, isVisible: true)

    var selectedCalls: [Int] = []
    vm.onSelectIndex = { idx in
        selectedCalls.append(idx)
        vm.state.selectedIndex = idx
    }

    vm.suppressHoverSelection(at: CGPoint(x: 100, y: 100))
    vm.handleCardHover(index: 2, pointerLocation: CGPoint(x: 102, y: 102))
    #expect(selectedCalls.isEmpty)

    vm.handleCardHover(index: 2, pointerLocation: CGPoint(x: 110, y: 100))
    #expect(selectedCalls == [2])

    vm.handleCardHover(index: 2, pointerLocation: CGPoint(x: 115, y: 100))
    #expect(selectedCalls == [2])
}

@Test func layoutMetricsHandleNarrowWideOverflowAndConcentricRadii() {
    #expect(SwitcherHUDLayoutMetrics.cardCornerRadius == SwitcherHUDLayoutMetrics.previewCornerRadius + SwitcherHUDLayoutMetrics.cardPadding)

    let single = SwitcherHUDLayoutMetrics(
        itemCount: 1,
        configuredThumbnailWidth: 220,
        configuredMaxColumns: 5,
        maxPanelWidth: 1296,
        maxPanelHeight: 720
    )
    #expect(single.columnCount == 1)
    #expect(single.rowCount == 1)
    #expect(single.footerWidth == SwitcherHUDLayoutMetrics.minFooterWidth)
    #expect(single.hasVerticalOverflow == false)
    #expect(single.scrollHeight == single.estimatedGridHeight)

    let clampedWide = SwitcherHUDLayoutMetrics(
        itemCount: 10,
        configuredThumbnailWidth: 320,
        configuredMaxColumns: 5,
        maxPanelWidth: 1152,
        maxPanelHeight: 720
    )
    #expect(clampedWide.columnCount == 3)
    #expect(clampedWide.gridWidth + SwitcherHUDLayoutMetrics.hudPadding * 2 <= 1152)

    let overflow = SwitcherHUDLayoutMetrics(
        itemCount: 20,
        configuredThumbnailWidth: 260,
        configuredMaxColumns: 5,
        maxPanelWidth: 1600,
        maxPanelHeight: 900
    )
    #expect(overflow.columnCount == 5)
    #expect(overflow.rowCount == 4)
    #expect(overflow.hasVerticalOverflow == true)
    #expect(overflow.scrollHeight == overflow.maxScrollHeight)
}

@Test func footerHintsSpeakNaturalKeyNamesAndUseRestoreForMinimizedWindows() {
    let minimizedWin = SwitcherItem.window(WindowSnapshot(windowID: 9, pid: 10, bundleIdentifier: "a", appName: "Safari", title: "Docs", frame: .zero, isMinimized: true, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let hints = SwitcherFooterHints.hints(for: minimizedWin, layout: .fallback)

    let tabHint = hints.first(where: { $0.id == "switch" })
    let escHint = hints.first(where: { $0.id == "cancel" })
    let minHint = hints.first(where: { $0.id == "minimize" })

    #expect(tabHint?.accessibilityLabel == "Tab, Switch")
    #expect(escHint?.accessibilityLabel == "Escape, Cancel")
    #expect(minHint?.label == "Restore")
    #expect(minHint?.isEnabled == true)

    let windowless = SwitcherItem.windowlessApp(AppSnapshot(pid: 20, bundleIdentifier: "b", appName: "Finder", isHidden: false))
    let closeHint = SwitcherFooterHints.hints(for: windowless, layout: .fallback).first(where: { $0.id == "close" })
    #expect(closeHint?.accessibilityLabel == "W, Close, unavailable")
}

@Test func footerHintsAdaptKeycapAndSpokenLabelsToKeyboardLayout() {
    let azerty = KeyboardLayoutSnapshot(
        inputSourceID: "com.apple.keylayout.French",
        localizedName: "French",
        symbolsByKeyCode: [
            13: "Z",
            12: "A",
            4: "H",
            46: ","
        ],
        revision: 3
    )

    let win = SwitcherItem.window(WindowSnapshot(windowID: 1, pid: 10, bundleIdentifier: "a", appName: "Safari", title: "Home", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let hints = Dictionary(uniqueKeysWithValues: SwitcherFooterHints.hints(for: win, layout: azerty).map { ($0.id, $0) })

    #expect(hints["close"]?.key == "Z")
    #expect(hints["close"]?.accessibilityLabel == "Z, Close")
    #expect(hints["quit"]?.key == "A")
    #expect(hints["quit"]?.accessibilityLabel == "A, Quit")
    #expect(hints["hide"]?.key == "H")
    #expect(hints["hide"]?.accessibilityLabel == "H, Hide")
    #expect(hints["minimize"]?.key == ",")
    #expect(hints["minimize"]?.accessibilityLabel == ",, Minimize")
    #expect(hints["switch"]?.key == "⇥")
    #expect(hints["cancel"]?.key == "⎋")

    let windowless = SwitcherItem.windowlessApp(AppSnapshot(pid: 20, bundleIdentifier: "b", appName: "Finder", isHidden: false))
    let appClose = SwitcherFooterHints.hints(for: windowless, layout: azerty).first(where: { $0.id == "close" })
    #expect(appClose?.key == "Z")
    #expect(appClose?.isEnabled == false)
    #expect(appClose?.accessibilityLabel == "Z, Close, unavailable")
}

@Test func cardPresentationVoiceOverAnnouncementIncludesPositionWhenMultipleItems() {
    let win = SwitcherItem.window(WindowSnapshot(windowID: 1, pid: 1, bundleIdentifier: "a", appName: "Xcode", title: "AppDelegate.swift", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let p = SwitcherCardPresentation(item: win)
    #expect(p.announcement(index: 0, total: 1) == "Xcode, AppDelegate.swift")
    #expect(p.announcement(index: 1, total: 6) == "Xcode, AppDelegate.swift, 2 of 6")
}

@MainActor
@Test func switcherHUDInitializesCleanlyForSystemAppearance() {
    _ = NSApplication.shared
    let cache = WindowThumbnailCache()
    let vm = SwitcherHUDViewModel(thumbnailCache: cache)
    let panel = SwitcherHUDPanel(viewModel: vm)
    _ = SwitcherHUDView(model: vm)
    panel.hide()
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var value: Bool { lock.withLock { flag } }
    func setTrue() { lock.withLock { flag = true } }
}

private final class FakeSwitcherEnvironment: SwitcherWindowDiscovering, @unchecked Sendable {
    private let lock = NSLock()
    private var _items: [SwitcherItem]
    private var _focusedWindowByPID: [Int32: UInt32]
    private var _frontmostPID: Int32?
    private var _activatedItems: [SwitcherItem] = []

    init(items: [SwitcherItem], focusedWindowByPID: [Int32: UInt32], frontmostPID: Int32?) {
        self._items = items
        self._focusedWindowByPID = focusedWindowByPID
        self._frontmostPID = frontmostPID
    }

    var frontmostPID: Int32? {
        get { lock.withLock { _frontmostPID } }
        set { lock.withLock { _frontmostPID = newValue } }
    }

    var activatedItems: [SwitcherItem] {
        lock.withLock { _activatedItems }
    }

    func recordActivation(_ item: SwitcherItem) {
        lock.withLock { _activatedItems.append(item) }
    }

    func setFocusedWindow(_ wid: UInt32, forPID pid: Int32) {
        lock.withLock { _focusedWindowByPID[pid] = wid }
    }

    func discoverItems() -> [SwitcherItem] {
        lock.withLock { _items }
    }

    func focusedWindowID(forPID pid: Int32?) -> UInt32? {
        lock.withLock {
            guard let resolvedPID = pid ?? _frontmostPID else { return nil }
            return _focusedWindowByPID[resolvedPID]
        }
    }
}

private final class RecordingHUDPresenter: SwitcherHUDPresenting, @unchecked Sendable {
    private let lock = NSLock()
    private var _lastPresentedState: SwitcherState?
    private var _presentCount = 0
    private var _hideCount = 0

    var lastPresentedState: SwitcherState? { lock.withLock { _lastPresentedState } }
    var presentCount: Int { lock.withLock { _presentCount } }
    var hideCount: Int { lock.withLock { _hideCount } }

    func present(
        state: SwitcherState,
        config: SwitcherConfig,
        screenRecordingGranted: Bool,
        windowIDs: [UInt32],
        onSelectIndex: @escaping @Sendable (Int) -> Void,
        onCommitIndex: @escaping @Sendable (Int) -> Void,
        onEffectiveColumns: @escaping @Sendable (Int) -> Void
    ) {
        lock.withLock {
            _lastPresentedState = state
            _presentCount += 1
        }
        onEffectiveColumns(max(1, min(config.maxColumns, state.items.count)))
    }

    func update(
        state: SwitcherState,
        resizePanel: Bool,
        onEffectiveColumns: @escaping @Sendable (Int) -> Void
    ) {
        lock.withLock {
            _lastPresentedState = state
        }
    }

    func hide() {
        lock.withLock { _hideCount += 1 }
    }

    func updateConfig(_ config: SwitcherConfig) {}
    func updateScreenRecordingGranted(_ granted: Bool) {}
    func warmThumbnail(windowID: UInt32, targetWidth: Int) {}
    func stop() {}
}

private final class ManualRunnerQueue: @unchecked Sendable {
    private let lock = NSLock()
    private var blocks: [@Sendable () -> Void] = []

    func enqueue(_ block: @escaping @Sendable () -> Void) {
        lock.withLock { blocks.append(block) }
    }

    func runLast() {
        let block: (@Sendable () -> Void)? = lock.withLock {
            guard !blocks.isEmpty else { return nil }
            return blocks.removeLast()
        }
        block?()
    }

    func drainAll() {
        while true {
            let next: (@Sendable () -> Void)? = lock.withLock {
                guard !blocks.isEmpty else { return nil }
                return blocks.removeFirst()
            }
            guard let next else { break }
            next()
        }
    }
}

@Test func switcherTransientResetAndLostCommandRecoveryStopSwallowingKeys() {
    let wA = SwitcherItem.window(WindowSnapshot(windowID: 101, pid: 10, bundleIdentifier: "a", appName: "AppA", title: "A", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let wB = SwitcherItem.window(WindowSnapshot(windowID: 201, pid: 20, bundleIdentifier: "b", appName: "AppB", title: "B", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))

    let env = FakeSwitcherEnvironment(items: [wA, wB], focusedWindowByPID: [10: 101, 20: 201], frontmostPID: 10)
    let hud = RecordingHUDPresenter()
    let controller = SwitcherController(
        config: SwitcherConfig(),
        discovery: env,
        frontmostAppPIDProvider: { env.frontmostPID },
        ownPID: 9999,
        itemActivator: { env.recordActivation($0) },
        hudPresenter: hud,
        asyncActionRunner: { $0() },
        focusWorkerRunner: { $0() }
    )

    let cmdTab = KeyEvent(kind: .keyDown, keyCode: 48, modifiers: .command, isAutoRepeat: false, timestampNs: 1, userData: 0)
    let plainKeyA = KeyEvent(kind: .keyDown, keyCode: 0, modifiers: [], isAutoRepeat: false, timestampNs: 2, userData: 0)

    #expect(controller.handleKeyEvent(cmdTab) == true)
    #expect(hud.presentCount == 1)
    controller.resetTransientState()
    #expect(hud.hideCount == 1)
    #expect(controller.handleKeyEvent(plainKeyA) == false)

    #expect(controller.handleKeyEvent(cmdTab) == true)
    controller.reconcileModifiers(.command)
    #expect(hud.hideCount == 1)
    controller.reconcileModifiers([])
    #expect(hud.hideCount == 2)
    #expect(controller.handleKeyEvent(plainKeyA) == false)

    #expect(controller.handleKeyEvent(cmdTab) == true)
    #expect(controller.handleKeyEvent(plainKeyA) == false)
    #expect(hud.hideCount == 3)
    #expect(env.activatedItems.isEmpty)
}

@Test func remoteTokenProberCachesHitsRespectsBudgetAndStopsOnCannotComplete() {
    let cache = RemoteTokenProbeCache(maxEntries: 2)

    var probes1: [UInt64] = []
    let found1: String? = PrivateWindowSPI.probeRemoteToken(
        pid: 100,
        windowID: 555,
        cache: cache,
        maxProbeCount: 100,
        timeBudgetSeconds: 1.0,
        now: { 0.0 }
    ) { eid in
        probes1.append(eid)
        return eid == 42 ? ("win-555", .success, 555) : (nil, .invalidUIElement, 0)
    }
    #expect(found1 == "win-555")
    #expect(probes1.count == 43)

    var probes2: [UInt64] = []
    let found2: String? = PrivateWindowSPI.probeRemoteToken(
        pid: 100,
        windowID: 555,
        cache: cache,
        maxProbeCount: 100,
        timeBudgetSeconds: 1.0,
        now: { 0.0 }
    ) { eid in
        probes2.append(eid)
        return eid == 42 ? ("win-555", .success, 555) : (nil, .invalidUIElement, 0)
    }
    #expect(found2 == "win-555")
    #expect(probes2 == [42])

    var probes3: [UInt64] = []
    let found3: String? = PrivateWindowSPI.probeRemoteToken(
        pid: 100,
        windowID: 555,
        cache: cache,
        maxProbeCount: 100,
        timeBudgetSeconds: 1.0,
        now: { 0.0 }
    ) { eid in
        probes3.append(eid)
        return eid == 7 ? ("win-555-new", .success, 555) : (nil, .invalidUIElement, 0)
    }
    #expect(found3 == "win-555-new")
    #expect(probes3.first == 42)
    #expect(cache.elementID(for: 100, windowID: 555) == 7)

    var fakeTime = 10.0
    var budgetProbes = 0
    let timedOut: String? = PrivateWindowSPI.probeRemoteToken(
        pid: 200,
        windowID: 888,
        cache: cache,
        maxProbeCount: 256,
        timeBudgetSeconds: 0.05,
        now: { fakeTime }
    ) { _ in
        budgetProbes += 1
        fakeTime += 0.02
        return (nil, .invalidUIElement, 0)
    }
    #expect(timedOut == nil)
    #expect(budgetProbes <= 3)

    var hungProbes = 0
    let hungResult: String? = PrivateWindowSPI.probeRemoteToken(
        pid: 300,
        windowID: 999,
        cache: cache,
        maxProbeCount: 256,
        timeBudgetSeconds: 1.0,
        now: { 0.0 }
    ) { _ in
        hungProbes += 1
        return (nil, .cannotComplete, 0)
    }
    #expect(hungResult == nil)
    #expect(hungProbes == 1)

    cache.setElementID(1, for: 1, windowID: 1)
    cache.setElementID(2, for: 2, windowID: 2)
    cache.setElementID(3, for: 3, windowID: 3)
    #expect(cache.count == 2)
}

private final class WarmTrackingHUDPresenter: SwitcherHUDPresenting, @unchecked Sendable {
    private let lock = NSLock()
    private var _warmedWindowIDs: [UInt32] = []

    var warmedWindowIDs: [UInt32] { lock.withLock { _warmedWindowIDs } }

    func present(
        state: SwitcherState,
        config: SwitcherConfig,
        screenRecordingGranted: Bool,
        windowIDs: [UInt32],
        onSelectIndex: @escaping @Sendable (Int) -> Void,
        onCommitIndex: @escaping @Sendable (Int) -> Void,
        onEffectiveColumns: @escaping @Sendable (Int) -> Void
    ) {}
    func update(state: SwitcherState, resizePanel: Bool, onEffectiveColumns: @escaping @Sendable (Int) -> Void) {}
    func hide() {}
    func updateConfig(_ config: SwitcherConfig) {}
    func updateScreenRecordingGranted(_ granted: Bool) {}
    func warmThumbnail(windowID: UInt32, targetWidth: Int) {
        lock.withLock { _warmedWindowIDs.append(windowID) }
    }
    func stop() {}
}

@Test func thumbnailCacheWarmsOutgoingWindowOnFocusLoss() {
    let w1 = SwitcherItem.window(WindowSnapshot(windowID: 101, pid: 10, bundleIdentifier: "a", appName: "AppA", title: "A1", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let w2 = SwitcherItem.window(WindowSnapshot(windowID: 201, pid: 20, bundleIdentifier: "b", appName: "AppB", title: "B1", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let w3 = SwitcherItem.window(WindowSnapshot(windowID: 301, pid: 30, bundleIdentifier: "c", appName: "AppC", title: "C1", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))

    let env = FakeSwitcherEnvironment(items: [w1, w2, w3], focusedWindowByPID: [10: 101, 20: 201, 30: 301], frontmostPID: 10)
    let hud = WarmTrackingHUDPresenter()
    let controller = SwitcherController(
        config: SwitcherConfig(),
        discovery: env,
        frontmostAppPIDProvider: { env.frontmostPID },
        ownPID: 9999,
        itemActivator: { _ in },
        hudPresenter: hud,
        asyncActionRunner: { $0() },
        focusWorkerRunner: { $0() }
    )
    controller.setScreenRecordingGranted(true)

    controller.recordExternalAppActivation(pid: 10)
    #expect(hud.warmedWindowIDs.isEmpty)

    env.frontmostPID = 20
    controller.recordExternalAppActivation(pid: 20)
    #expect(hud.warmedWindowIDs == [101])

    env.frontmostPID = 30
    controller.recordExternalWindowFocus(windowID: 301, pid: 30)
    #expect(hud.warmedWindowIDs == [101, 201])

    env.frontmostPID = 40
    controller.recordExternalAppActivation(pid: 40)
    #expect(hud.warmedWindowIDs == [101, 201, 301])
}

private final class RecordingNotificationCenter: NotificationCenter, @unchecked Sendable {
    private let lock = NSLock()
    private var activeTokenIDs: Set<ObjectIdentifier> = []
    private var _addedCount = 0
    private var _removedCount = 0

    var activeObserverCount: Int { lock.withLock { activeTokenIDs.count } }
    var addedCount: Int { lock.withLock { _addedCount } }
    var removedCount: Int { lock.withLock { _removedCount } }

    override func addObserver(
        forName name: NSNotification.Name?,
        object obj: Any?,
        queue: OperationQueue?,
        using block: @escaping @Sendable (Notification) -> Void
    ) -> any NSObjectProtocol {
        let token = super.addObserver(forName: name, object: obj, queue: queue, using: block)
        lock.withLock {
            _ = activeTokenIDs.insert(ObjectIdentifier(token as AnyObject))
            _addedCount += 1
        }
        return token
    }

    override func removeObserver(_ observer: Any) {
        let removedActive = lock.withLock {
            activeTokenIDs.remove(ObjectIdentifier(observer as AnyObject)) != nil
        }
        if removedActive {
            lock.withLock { _removedCount += 1 }
        }
        super.removeObserver(observer)
    }
}

private final class FakeAXObserverHandle: SwitcherAXObserverHandle, @unchecked Sendable {
    let pid: pid_t
    private let onDetach: @Sendable (pid_t) -> Void
    private let lock = NSLock()
    private var detached = false

    init(pid: pid_t, onDetach: @escaping @Sendable (pid_t) -> Void) {
        self.pid = pid
        self.onDetach = onDetach
    }

    func detach() {
        let shouldDetach = lock.withLock { () -> Bool in
            guard !detached else { return false }
            detached = true
            return true
        }
        if shouldDetach {
            onDetach(pid)
        }
    }
}

private final class FakeAXObserverBackend: SwitcherAXObserverBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var _attachedPIDs: [pid_t] = []
    private var _detachedPIDs: [pid_t] = []
    private weak var _lastRefconBox: SwitcherAXObserverRefcon?
    private var _lastRefconAddress: UInt = 0

    var attachedPIDs: [pid_t] { lock.withLock { _attachedPIDs } }
    var detachedPIDs: [pid_t] { lock.withLock { _detachedPIDs } }
    var lastRefconBox: SwitcherAXObserverRefcon? { lock.withLock { _lastRefconBox } }
    var lastRefconAddress: UInt { lock.withLock { _lastRefconAddress } }

    func attach(pid: pid_t, refconBox: SwitcherAXObserverRefcon) -> (any SwitcherAXObserverHandle)? {
        let addr = UInt(bitPattern: Unmanaged.passUnretained(refconBox).toOpaque())
        lock.withLock {
            _attachedPIDs.append(pid)
            _lastRefconBox = refconBox
            _lastRefconAddress = addr
        }
        return FakeAXObserverHandle(pid: pid) { [weak self] detachedPID in
            self?.lock.withLock {
                self?._detachedPIDs.append(detachedPID)
            }
        }
    }
}

private final class ControllerStrongHolder: @unchecked Sendable {
    var controller: SwitcherController?
}

private final class WeakBox<T: AnyObject>: @unchecked Sendable {
    weak var value: T?
    init(_ value: T?) { self.value = value }
}

@Test func switcherObserverTeardownOnDeinitWithoutStopRemovesAllObserversAndInvalidatesWeakRefcon() async throws {
    let wA = SwitcherItem.window(WindowSnapshot(windowID: 101, pid: 10, bundleIdentifier: "a", appName: "AppA", title: "A", frame: .zero, isMinimized: false, isHidden: false, isOnOtherDesktop: false, spaceIndex: 1))
    let env = FakeSwitcherEnvironment(items: [wA], focusedWindowByPID: [10: 101], frontmostPID: 10)
    let center = RecordingNotificationCenter()
    let backend = FakeAXObserverBackend()
    let holder = ControllerStrongHolder()

    holder.controller = SwitcherController(
        config: SwitcherConfig(),
        discovery: env,
        frontmostAppPIDProvider: { env.frontmostPID },
        ownPID: 9999,
        itemActivator: { _ in },
        hudPresenter: RecordingHUDPresenter(),
        asyncActionRunner: { $0() },
        focusWorkerRunner: { $0() },
        notificationCenter: center,
        axObserverBackend: backend
    )
    let weakController = WeakBox(holder.controller)
    holder.controller?.start()

    await MainActor.run {}

    #expect(center.addedCount == 2)
    #expect(center.activeObserverCount == 2)
    #expect(backend.attachedPIDs == [10])
    #expect(backend.detachedPIDs.isEmpty)

    let refconAddr = backend.lastRefconAddress
    #expect(refconAddr != 0)
    #expect(backend.lastRefconBox?.controller === holder.controller)

    // Verify callback dispatch works while controller is live.
    if let livePtr = UnsafeMutableRawPointer(bitPattern: refconAddr) {
        SwitcherAXObserverRefcon.dispatchFocusedWindowNotification(
            element: AXUIElementCreateApplication(getpid()),
            refcon: livePtr
        )
    }

    // Drop the last strong reference off the main thread while the main queue is temporarily gated,
    // verifying `deinit` synchronously invalidates the weak-box refcon while keeping the box alive
    // until main-queue cleanup removes the AXObserver and notification center observers.
    struct MidTeardownSnapshot: Sendable {
        let controllerWasNilBeforeMainCleanup: Bool
        let refconStillAliveBeforeMainCleanup: Bool
        let controllerInBoxWasNilBeforeMainCleanup: Bool
        let detachedBeforeMainCleanup: Bool
    }

    let snapshot = await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
            let mainEntered = DispatchSemaphore(value: 0)
            let releaseMain = DispatchSemaphore(value: 0)
            DispatchQueue.main.async {
                mainEntered.signal()
                _ = releaseMain.wait(timeout: .now() + 2.0)
            }
            _ = mainEntered.wait(timeout: .now() + 2.0)

            autoreleasepool {
                holder.controller = nil
            }

            let controllerIsNil = (weakController.value == nil)
            let boxBeforeCleanup = backend.lastRefconBox
            let refconStillAlive = (boxBeforeCleanup != nil)
            let boxControllerIsNil = (boxBeforeCleanup?.controller == nil)
            let detachedBefore = !backend.detachedPIDs.isEmpty

            // Safe in-flight callback dispatch after controller deinit but before main-queue detach completes.
            if boxBeforeCleanup != nil, let ptr = UnsafeMutableRawPointer(bitPattern: refconAddr) {
                SwitcherAXObserverRefcon.dispatchFocusedWindowNotification(
                    element: AXUIElementCreateApplication(getpid()),
                    refcon: ptr
                )
            }

            releaseMain.signal()
            continuation.resume(returning: MidTeardownSnapshot(
                controllerWasNilBeforeMainCleanup: controllerIsNil,
                refconStillAliveBeforeMainCleanup: refconStillAlive,
                controllerInBoxWasNilBeforeMainCleanup: boxControllerIsNil,
                detachedBeforeMainCleanup: detachedBefore
            ))
        }
    }

    #expect(snapshot.controllerWasNilBeforeMainCleanup == true)
    #expect(snapshot.refconStillAliveBeforeMainCleanup == true)
    #expect(snapshot.controllerInBoxWasNilBeforeMainCleanup == true)
    #expect(snapshot.detachedBeforeMainCleanup == false)

    await MainActor.run {}

    #expect(backend.detachedPIDs == [10])
    #expect(backend.lastRefconBox == nil)
    #expect(center.removedCount == 2)
    #expect(center.activeObserverCount == 0)

    // Posting notifications afterwards must not re-attach or touch any observer.
    center.post(
        name: NSWorkspace.didActivateApplicationNotification,
        object: nil,
        userInfo: [NSWorkspace.applicationUserInfoKey: NSRunningApplication.current]
    )
    center.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    await MainActor.run {}
    #expect(backend.attachedPIDs == [10])
}

@Test func switcherStopCancelsPendingStartAndReplacesAXObserverCleanlyOnAppSwitch() async throws {
    let env = FakeSwitcherEnvironment(items: [], focusedWindowByPID: [:], frontmostPID: 10)
    let center = RecordingNotificationCenter()
    let backend = FakeAXObserverBackend()

    let controller = SwitcherController(
        config: SwitcherConfig(),
        discovery: env,
        frontmostAppPIDProvider: { env.frontmostPID },
        ownPID: 9999,
        itemActivator: { _ in },
        hudPresenter: RecordingHUDPresenter(),
        asyncActionRunner: { $0() },
        focusWorkerRunner: { $0() },
        notificationCenter: center,
        axObserverBackend: backend
    )

    // Calling stop() before start()'s main-queue block runs must prevent stale registration.
    controller.start()
    controller.stop()
    await MainActor.run {}
    #expect(center.addedCount == 0)
    #expect(backend.attachedPIDs.isEmpty)

    // Starting cleanly registers workspace, space, and initial AX observer.
    controller.start()
    await MainActor.run {}
    #expect(center.activeObserverCount == 2)
    #expect(backend.attachedPIDs == [10])
    let firstBox = WeakBox(backend.lastRefconBox)
    #expect(firstBox.value != nil)

    // Switching active app detaches the prior AX observer, invalidates & releases its box, and attaches the new PID.
    center.post(
        name: NSWorkspace.didActivateApplicationNotification,
        object: nil,
        userInfo: [NSWorkspace.applicationUserInfoKey: NSRunningApplication.current]
    )
    await MainActor.run {}
    #expect(backend.detachedPIDs == [10])
    #expect(firstBox.value == nil)
    #expect(backend.attachedPIDs == [10, getpid()])
    let secondBox = WeakBox(backend.lastRefconBox)
    #expect(secondBox.value?.controller === controller)

    controller.stop()
    await MainActor.run {}
    #expect(center.activeObserverCount == 0)
    #expect(backend.detachedPIDs == [10, getpid()])
    #expect(secondBox.value == nil)
}
