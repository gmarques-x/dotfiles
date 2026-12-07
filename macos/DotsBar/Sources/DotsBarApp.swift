import AppKit
import ServiceManagement

@MainActor
final class DotsBarDelegate: NSObject, NSApplicationDelegate {
    private var toggleItem: NSStatusItem!
    private var spacerItem: NSStatusItem!
    private var state: BarState = .expanded
    private var lastPositionWarning = false
    private var screenObserver: NSObjectProtocol?
    private var toggleMoveObserver: NSObjectProtocol?
    private var pendingAdjust: DispatchWorkItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Order matters on macOS: items created earlier stay to the RIGHT,
        // so creating toggleItem first places spacerItem immediately to its LEFT.
        toggleItem = NSStatusBar.system.statusItem(withLength: CGFloat(BarLayout.toggleLength))
        toggleItem.autosaveName = "DotsBar.toggle"

        spacerItem = NSStatusBar.system.statusItem(withLength: CGFloat(BarLayout.expandedSpacerLength))
        spacerItem.autosaveName = "DotsBar.spacer"

        configureToggleButton()
        configureSpacerButton()
        applyState(.expanded)
        installGeometryObservers()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self else { return }
            if self.isSpacerSafelyToLeft() {
                self.applyState(.collapsed)
            }
        }
    }

    deinit {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
        if let toggleMoveObserver {
            NotificationCenter.default.removeObserver(toggleMoveObserver)
        }
    }

    private func installGeometryObservers() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.scheduleCollapsedWidthRefresh()
            }
        }

        if let toggleWindow = toggleItem.button?.window {
            toggleMoveObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didMoveNotification,
                object: toggleWindow,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.scheduleCollapsedWidthRefresh()
                }
            }
        }
    }

    private func scheduleCollapsedWidthRefresh() {
        guard state == .collapsed else { return }
        pendingAdjust?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.state == .collapsed else { return }
            let target = CGFloat(self.computeCollapsedLength())
            if abs(self.spacerItem.length - target) > 4.0 {
                self.spacerItem.length = target
            }
        }
        pendingAdjust = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    private func configureToggleButton() {
        guard let button = toggleItem.button else { return }
        button.target = self
        button.action = #selector(handleToggleClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.imagePosition = .imageOnly
    }

    private func configureSpacerButton() {
        guard let button = spacerItem.button else { return }
        button.target = self
        button.action = #selector(handleSpacerClick(_:))
        button.sendAction(on: [.rightMouseUp])
        button.imagePosition = .imageOnly
        button.image = makeTransparentImage()
        button.toolTip = "Dots Bar hidden boundary — Hold ⌘ and drag icons left of this space to hide them"
    }

    private func makeTransparentImage() -> NSImage {
        let img = NSImage(size: NSSize(width: 10, height: 18))
        img.isTemplate = true
        return img
    }

    private func isSpacerSafelyToLeft() -> Bool {
        let spacerX = spacerItem.button?.window.map { Double($0.frame.minX) }
        let toggleX = toggleItem.button?.window.map { Double($0.frame.minX) }
        return BarLayout.canCollapse(spacerMinX: spacerX, toggleMinX: toggleX)
    }

    private func computeCollapsedLength() -> Double {
        let toggleWindow = toggleItem.button?.window
        let toggleMinX = toggleWindow.map { Double($0.frame.minX) }
        let screen = toggleWindow?.screen ?? NSScreen.main
        let screenFrame = screen?.frame
        let auxRight = screen?.auxiliaryTopRightArea

        return BarLayout.collapsedSpacerLength(
            toggleMinX: toggleMinX,
            screenMinX: screenFrame.map { Double($0.minX) },
            screenWidth: screenFrame.map { Double($0.width) },
            auxiliaryTopRightMinX: auxRight.map { Double($0.minX) },
            auxiliaryTopRightWidth: auxRight.map { Double($0.width) }
        )
    }

    private func applyState(_ next: BarState) {
        if next == .collapsed && !isSpacerSafelyToLeft() {
            state = .expanded
            lastPositionWarning = true
            render()
            return
        }
        lastPositionWarning = false
        state = next
        render()
    }

    private func render() {
        switch state {
        case .collapsed:
            spacerItem.length = CGFloat(computeCollapsedLength())
        case .expanded:
            spacerItem.length = CGFloat(BarLayout.expandedSpacerLength)
        }

        if let spacerButton = spacerItem.button {
            spacerButton.image = state == .expanded ? makeTransparentImage() : nil
        }

        if let toggleButton = toggleItem.button {
            let symbolConfig = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
            if let img = NSImage(
                systemSymbolName: state.chevronSymbolName,
                accessibilityDescription: state.accessibilityDescription
            )?.withSymbolConfiguration(symbolConfig) {
                img.isTemplate = true
                toggleButton.image = img
                toggleButton.title = ""
            } else {
                toggleButton.image = nil
                toggleButton.title = state.chevronFallbackTitle
            }
            toggleButton.toolTip = lastPositionWarning
                ? "Hold ⌘ and drag the spacer immediately to the left of > to enable hiding"
                : state.tooltip
        }
    }

    @objc private func handleToggleClick(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let isRight = event?.type == .rightMouseUp
        let isCtrl = event?.modifierFlags.contains(.control) ?? false

        switch BarClickRouter.action(isRightClick: isRight, isControlPressed: isCtrl) {
        case .toggle:
            applyState(state.toggled)
        case .showSettingsMenu:
            showSettingsMenu(from: toggleItem)
        }
    }

    @objc private func handleSpacerClick(_ sender: NSStatusBarButton) {
        showSettingsMenu(from: toggleItem)
    }

    private func showSettingsMenu(from item: NSStatusItem) {
        let menu = NSMenu(title: "Dots Bar")

        if lastPositionWarning {
            let hint = NSMenuItem(title: "⌘-drag spacer to the left of > to hide icons", action: nil, keyEquivalent: "")
            hint.isEnabled = false
            menu.addItem(hint)
            menu.addItem(.separator())
        }

        let loginItem = NSMenuItem(
            title: "Start at Login",
            action: #selector(toggleStartAtLogin(_:)),
            keyEquivalent: ""
        )
        loginItem.target = self
        loginItem.state = isStartAtLoginEnabled() ? .on : .off
        menu.addItem(loginItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "Quit Dots Bar",
            action: #selector(quitApp(_:)),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    private func isStartAtLoginEnabled() -> Bool {
        SMAppService.mainApp.status == .enabled
    }

    @objc private func toggleStartAtLogin(_ sender: NSMenuItem) {
        do {
            if isStartAtLoginEnabled() {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSSound.beep()
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Could not update Start at Login"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "OK")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    @objc private func quitApp(_ sender: Any?) {
        NSApp.terminate(nil)
    }
}

@main
struct DotsBarMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = DotsBarDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}
