import CoreWindows
import Foundation
import os

private let cliLogger = Logger(subsystem: "com.dotfiles.core", category: "CoreUI")

/// Handles non-GUI CLI utility flags for the `Core` executable before `NSApplication` launches.
///
/// Supported flags:
/// - `--restore-shortcuts`: Restores any macOS shortcuts that Core previously auto-disabled or
///   relocated, waits for macOS `activateSettings -u` to apply them, clears Core's tracking
///   records, and exits `0`. Useful after a crash or before uninstalling Core.
/// - `-h`, `--help`: Prints CLI usage information and exits `0`.
public enum CoreCLI {
    public static let usageText = """
    Usage: Core [options]

    Options:
      --restore-shortcuts   Restore macOS shortcuts auto-disabled or relocated by Core and exit.
      -h, --help            Show this help message and exit.
    """

    /// Inspects `arguments` (typically `CommandLine.arguments`).
    /// Returns a process exit code if a CLI flag was handled, or `nil` to continue launching the menu-bar app.
    public static func handleArguments(
        _ arguments: [String],
        restore: () -> ShortcutRestoreOutcome = {
            SystemShortcutConflictResolver.restoreStoredDisabledShortcuts(waitForActivation: true)
        },
        output: (String) -> Void = { print($0) }
    ) -> Int32? {
        let flags = Array(arguments.dropFirst())

        if flags.contains("--help") || flags.contains("-h") {
            output(usageText)
            return 0
        }

        if flags.contains("--restore-shortcuts") {
            let outcome = restore()
            cliLogger.info("CLI --restore-shortcuts completed (restored=\(outcome.restoredRecords.count, privacy: .public), pruned=\(outcome.prunedStaleCount, privacy: .public))")
            if outcome.restoredRecords.isEmpty {
                output("No Core-disabled macOS shortcuts found to restore.")
            } else {
                let names = outcome.restoredRecords.map(\.systemName).joined(separator: ", ")
                let count = outcome.restoredRecords.count
                let noun = count == 1 ? "shortcut" : "shortcuts"
                output("Restored \(count) macOS \(noun): \(names).")
            }
            return 0
        }

        return nil
    }
}
