import Foundation

struct DiscoveredApp: Identifiable, Hashable, Sendable {
    var bundleIdentifier: String
    var name: String
    var path: String
    var executableName: String?

    var id: String { bundleIdentifier + "|" + path }
}

enum AppDiscovery {
    /// Scans common application folders. This is intentionally conservative: it reads
    /// Info.plist metadata only and never inspects app contents or user data.
    static func scan() -> [DiscoveredApp] {
        let fileManager = FileManager.default
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let roots = [
            "/Applications",
            "/Applications/Utilities",
            "/System/Applications",
            "/System/Applications/Utilities",
            home + "/Applications"
        ]

        var apps: [DiscoveredApp] = []
        var seenBundleIDs = Set<String>()

        for root in roots {
            let rootURL = URL(fileURLWithPath: root, isDirectory: true)
            guard let enumerator = fileManager.enumerator(
                at: rootURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }

            for case let url as URL in enumerator {
                guard url.pathExtension == "app" else { continue }
                enumerator.skipDescendants()
                guard let app = inspect(url: url) else { continue }
                guard seenBundleIDs.insert(app.bundleIdentifier).inserted else { continue }
                apps.append(app)
            }
        }

        return apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func inspect(url: URL) -> DiscoveredApp? {
        guard let bundle = Bundle(url: url), let bundleIdentifier = bundle.bundleIdentifier, !bundleIdentifier.isEmpty else {
            return nil
        }
        let displayName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        return DiscoveredApp(
            bundleIdentifier: bundleIdentifier,
            name: displayName,
            path: url.path,
            executableName: bundle.executableURL?.lastPathComponent
        )
    }
}
