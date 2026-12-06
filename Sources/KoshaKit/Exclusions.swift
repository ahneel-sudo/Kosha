import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Name patterns to leave out of the backup: "*.tmp", ".DS_Store", "node_modules".
/// Shell-style wildcards (* ? [abc]) matched against one file or folder name.
/// A matching folder is skipped with everything inside it.
public struct Exclusions: Sendable {
    public let patterns: [String]
    public let skipHidden: Bool

    public init(patterns: [String], skipHidden: Bool) {
        self.patterns = patterns
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        self.skipHidden = skipHidden
    }

    public func excludes(name: String) -> Bool {
        if skipHidden, name.hasPrefix(".") { return true }
        for pattern in patterns where Self.matches(pattern: pattern, name: name) {
            return true
        }
        return false
    }

    static func matches(pattern: String, name: String) -> Bool {
        // Case-insensitive like the Mac's file system.
        fnmatch(pattern.lowercased(), name.lowercased(), 0) == 0
    }
}
