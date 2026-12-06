import Foundation

/// A OneDrive folder on this Mac, made by the OneDrive app.
public struct OneDriveAccount: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable { case work, personal }

    public let url: URL
    /// "Contoso" for OneDrive-Contoso, "Personal" for OneDrive-Personal.
    public let label: String
    public let kind: Kind

    public var id: String { url.path }
    public var title: String {
        kind == .personal ? "OneDrive – Personal" : "OneDrive – \(label)"
    }
}

/// Finds the OneDrive folders on this Mac.
/// The current OneDrive app keeps them in ~/Library/CloudStorage/OneDrive-<name>.
/// Older versions used ~/OneDrive - <name> or ~/OneDrive.
public enum OneDriveLocator {
    public static func accounts(home: URL, fileManager: FileManager = .default) -> [OneDriveAccount] {
        var found: [OneDriveAccount] = []
        let cloud = home.appendingPathComponent("Library/CloudStorage", isDirectory: true)
        if let names = try? fileManager.contentsOfDirectory(atPath: cloud.path) {
            // OneDrive-SharedLibraries-<org> holds synced SharePoint libraries that
            // colleagues can read: never a place for a personal backup.
            for name in names.sorted() where name.hasPrefix("OneDrive") && !isSharedLibraryName(name) {
                let url = cloud.appendingPathComponent(name, isDirectory: true)
                guard isDirectory(url, fileManager) else { continue }
                found.append(account(url: url, name: name, separator: "-"))
            }
        }
        if let names = try? fileManager.contentsOfDirectory(atPath: home.path) {
            for name in names.sorted() where (name == "OneDrive" || name.hasPrefix("OneDrive - ")) && !isSharedLibraryName(name) {
                let url = home.appendingPathComponent(name, isDirectory: true)
                // The old location is often a link to the new one: list it once.
                let real = url.resolvingSymlinksInPath().standardizedFileURL.path
                guard isDirectory(url, fileManager),
                      !found.contains(where: { $0.url.resolvingSymlinksInPath().standardizedFileURL.path == real })
                else { continue }
                found.append(account(url: url, name: name, separator: " - "))
            }
        }
        // Work accounts first: that is what Kosha is mostly for.
        return found.sorted { ($0.kind == .work ? 0 : 1, $0.label) < ($1.kind == .work ? 0 : 1, $1.label) }
    }

    public enum FolderKind: Sendable, Equatable {
        /// A personal or work OneDrive folder made by the OneDrive app.
        case oneDrive
        /// A synced SharePoint library (shared with colleagues), or a folder inside one.
        case sharedLibrary
        /// Anything else: nothing would upload it.
        case notOneDrive
    }

    static func isSharedLibraryName(_ name: String) -> Bool {
        name.range(of: "SharedLibraries", options: .caseInsensitive) != nil
    }

    /// What kind of folder `path` is, judged from its path.
    public static func kind(of path: String, home: URL) -> FolderKind {
        let parts = URL(fileURLWithPath: path).standardizedFileURL.pathComponents
        if parts.contains(where: isSharedLibraryName) { return .sharedLibrary }
        let homeParts = home.standardizedFileURL.pathComponents
        guard parts.count > homeParts.count, Array(parts.prefix(homeParts.count)) == homeParts else {
            return .notOneDrive
        }
        let below = Array(parts.dropFirst(homeParts.count))
        // ~/Library/CloudStorage/OneDrive-<name>/...
        if below.count >= 3, below[0] == "Library", below[1] == "CloudStorage", below[2].hasPrefix("OneDrive") {
            return .oneDrive
        }
        // ~/OneDrive or ~/OneDrive - <name>/... (older OneDrive versions)
        if below[0] == "OneDrive" || below[0].hasPrefix("OneDrive - ") { return .oneDrive }
        return .notOneDrive
    }

    static func account(url: URL, name: String, separator: String) -> OneDriveAccount {
        var label = name
        if let range = name.range(of: separator) {
            label = String(name[range.upperBound...])
        } else if name == "OneDrive" {
            label = "Personal"
        }
        let kind: OneDriveAccount.Kind = label.lowercased() == "personal" ? .personal : .work
        return OneDriveAccount(url: url, label: label, kind: kind)
    }

    private static func isDirectory(_ url: URL, _ fm: FileManager) -> Bool {
        var dir: ObjCBool = false
        return fm.fileExists(atPath: url.path, isDirectory: &dir) && dir.boolValue
    }

    /// True when `path` is inside `root` after following links.
    public static func isInside(_ path: String, root: String) -> Bool {
        let p = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
        let r = URL(fileURLWithPath: root).resolvingSymlinksInPath().standardizedFileURL.path
        return p == r || p.hasPrefix(r.hasSuffix("/") ? r : r + "/")
    }
}
