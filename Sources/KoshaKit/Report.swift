import Foundation

/// A file Kosha could not back up, or chose to skip, and why.
public struct Issue: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable { case skipped, failed }
    public var kind: Kind
    public var path: String
    public var reason: String

    public init(kind: Kind, path: String, reason: String) {
        self.kind = kind
        self.path = path
        self.reason = reason
    }
}

/// What happened to one source folder in one run.
public struct SourceReport: Codable, Sendable, Hashable {
    public var name: String
    public var path: String
    public var filesSeen = 0
    public var copied = 0
    public var unchanged = 0
    public var skipped = 0
    public var failed = 0
    public var deleted = 0
    public var bytesCopied: Int64 = 0
    /// The folder could not be read at all (macOS privacy settings, a missing disk).
    public var unreadable = false
    /// Some items inside could not be read. The rest was backed up; mirror
    /// deletion skips the folder. Optional so older history still loads.
    public var incomplete: Bool?
    public var note: String?

    public init(name: String, path: String) {
        self.name = name
        self.path = path
    }
}

public enum Outcome: String, Codable, Sendable {
    /// Every file is in the OneDrive folder.
    case success
    /// The backup ran, but some files failed or a folder could not be read.
    case partial
    /// Nothing was backed up (no OneDrive folder, nothing readable).
    case failed
    case cancelled

    public var title: String {
        switch self {
        case .success: "Backed up"
        case .partial: "Backed up with problems"
        case .failed: "Backup failed"
        case .cancelled: "Stopped"
        }
    }
}

/// One finished run. Kept in History.
public struct RunReport: Codable, Sendable, Identifiable, Hashable {
    public var id = UUID()
    public var started: Date
    public var finished: Date
    public var outcome: Outcome
    public var sources: [SourceReport]
    /// The first `RunReport.issueLimit` issues. `issueCount` has the full number.
    public var issues: [Issue]
    public var issueCount: Int
    /// A problem with the whole run, like "Choose a OneDrive folder first".
    public var message: String?
    /// Set when another Mac's Kosha owns the backup folder: that Mac's name.
    public var otherOwner: String?
    /// Backup files removed by mirror deletion (first `issueLimit`); the count is in `deleted`.
    public var removed: [String]?
    /// The settings in effect for this run (BackupPlan.settingsSummary). nil in older history.
    public var settings: [String]?

    public static let issueLimit = 500

    public init(started: Date, finished: Date, outcome: Outcome, sources: [SourceReport],
                issues: [Issue], issueCount: Int, message: String?,
                otherOwner: String? = nil, removed: [String]? = nil) {
        self.started = started
        self.finished = finished
        self.outcome = outcome
        self.sources = sources
        self.issues = issues
        self.issueCount = issueCount
        self.message = message
        self.otherOwner = otherOwner
        self.removed = removed
    }

    public var copied: Int { sources.reduce(0) { $0 + $1.copied } }
    public var unchanged: Int { sources.reduce(0) { $0 + $1.unchanged } }
    public var skipped: Int { sources.reduce(0) { $0 + $1.skipped } }
    public var failed: Int { sources.reduce(0) { $0 + $1.failed } }
    public var deleted: Int { sources.reduce(0) { $0 + $1.deleted } }
    public var bytesCopied: Int64 { sources.reduce(0) { $0 + $1.bytesCopied } }
    public var duration: TimeInterval { finished.timeIntervalSince(started) }

    /// A plain-text log of the run, written next to History.
    public func logText() -> String {
        let iso = ISO8601DateFormatter()
        var lines = [
            "Kosha backup log",
            "Started:  \(iso.string(from: started))",
            "Finished: \(iso.string(from: finished))",
            "Outcome:  \(outcome.title)",
        ]
        if let message { lines.append("Note:     \(message)") }
        if let settings, !settings.isEmpty {
            lines.append("")
            lines.append("Settings for this backup:")
            lines.append(contentsOf: settings.map { "  " + $0 })
        }
        lines.append("")
        for s in sources {
            lines.append("\(s.name)  (\(s.path))")
            lines.append("  seen \(s.filesSeen), copied \(s.copied), unchanged \(s.unchanged), skipped \(s.skipped), failed \(s.failed), removed \(s.deleted), bytes copied \(s.bytesCopied)")
            if s.unreadable { lines.append("  could not be read") }
            if s.incomplete == true { lines.append("  some items could not be read") }
            if let note = s.note { lines.append("  \(note)") }
        }
        if let removed, !removed.isEmpty {
            lines.append("")
            lines.append("Removed from the backup because they were deleted on this Mac (\(deleted) total, first \(removed.count) listed):")
            for path in removed { lines.append("  \(path)") }
        }
        if !issues.isEmpty {
            lines.append("")
            lines.append("Issues (\(issueCount) total, first \(issues.count) listed):")
            for i in issues { lines.append("  [\(i.kind.rawValue)] \(i.path): \(i.reason)") }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// Live progress, sent a few times a second while a backup runs.
public struct BackupProgress: Sendable, Equatable {
    public enum Phase: String, Sendable { case preparing, scanning, copying, cleaning, finishing }

    public var phase: Phase = .preparing
    public var sourceName = ""
    public var currentItem = ""
    /// Files looked at so far, across all folders.
    public var filesScanned = 0
    /// New or changed files found, and their total size.
    public var filesToCopy = 0
    public var bytesToCopy: Int64 = 0
    public var filesCopied = 0
    public var bytesCopied: Int64 = 0

    public init() {}

    /// 0...1 during copying, nil while the total is still unknown.
    public var fraction: Double? {
        guard phase == .copying || phase == .cleaning || phase == .finishing else { return nil }
        if bytesToCopy > 0 { return min(1, Double(bytesCopied) / Double(bytesToCopy)) }
        if filesToCopy > 0 { return min(1, Double(filesCopied) / Double(filesToCopy)) }
        return 1
    }
}
