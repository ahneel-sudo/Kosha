import Foundation

/// One Mac folder that Kosha backs up.
public struct SourceFolder: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    /// Absolute path on this Mac, like /Users/yourname/Documents.
    public var path: String
    /// The folder name inside the backup, like "Documents". Unique within a plan.
    public var backupName: String
    public var enabled: Bool

    public init(id: UUID = UUID(), path: String, backupName: String, enabled: Bool = true) {
        self.id = id
        self.path = path
        self.backupName = backupName
        self.enabled = enabled
    }

    public var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
    public var displayName: String { url.lastPathComponent }
}

/// What happens to a backed-up file after it is deleted on the Mac.
public enum DeletionPolicy: String, Codable, Sendable, CaseIterable {
    /// Leave it in OneDrive. Safest: the backup only grows.
    case keep
    /// Remove it from the backup too. OneDrive keeps it in its recycle bin.
    case mirror
}

/// Everything Kosha needs to run a backup. Saved as JSON.
public struct BackupPlan: Codable, Sendable, Equatable {
    public var sources: [SourceFolder]
    /// The OneDrive folder on this Mac, like ~/Library/CloudStorage/OneDrive-YourOrg.
    public var oneDriveRoot: String?
    /// The top folder inside OneDrive.
    public var backupFolderName: String
    /// One folder per Mac under the top folder, so two Macs never mix files.
    public var computerName: String
    public var deletionPolicy: DeletionPolicy
    /// Name patterns to leave out, like ".DS_Store" or "*.tmp". Matched against
    /// the file or folder name, not the path.
    public var excludes: [String]
    public var skipHiddenFiles: Bool
    public var schedule: Schedule
    /// Scheduled backups wait while the Mac runs on battery. Back Up Now always runs.
    public var onlyOnPowerAdapter: Bool
    /// After OneDrive has uploaded a backed-up file, ask it to remove the local copy.
    public var freeUpSpaceAfterUpload: Bool
    /// A random ID for this Kosha install. Written into the backup folder as an
    /// owner marker, so two Macs with the same name never share (and mirror-delete) one folder.
    public var installID: UUID
    /// Scheduled backups wait until this time. `.distantFuture` means "until I resume".
    /// Back Up Now still works while paused.
    public var pausedUntil: Date?
    /// The first-run setup was finished (or skipped by someone who already backs up).
    public var setupComplete: Bool
    /// When the schedule was last set. Until the first backup, the schedule
    /// counts from here, so it runs at its time without a Back Up Now first.
    public var scheduleSince: Date?

    public static let defaultExcludes = [
        ".DS_Store", ".localized", "Icon\r", "._*", "*.tmp", "~$*", ".Trash", ".Trashes",
        "*.icloud", ".TemporaryItems", ".Spotlight-V100", ".fseventsd", "*.crdownload", "*.download", "*.part",
        // The Photos library is a live database, often the biggest thing on the Mac.
        // Copied file by file while Photos is open it can come back damaged; iCloud
        // Photos or Time Machine back it up properly. Remove this line to include it.
        "*.photoslibrary",
    ]

    /// The five folders Kosha starts with.
    public static let defaultFolderNames = ["Desktop", "Documents", "Pictures", "Movies", "Music", "Downloads"]

    /// "Mac Backup" → "Mac Backup 2026-12-05 18.30". OneDrive doesn't allow ":"
    /// in names, so the time uses a dot. The date is fixed when it is added: later
    /// backups keep copying into the same folder.
    public static func datedName(_ base: String, at date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm"
        let trimmed = removingDate(base).trimmingCharacters(in: .whitespaces)
        return (trimmed.isEmpty ? "Mac Backup" : trimmed) + " " + f.string(from: date)
    }

