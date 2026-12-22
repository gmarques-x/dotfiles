import Foundation

public struct OpenWithCandidate: Equatable, Sendable {
    public let url: URL
    public let displayName: String
    public let bundleIdentifier: String?
    public let shortVersion: String?

    public init(
        url: URL,
        displayName: String,
        bundleIdentifier: String? = nil,
        shortVersion: String? = nil
    ) {
        self.url = FileEntry.standardize(url)
        self.displayName = displayName
        self.bundleIdentifier = bundleIdentifier
        self.shortVersion = shortVersion
    }
}

public struct OpenWithApp: Equatable, Identifiable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let displayName: String
    public let menuTitle: String
    public let isDefault: Bool

    public init(url: URL, displayName: String, menuTitle: String, isDefault: Bool) {
        self.url = FileEntry.standardize(url)
        self.displayName = displayName
        self.menuTitle = menuTitle
        self.isDefault = isDefault
    }
}

public struct OpenWithResolution: Equatable, Sendable {
    public let defaultApp: OpenWithApp?
    public let otherApps: [OpenWithApp]

    public var isEmpty: Bool {
        defaultApp == nil && otherApps.isEmpty
    }

    public init(defaultApp: OpenWithApp?, otherApps: [OpenWithApp]) {
        self.defaultApp = defaultApp
        self.otherApps = otherApps
    }
}

public enum OpenWithResolver {
    public static func cleanAppDisplayName(
        url: URL,
        bundleDisplayName: String? = nil,
        bundleName: String? = nil
    ) -> String {
        let raw = [bundleDisplayName, bundleName, url.lastPathComponent]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? url.lastPathComponent
        return stripAppExtension(raw)
    }

    public static func stripAppExtension(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasSuffix(".app"), trimmed.count > 4 {
            return String(trimmed.dropLast(4))
        }
        return trimmed
    }

