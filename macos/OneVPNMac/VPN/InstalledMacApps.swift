import Foundation

/// Discovers installed macOS `.app` bundles from standard application folders
/// for user-controlled split tunneling (zero prefilled apps).
enum InstalledMacApps {
    static func discoverInstalledApps() -> [SplitAppEntry] {
        let roots: [URL] = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        ]

        var seenIDs = Set<String>()
        var results: [SplitAppEntry] = []
        let selfBundleID = Bundle.main.bundleIdentifier

        for root in roots {
            scan(directory: root, depth: 0, maxDepth: 2, selfBundleID: selfBundleID, seenIDs: &seenIDs, results: &results)
        }

        results.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return results
    }

    static func entry(for appURL: URL) -> SplitAppEntry? {
        guard appURL.pathExtension.lowercased() == "app" else { return nil }
        let bundle = Bundle(url: appURL)
        let bundleID = bundle?.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = (bundleID?.isEmpty == false) ? bundleID! : appURL.path
        let displayName = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? appURL.deletingPathExtension().lastPathComponent
        let cleanName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { return nil }
        return SplitAppEntry(
            id: id,
            name: cleanName,
            kind: .macApp,
            path: appURL.path,
            domains: []
        )
    }

    private static func scan(
        directory: URL,
        depth: Int,
        maxDepth: Int,
        selfBundleID: String?,
        seenIDs: inout Set<String>,
        results: inout [SplitAppEntry]
    ) {
        guard depth <= maxDepth,
              let items = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
              ) else {
            return
        }

        for item in items {
            if item.pathExtension.lowercased() == "app" {
                guard let entry = entry(for: item) else { continue }
                if let selfBundleID, entry.id == selfBundleID { continue }
                if seenIDs.insert(entry.id).inserted {
                    results.append(entry)
                }
            } else if depth < maxDepth {
                let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDir {
                    scan(
                        directory: item,
                        depth: depth + 1,
                        maxDepth: maxDepth,
                        selfBundleID: selfBundleID,
                        seenIDs: &seenIDs,
                        results: &results
                    )
                }
            }
        }
    }
}