    /// "Mac Backup 2026-12-05 18.30" → "Mac Backup".
    public static func removingDate(_ name: String) -> String {
        name.replacingOccurrences(of: #" \d{4}-\d{2}-\d{2} \d{2}\.\d{2}$"#, with: "", options: .regularExpression)
    }

    /// True when the name ends with a date and time added by `datedName`.
    public static func hasDate(_ name: String) -> Bool { removingDate(name) != name }

    public init(sources: [SourceFolder], oneDriveRoot: String?, backupFolderName: String = "Mac Backup",
                computerName: String, deletionPolicy: DeletionPolicy = .keep,
                excludes: [String] = BackupPlan.defaultExcludes, skipHiddenFiles: Bool = false,
                schedule: Schedule = Schedule(), onlyOnPowerAdapter: Bool = false,
                freeUpSpaceAfterUpload: Bool = false, installID: UUID = UUID(),
                pausedUntil: Date? = nil, setupComplete: Bool = false) {
        self.sources = sources
        self.oneDriveRoot = oneDriveRoot
        self.backupFolderName = backupFolderName
        self.computerName = computerName
        self.deletionPolicy = deletionPolicy
        self.excludes = excludes
        self.skipHiddenFiles = skipHiddenFiles
        self.schedule = schedule
        self.onlyOnPowerAdapter = onlyOnPowerAdapter
        self.freeUpSpaceAfterUpload = freeUpSpaceAfterUpload
        self.installID = installID
        self.pausedUntil = pausedUntil
        self.setupComplete = setupComplete
        self.scheduleSince = nil
    }

    /// Where the schedule counts from: the later of the last full backup and
    /// the moment the schedule was set. nil when neither exists yet.
    /// A date in the future (the Mac's clock was wrong, or a file was edited)
    /// is ignored, so it can't hold scheduled backups back until that date.
    public func scheduleBase(lastBackup: Date?, now: Date = Date()) -> Date? {
        switch (Self.usable(lastBackup, now: now), Self.usable(scheduleSince, now: now)) {
        case let (a?, b?): return max(a, b)
        case let (a?, nil): return a
        case let (nil, b?): return b
        default: return nil
        }
    }

    /// Scheduled backups may run once setup is finished, or once anything has
    /// been backed up (setup skipped, or settings reset after a damaged file).
    public func schedulingAllowed(hasBackups: Bool) -> Bool {
        setupComplete || hasBackups
    }

    /// Gives a plan past setup a point to count the schedule from when it has
    /// none: a plan from 1.0 that never finished a backup, or a first backup that
    /// failed after setup was skipped. Without it such a plan is never scheduled.
    /// Returns true when it changed the plan.
    public mutating func startScheduleClockIfNeeded(lastBackup: Date?, hasBackups: Bool, now: Date = Date()) -> Bool {
        guard Self.usable(scheduleSince, now: now) == nil, Self.usable(lastBackup, now: now) == nil,
              schedulingAllowed(hasBackups: hasBackups) else { return false }
        scheduleSince = now
        return true
    }

    /// True while scheduled backups are paused at `now`. A timed pause can't
    /// reach more than two days ahead (the longest is "until tomorrow"); one that
    /// does came from a wrong clock or an edited file and doesn't count.
    public func isPaused(at now: Date = Date()) -> Bool {
        guard let pausedUntil, pausedUntil > now else { return false }
        return Self.isUntilResumed(pausedUntil, now: now) || pausedUntil <= now.addingTimeInterval(Self.longestTimedPause)
    }

    /// "Until I resume" is stored as the far future.
    public static func isUntilResumed(_ date: Date, now: Date = Date()) -> Bool {
        date > now.addingTimeInterval(50 * 365 * 86_400)
    }

    public static let longestTimedPause: TimeInterval = 2 * 86_400

    /// Clears dates that lie in the future after the clock was put right:
    /// a schedule start later than now starts counting now, and an impossible
    /// timed pause ends. Returns true when it changed the plan.
    public mutating func repairClock(now: Date = Date()) -> Bool {
        var changed = false
        if let since = scheduleSince, Self.usable(since, now: now) == nil {
            scheduleSince = now
            changed = true
        }
        if let until = pausedUntil, until > now.addingTimeInterval(Self.longestTimedPause),
           !Self.isUntilResumed(until, now: now) {
            pausedUntil = nil
            changed = true
        }
        return changed
    }

    /// `date` unless it lies more than five minutes in the future.
    static func usable(_ date: Date?, now: Date) -> Date? {
        guard let date, date <= now.addingTimeInterval(300) else { return nil }
        return date
    }

    /// The settings that shape a backup, in plain words, for the top of each log.
    public func settingsSummary() -> [String] {
        let on = sources.filter(\.enabled).map(\.backupName)
        let off = sources.filter { !$0.enabled }.map(\.backupName)
        var lines = ["Folders:        " + (on.isEmpty ? "none" : on.joined(separator: ", "))
                     + (off.isEmpty ? "" : " (off: " + off.joined(separator: ", ") + ")")]
        lines.append("OneDrive:       " + (oneDriveRoot ?? "not chosen"))
        lines.append("Backup folder:  " + (backupRoot?.path ?? "not chosen"))
        lines.append("Deleted files:  " + (deletionPolicy == .mirror ? "removed from the backup too" : "kept in the backup"))
        lines.append("Schedule:       " + schedule.summary() + (onlyOnPowerAdapter ? ", not on battery" : ""))
        lines.append("Hidden files:   " + (skipHiddenFiles ? "skipped" : "backed up"))
        lines.append("Free up space:  " + (freeUpSpaceAfterUpload ? "on" : "off"))
        return lines
    }

    /// Desktop, Documents, Pictures, Movies, Music, Downloads in `home`, and the first OneDrive folder found.
    public static func defaults(home: URL, computerName: String, oneDriveRoot: String?) -> BackupPlan {
        let sources = defaultFolderNames.map {
            SourceFolder(path: home.appendingPathComponent($0, isDirectory: true).path, backupName: $0)
        }
        return BackupPlan(sources: sources, oneDriveRoot: oneDriveRoot,
                          computerName: OneDriveRules.safeName(computerName, fallback: "My Mac"))
    }

    /// The folder names as used on disk: made safe for OneDrive, with a
    /// fallback while a name field is empty, so files never land one level too high.
    public var effectiveBackupFolderName: String { OneDriveRules.safeName(backupFolderName, fallback: "Mac Backup") }
    public var effectiveComputerName: String { OneDriveRules.safeName(computerName, fallback: "My Mac") }

    /// <OneDrive>/<backupFolderName>/<computerName>, or nil before a OneDrive folder is chosen.
    public var backupRoot: URL? {
        guard let oneDriveRoot, !oneDriveRoot.isEmpty else { return nil }
        return URL(fileURLWithPath: oneDriveRoot, isDirectory: true)
            .appendingPathComponent(effectiveBackupFolderName, isDirectory: true)
            .appendingPathComponent(effectiveComputerName, isDirectory: true)
    }

    public func destination(for source: SourceFolder) -> URL? {
        backupRoot?.appendingPathComponent(source.backupName, isDirectory: true)
    }

    /// A backup name for a new folder that no other source uses: "Projects", "Projects 2", ...
    public func uniqueBackupName(for folderName: String) -> String {
        let base = OneDriveRules.safeName(folderName, fallback: "Folder")
        let taken = Set(sources.map { $0.backupName.lowercased() })
        if !taken.contains(base.lowercased()) { return base }
        var n = 2
        while taken.contains("\(base) \(n)".lowercased()) { n += 1 }
        return "\(base) \(n)"
    }

    /// Adds a folder unless it is already in the plan. Returns false when it was there.
    @discardableResult
    public mutating func addSource(path: String) -> Bool {
        let clean = URL(fileURLWithPath: path).standardizedFileURL.path
        guard !sources.contains(where: { URL(fileURLWithPath: $0.path).standardizedFileURL.path == clean }) else {
            return false
        }
        let name = URL(fileURLWithPath: clean).lastPathComponent
        sources.append(SourceFolder(path: clean, backupName: uniqueBackupName(for: name)))
        return true
    }

    // Older saved plans may lack newer keys: fill in defaults instead of failing.
    enum CodingKeys: String, CodingKey {
        case sources, oneDriveRoot, backupFolderName, computerName, deletionPolicy, excludes
        case skipHiddenFiles, schedule, onlyOnPowerAdapter, freeUpSpaceAfterUpload, installID
        case pausedUntil, setupComplete, scheduleSince
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sources = try c.decodeIfPresent([SourceFolder].self, forKey: .sources) ?? []
        oneDriveRoot = try c.decodeIfPresent(String.self, forKey: .oneDriveRoot)
        backupFolderName = try c.decodeIfPresent(String.self, forKey: .backupFolderName) ?? "Mac Backup"
        computerName = try c.decodeIfPresent(String.self, forKey: .computerName) ?? "My Mac"
        deletionPolicy = try c.decodeIfPresent(DeletionPolicy.self, forKey: .deletionPolicy) ?? .keep
        excludes = try c.decodeIfPresent([String].self, forKey: .excludes) ?? BackupPlan.defaultExcludes
        skipHiddenFiles = try c.decodeIfPresent(Bool.self, forKey: .skipHiddenFiles) ?? false
        schedule = try c.decodeIfPresent(Schedule.self, forKey: .schedule) ?? Schedule()
        onlyOnPowerAdapter = try c.decodeIfPresent(Bool.self, forKey: .onlyOnPowerAdapter) ?? false
        freeUpSpaceAfterUpload = try c.decodeIfPresent(Bool.self, forKey: .freeUpSpaceAfterUpload) ?? false
        installID = try c.decodeIfPresent(UUID.self, forKey: .installID) ?? UUID()
        pausedUntil = try c.decodeIfPresent(Date.self, forKey: .pausedUntil)
        // Plans saved before the setup screen existed belong to people who already set Kosha up.
        setupComplete = try c.decodeIfPresent(Bool.self, forKey: .setupComplete) ?? true
        scheduleSince = try c.decodeIfPresent(Date.self, forKey: .scheduleSince)
    }
}