    public static func resolve(
        candidatesPerFile: [[OpenWithCandidate]],
        defaultAppURLsPerFile: [URL?]
    ) -> OpenWithResolution {
        guard !candidatesPerFile.isEmpty else {
            return OpenWithResolution(defaultApp: nil, otherApps: [])
        }

        let normalizedDefaults: [URL?] = (0..<candidatesPerFile.count).map { idx in
            guard idx < defaultAppURLsPerFile.count, let url = defaultAppURLsPerFile[idx] else {
                return nil
            }
            return FileEntry.standardize(url)
        }

        var perFileMaps: [[String: OpenWithCandidate]] = []
        perFileMaps.reserveCapacity(candidatesPerFile.count)

        for (index, candidates) in candidatesPerFile.enumerated() {
            let preferredDefault = normalizedDefaults[index]
            var map: [String: OpenWithCandidate] = [:]
            for candidate in candidates {
                let key = identityKey(for: candidate)
                if let existing = map[key] {
                    if isHigherPriority(candidate, over: existing, preferredDefaultURL: preferredDefault) {
                        map[key] = candidate
                    }
                } else {
                    map[key] = candidate
                }
            }
            perFileMaps.append(map)
        }

        guard let firstMap = perFileMaps.first else {
            return OpenWithResolution(defaultApp: nil, otherApps: [])
        }

        var commonKeys = Set(firstMap.keys)
        for map in perFileMaps.dropFirst() {
            commonKeys.formIntersection(map.keys)
        }
        guard !commonKeys.isEmpty else {
            return OpenWithResolution(defaultApp: nil, otherApps: [])
        }

        // Determine if all files agree on a single default app key present in commonKeys.
        var defaultKeysPerFile: [String?] = []
        defaultKeysPerFile.reserveCapacity(perFileMaps.count)
        for (index, map) in perFileMaps.enumerated() {
            guard let defURL = normalizedDefaults[index] else {
                defaultKeysPerFile.append(nil)
                continue
            }
            let matchedKey = map.first(where: { $0.value.url.path == defURL.path })?.key
            defaultKeysPerFile.append(matchedKey)
        }

        let sharedDefaultKey: String? = {
            guard let firstKey = defaultKeysPerFile.first, let unwrapped = firstKey else {
                return nil
            }
            guard commonKeys.contains(unwrapped) else { return nil }
            return defaultKeysPerFile.allSatisfy({ $0 == unwrapped }) ? unwrapped : nil
        }()

        let sharedDefaultURL: URL? = sharedDefaultKey.flatMap { key in
            normalizedDefaults.first.flatMap { $0 } ?? firstMap[key]?.url
        }

        // Pick best representative candidate for each common key across files.
        var surviving: [(key: String, candidate: OpenWithCandidate, cleanName: String)] = []
        surviving.reserveCapacity(commonKeys.count)
        for key in commonKeys {
            var best: OpenWithCandidate?
            for map in perFileMaps {
                guard let candidate = map[key] else { continue }
                if let current = best {
                    if isHigherPriority(candidate, over: current, preferredDefaultURL: sharedDefaultURL) {
                        best = candidate
                    }
                } else {
                    best = candidate
                }
            }
            if let best {
                surviving.append((key: key, candidate: best, cleanName: stripAppExtension(best.displayName)))
            }
        }

        // Disambiguate remaining apps sharing the same cleaned display name.
        var groupsByName: [String: [(key: String, candidate: OpenWithCandidate, cleanName: String)]] = [:]
        for item in surviving {
            groupsByName[item.cleanName.lowercased(), default: []].append(item)
        }

        var menuTitlesByKey: [String: String] = [:]
        for (_, group) in groupsByName {
            if group.count == 1, let only = group.first {
                menuTitlesByKey[only.key] = only.cleanName
                continue
            }

            let versions = group.map { $0.candidate.shortVersion?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
            let allHaveVersions = versions.allSatisfy { !$0.isEmpty }
            let versionsAreUnique = Set(versions).count == group.count

            if allHaveVersions && versionsAreUnique {
                for (item, version) in zip(group, versions) {
                    menuTitlesByKey[item.key] = "\(item.cleanName) (\(version))"
                }
            } else {
                for item in group {
                    let parent = item.candidate.url.deletingLastPathComponent().lastPathComponent
                    let version = item.candidate.shortVersion?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if !version.isEmpty {
                        menuTitlesByKey[item.key] = "\(item.cleanName) (\(version) — \(parent))"
                    } else if !parent.isEmpty {
                        menuTitlesByKey[item.key] = "\(item.cleanName) (\(parent))"
                    } else {
                        menuTitlesByKey[item.key] = item.cleanName
                    }
                }
            }
        }

        var defaultApp: OpenWithApp?
        var otherApps: [OpenWithApp] = []
        otherApps.reserveCapacity(surviving.count)

        for item in surviving {
            let isDefault = (item.key == sharedDefaultKey)
            let app = OpenWithApp(
                url: item.candidate.url,
                displayName: item.cleanName,
                menuTitle: menuTitlesByKey[item.key] ?? item.cleanName,
                isDefault: isDefault
            )
            if isDefault {
                defaultApp = app
            } else {
                otherApps.append(app)
            }
        }

        otherApps.sort { lhs, rhs in
            let cmp = lhs.menuTitle.localizedStandardCompare(rhs.menuTitle)
            if cmp != .orderedSame {
                return cmp == .orderedAscending
            }
            return lhs.url.path.localizedStandardCompare(rhs.url.path) == .orderedAscending
        }

        return OpenWithResolution(defaultApp: defaultApp, otherApps: otherApps)
    }

    private static func identityKey(for candidate: OpenWithCandidate) -> String {
        if let bid = candidate.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines), !bid.isEmpty {
            let ver = candidate.shortVersion?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return "bid:\(bid.lowercased())|\(ver)"
        }
        return "path:\(candidate.url.path.lowercased())"
    }

    private static func locationRank(for url: URL, preferredDefaultURL: URL?) -> Int {
        let path = url.path
        if let preferredDefaultURL, path == preferredDefaultURL.path {
            return 0
        }
        if path.hasPrefix("/Applications/") {
            return 1
        }
        if path.hasPrefix("/System/Applications/") {
            return 2
        }
        if path.hasPrefix("/Users/"), path.contains("/Applications/") {
            return 3
        }
        if path.hasPrefix("/System/Library/CoreServices/") {
            return 4
        }
        return 5
    }

    private static func isHigherPriority(
        _ lhs: OpenWithCandidate,
        over rhs: OpenWithCandidate,
        preferredDefaultURL: URL?
    ) -> Bool {
        let lRank = locationRank(for: lhs.url, preferredDefaultURL: preferredDefaultURL)
        let rRank = locationRank(for: rhs.url, preferredDefaultURL: preferredDefaultURL)
        if lRank != rRank {
            return lRank < rRank
        }
        return lhs.url.path < rhs.url.path
    }
}
