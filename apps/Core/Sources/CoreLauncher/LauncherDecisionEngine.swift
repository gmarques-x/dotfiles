import CoreConfig
import Foundation

public struct RunningAppState: Equatable, Sendable {
    public let pid: Int32
    public let bundleIdentifier: String
    public let isActive: Bool
    public let isHidden: Bool

    public init(pid: Int32, bundleIdentifier: String, isActive: Bool, isHidden: Bool) {
        self.pid = pid
        self.bundleIdentifier = bundleIdentifier
        self.isActive = isActive
        self.isHidden = isHidden
    }
}

public enum LauncherAction: Equatable, Sendable {
    case launch(appPath: String, bundleIdentifier: String)
    case activate(pid: Int32)
    case hide(pid: Int32)
}

public enum LauncherDecisionEngine {
    public static func decide(binding: LauncherBinding, runningApp: RunningAppState?) -> LauncherAction {
        guard let runningApp else {
            return .launch(appPath: binding.appPath, bundleIdentifier: binding.bundleIdentifier)
        }
        if runningApp.isActive && !runningApp.isHidden && binding.toggleHide {
            return .hide(pid: runningApp.pid)
        }
        return .activate(pid: runningApp.pid)
    }
}
