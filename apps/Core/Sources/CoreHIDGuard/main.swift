import CoreHyperkey
import Darwin
import Foundation
import os

// CoreHIDGuard: tiny zero-permission crash-recovery helper.
// Blocks reading stdin pipe from Core.
// - Ignores SIGINT/SIGTERM and detaches into its own session/process group so signals targeting the parent
//   never kill the guard before it can restore the keyboard.
// - If parent sends "CLEAN\n" before closing pipe: exit silently.
// - If parent sends "SNAPSHOT <json>\n": update in-memory restore snapshot (e.g., hot-plugged keyboards).
// - If pipe hits EOF without "CLEAN\n" (parent crashed or SIGKILLed): restore original per-keyboard UserKeyMapping immediately.

signal(SIGINT, SIG_IGN)
signal(SIGTERM, SIG_IGN)
if setsid() < 0 {
    _ = setpgid(0, 0)
}

let logger = Logger(subsystem: "com.dotfiles.core", category: "CoreHIDGuard")

let args = CommandLine.arguments
var originalSnapshots: [DeviceKeyMappingSnapshot]
if args.count >= 2,
   let data = args[1].data(using: .utf8),
   let decoded = try? JSONDecoder().decode([DeviceKeyMappingSnapshot].self, from: data) {
    originalSnapshots = decoded
} else {
    originalSnapshots = []
}

var cleanShutdown = false
while let line = readLine(strippingNewline: true) {
    if line == "CLEAN" {
        cleanShutdown = true
        break
    } else if line.hasPrefix("SNAPSHOT ") {
        let json = String(line.dropFirst("SNAPSHOT ".count))
        if let data = json.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([DeviceKeyMappingSnapshot].self, from: data) {
            originalSnapshots = decoded
        }
    }
}

if !cleanShutdown {
    logger.warning("Parent pipe closed without CLEAN; restoring HID key mappings for \(originalSnapshots.count) keyboard(s)")
    HIDKeyMapper().restoreMappings(originalSnapshots)
}
