import AppKit
import EditorUI

@MainActor
private func bootstrap() {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let delegate = EditorAppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) {
        app.run()
    }
}

bootstrap()
