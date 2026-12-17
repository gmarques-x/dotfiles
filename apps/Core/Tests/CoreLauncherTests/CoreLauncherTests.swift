import Foundation
import Testing
@testable import CoreConfig
@testable import CoreEventEngine
@testable import CoreLauncher

@Test func launchesAppWhenNotRunning() throws {
    let shortcut = try #require(KeyShortcut(string: "hyper+t"))
    let binding = LauncherBinding(shortcut: shortcut, bundleIdentifier: "com.mitchellh.ghostty", appPath: "/Applications/Ghostty.app", appName: "Ghostty", toggleHide: true)
    #expect(LauncherDecisionEngine.decide(binding: binding, runningApp: nil) == .launch(appPath: "/Applications/Ghostty.app", bundleIdentifier: "com.mitchellh.ghostty"))
}

@Test func activatesRunningBackgroundApp() throws {
    let shortcut = try #require(KeyShortcut(string: "hyper+t"))
    let binding = LauncherBinding(shortcut: shortcut, bundleIdentifier: "com.mitchellh.ghostty", appPath: "/Applications/Ghostty.app", appName: "Ghostty", toggleHide: true)
    let state = RunningAppState(pid: 42, bundleIdentifier: "com.mitchellh.ghostty", isActive: false, isHidden: false)
    #expect(LauncherDecisionEngine.decide(binding: binding, runningApp: state) == .activate(pid: 42))
}

@Test func togglesHideOnlyWhenFrontmostAndEnabled() throws {
    let shortcut = try #require(KeyShortcut(string: "hyper+t"))
    let hideOn = LauncherBinding(shortcut: shortcut, bundleIdentifier: "com.mitchellh.ghostty", appPath: "/Applications/Ghostty.app", appName: "Ghostty", toggleHide: true)
    let hideOff = LauncherBinding(shortcut: shortcut, bundleIdentifier: "com.mitchellh.ghostty", appPath: "/Applications/Ghostty.app", appName: "Ghostty", toggleHide: false)
    let frontmost = RunningAppState(pid: 42, bundleIdentifier: "com.mitchellh.ghostty", isActive: true, isHidden: false)

    #expect(LauncherDecisionEngine.decide(binding: hideOn, runningApp: frontmost) == .hide(pid: 42))
    #expect(LauncherDecisionEngine.decide(binding: hideOff, runningApp: frontmost) == .activate(pid: 42))
}

@Test func skipsBindingsWithNilShortcut() throws {
    let unbound = LauncherBinding(
        shortcut: nil,
        bundleIdentifier: "com.apple.Safari",
        appPath: "/Applications/Safari.app",
        appName: "Safari"
    )
    let boundShortcut = try #require(KeyShortcut(string: "hyper+g"))
    let bound = LauncherBinding(
        shortcut: boundShortcut,
        bundleIdentifier: "com.mitchellh.ghostty",
        appPath: "/Applications/Ghostty.app",
        appName: "Ghostty"
    )

    // Decision engine still works cleanly if triggered manually with nil shortcut
    #expect(LauncherDecisionEngine.decide(binding: unbound, runningApp: nil) == .launch(appPath: "/Applications/Safari.app", bundleIdentifier: "com.apple.Safari"))

    // Controller ignores nil-shortcut bindings on keyDown
    let controller = AppLauncherController(config: LauncherConfig(enabled: true, bindings: [unbound]))
    let keyEvent = KeyEvent(
        kind: .keyDown,
        keyCode: boundShortcut.keyCode,
        modifiers: boundShortcut.modifiers,
        isAutoRepeat: false,
        timestampNs: 0,
        userData: 0
    )
    #expect(controller.handleKeyDown(keyEvent) == false)

    // Unrelated key does not match when both unbound and bound exist
    controller.updateConfig(LauncherConfig(enabled: true, bindings: [unbound, bound]))
    let unrelated = KeyEvent(
        kind: .keyDown,
        keyCode: 0,
        modifiers: .hyper,
        isAutoRepeat: false,
        timestampNs: 0,
        userData: 0
    )
    #expect(controller.handleKeyDown(unrelated) == false)
}

@Test func onStatusMessageIsSynchronizedAndReportsMissingApp() {
    let controller = AppLauncherController(config: LauncherConfig(enabled: true, bindings: []))

    final class MessageBox: @unchecked Sendable {
        private let lock = NSLock()
        private var _messages: [String] = []
        var messages: [String] { lock.withLock { _messages } }
        func append(_ msg: String) { lock.withLock { _messages.append(msg) } }
    }
    let box = MessageBox()

    // Concurrent reads/writes to onStatusMessage must remain synchronized and crash-free.
    DispatchQueue.concurrentPerform(iterations: 64) { idx in
        if idx.isMultiple(of: 2) {
            controller.onStatusMessage = { msg in box.append(msg) }
        } else {
            _ = controller.onStatusMessage
        }
    }

    controller.onStatusMessage = { msg in box.append(msg) }
    let missingBinding = LauncherBinding(
        shortcut: nil,
        bundleIdentifier: "com.dotfiles.nonexistent.\(UUID().uuidString)",
        appPath: "/Applications/NonExistent-\(UUID().uuidString).app",
        appName: "GhostApp"
    )
    controller.trigger(missingBinding)
    #expect(box.messages.count == 1)
    #expect(box.messages.first?.contains("GhostApp") == true)
}
