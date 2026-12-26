// Set (or reset) the macOS system-wide default terminal handlers via LaunchServices.
//   swift default-terminal.swift /Applications/Ghostty.app          set Ghostty as default terminal
//   swift default-terminal.swift com.mitchellh.ghostty              set by bundle identifier
//   swift default-terminal.swift --check /Applications/Ghostty.app  print current handlers & exit 0 if all match
//   swift default-terminal.swift --reset                            restore Apple Terminal.app
//
// Targets the LaunchServices content types (UTIs) and URL schemes owned by Terminal.app:
//   UTIs:    public.unix-executable, com.apple.terminal.shell-script, public.shell-script, public.zsh-script
//   Schemes: ssh, telnet, x-man-page
import AppKit
import CoreServices
import Foundation
import UniformTypeIdentifiers

let terminalUTIs = [
  "public.unix-executable",
  "com.apple.terminal.shell-script",
  "public.shell-script",
  "public.zsh-script",
]

let terminalSchemes = [
  "ssh",
  "telnet",
  "x-man-page",
]

let defaultAppleTerminalBundleID = "com.apple.Terminal"
let defaultAppleTerminalPath = "/System/Applications/Utilities/Terminal.app"

func stderr(_ msg: String) {
  FileHandle.standardError.write(Data((msg + "\n").utf8))
}

func resolveApp(_ arg: String) -> (url: URL, bundleID: String)? {
  let fm = FileManager.default
  if arg.hasPrefix("/") || arg.hasSuffix(".app") {
    let url = URL(fileURLWithPath: arg).standardizedFileURL
    guard fm.fileExists(atPath: url.path),
          let bundleID = Bundle(url: url)?.bundleIdentifier,
          !bundleID.isEmpty else {
      return nil
    }
    return (url, bundleID)
  }
  if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: arg) {
    let bid = Bundle(url: url)?.bundleIdentifier ?? arg
    return (url, bid)
  }
  return nil
}

func currentUTIHandler(_ uti: String) -> String? {
  if #available(macOS 12.0, *), let type = UTType(uti),
     let url = NSWorkspace.shared.urlForApplication(toOpen: type),
     let bid = Bundle(url: url)?.bundleIdentifier {
    return bid
  }
  if let cf = LSCopyDefaultRoleHandlerForContentType(uti as CFString, .all)?.takeRetainedValue() {
    return cf as String
  }
  return nil
}

func currentSchemeHandler(_ scheme: String) -> String? {
  if let sample = URL(string: "\(scheme)://localhost"),
     let url = NSWorkspace.shared.urlForApplication(toOpen: sample),
     let bid = Bundle(url: url)?.bundleIdentifier {
    return bid
  }
  return nil
}

final class ResultBox: @unchecked Sendable {
  var ok = false
}

func setUTIHandler(_ uti: String, appURL: URL, bundleID: String) -> Bool {
  if let cur = currentUTIHandler(uti), cur.caseInsensitiveCompare(bundleID) == .orderedSame {
    return true
  }
  if #available(macOS 12.0, *), let type = UTType(uti) {
    let sem = DispatchSemaphore(value: 0)
    let box = ResultBox()
    NSWorkspace.shared.setDefaultApplication(at: appURL, toOpen: type) { err in
      box.ok = (err == nil)
      sem.signal()
    }
    _ = sem.wait(timeout: .now() + 5)
    if box.ok {
      return true
    }
  }
  let status = LSSetDefaultRoleHandlerForContentType(uti as CFString, .all, bundleID as CFString)
  return status == noErr
}

func setSchemeHandler(_ scheme: String, appURL: URL, bundleID: String) -> Bool {
  if let cur = currentSchemeHandler(scheme), cur.caseInsensitiveCompare(bundleID) == .orderedSame {
    return true
  }
  if #available(macOS 12.0, *) {
    let sem = DispatchSemaphore(value: 0)
    let box = ResultBox()
    NSWorkspace.shared.setDefaultApplication(at: appURL, toOpenURLsWithScheme: scheme) { err in
      box.ok = (err == nil)
      sem.signal()
    }
    _ = sem.wait(timeout: .now() + 5)
    if box.ok {
      return true
    }
  }
  let status = LSSetDefaultHandlerForURLScheme(scheme as CFString, bundleID as CFString)
  return status == noErr
}

var args = Array(CommandLine.arguments.dropFirst())
var checkOnly = false
var resetMode = false

if args.first == "--check" {
  checkOnly = true
  args.removeFirst()
} else if args.first == "--reset" {
  resetMode = true
  args.removeFirst()
}

let targetArg: String
if resetMode {
  targetArg = FileManager.default.fileExists(atPath: defaultAppleTerminalPath)
    ? defaultAppleTerminalPath
    : defaultAppleTerminalBundleID
} else if let first = args.first, !first.isEmpty {
  targetArg = first
} else {
  stderr("Usage: default-terminal.swift [--check|--reset] <AppPath|BundleID>")
  exit(2)
}

guard let target = resolveApp(targetArg) else {
  stderr("default-terminal.swift: application not found: \(targetArg)")
  exit(1)
}

if checkOnly {
  var allMatch = true
  for uti in terminalUTIs {
    let cur = currentUTIHandler(uti) ?? "(none)"
    let ok = cur.caseInsensitiveCompare(target.bundleID) == .orderedSame
    if !ok { allMatch = false }
    print("UTI \(uti): \(cur)")
  }
  for scheme in terminalSchemes {
    let cur = currentSchemeHandler(scheme) ?? "(none)"
    let ok = cur.caseInsensitiveCompare(target.bundleID) == .orderedSame
    if !ok { allMatch = false }
    print("URL \(scheme)://: \(cur)")
  }
  exit(allMatch ? 0 : 1)
}

var utiFailed = 0
for uti in terminalUTIs {
  if !setUTIHandler(uti, appURL: target.url, bundleID: target.bundleID) {
    stderr("default-terminal.swift: could not set handler for \(uti)")
    utiFailed += 1
  }
}

for scheme in terminalSchemes {
  if !setSchemeHandler(scheme, appURL: target.url, bundleID: target.bundleID) {
    stderr("default-terminal.swift: could not set handler for \(scheme)://")
  }
}

exit(utiFailed == 0 ? 0 : 1)
