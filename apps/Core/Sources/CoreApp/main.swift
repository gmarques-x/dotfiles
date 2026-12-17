import AppKit
import CoreUI
import Darwin

/// Entry point for `Core`.
/// Supports `--restore-shortcuts` and `-h` / `--help` before starting the menu-bar app.
if let exitCode = CoreCLI.handleArguments(CommandLine.arguments) {
    exit(exitCode)
}

@MainActor
private func bootstrap() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) {
        app.run()
    }
}

bootstrap()
