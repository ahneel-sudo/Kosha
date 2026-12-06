import Foundation

/// Set from the app's Stop button, read by the engine between files.
public final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    public init() {}

    public var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return value
    }

    public func cancel() {
        lock.lock(); value = true; lock.unlock()
    }
}

/// Copies new and changed files from the Mac folders into the OneDrive folder.
/// The OneDrive app then uploads them.
///
/// How a run goes:
/// 1. Scan every folder. A file whose backup copy has the same size and
///    modification date is unchanged and left alone.
/// 2. Copy each new or changed file to a staging folder, then move it into
///    place in one step, so OneDrive never sees (or uploads) a half-written file.
///    On APFS the staging copy is a clone: it takes no extra disk space until
///    one side changes.
/// 3. With the mirror setting, remove backup files whose original is gone,
///    unless the folder could not be read completely or the number looks wrong.
public struct BackupEngine: Sendable {
    public let plan: BackupPlan
    /// A folder on the same disk as OneDrive, for staging copies.
    public let stagingDirectory: URL
    /// Mirror deletion stops when it would remove more than this share of a
    /// folder's backup (and more than `deletionGuardMinimum` files).
    public var deletionGuardShare = 0.5
    public var deletionGuardMinimum = 100

    public init(plan: BackupPlan, stagingDirectory: URL) {
        self.plan = plan
        self.stagingDirectory = stagingDirectory
    }

    struct WorkItem {
        let source: URL
        let destination: URL
        let relativePath: String
        let size: Int64
        let modified: Date
        let sourceIndex: Int
    }

    struct ScannedSource {
        var report: SourceReport
        var work: [WorkItem] = []
        /// Every relative file path seen on the Mac, for mirror deletion.
        var seen: Set<String> = []
        var destination: URL?
        var active = true
    }

    /// Runs one backup. Call it off the main thread.
    public func run(progress: @Sendable (BackupProgress) -> Void, cancel: CancelFlag) -> RunReport {
        let started = Date()
        var state = BackupProgress()
        let throttle = Throttle()
        var issues = IssueLog()

        func send(_ force: Bool = false) {
            if force || throttle.ready() { progress(state) }
        }
        func finish(_ outcome: Outcome, _ sources: [SourceReport], message: String?) -> RunReport {
            state.phase = .finishing
            send(true)
            var report = RunReport(started: started, finished: Date(), outcome: outcome, sources: sources,
                                   issues: issues.items, issueCount: issues.count, message: message)
            report.settings = plan.settingsSummary()
            return report
        }

        send(true)
        let fm = FileManager.default

        // Preflight: a OneDrive folder that exists.
        guard let oneDrive = plan.oneDriveRoot, !oneDrive.isEmpty, let backupRoot = plan.backupRoot else {
            return finish(.failed, [], message: "Choose your OneDrive folder in Kosha first.")
        }
        if URL(fileURLWithPath: oneDrive).pathComponents.contains(where: OneDriveLocator.isSharedLibraryName) {
            return finish(.failed, [], message: "\(oneDrive) is a shared SharePoint library that colleagues can open. Choose your own OneDrive folder in Kosha.")
        }
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: oneDrive, isDirectory: &isDir), isDir.boolValue else {
            return finish(.failed, [], message: "The OneDrive folder \(oneDrive) is missing. Open the OneDrive app and sign in, then try again.")
        }
        do {
            try fm.createDirectory(at: backupRoot, withIntermediateDirectories: true)
            try? fm.removeItem(at: stagingDirectory) // leftovers from a run that was cut short
            try fm.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        } catch {
            return finish(.failed, [], message: "Could not create the backup folder: \(error.localizedDescription)")
        }
        switch OwnerMarker.check(backupRoot: backupRoot, installID: plan.installID, computerName: plan.effectiveComputerName) {
        case .ours:
            break
        case .other(let name):
            var report = finish(.failed, [], message: "Another Mac (\(name)) backs up to \(plan.effectiveBackupFolderName)/\(plan.effectiveComputerName). Give this Mac's folder a different name under Folders, or take the folder over if it was this Mac before a reinstall.")
            report.otherOwner = name
            return report
        case .unreadable(let why):
            return finish(.failed, [], message: "Could not read or write Kosha's marker in the backup folder: \(why)")
        }

        let exclusions = Exclusions(patterns: plan.excludes, skipHidden: plan.skipHiddenFiles)
        let enabled = plan.sources.filter(\.enabled)
        guard !enabled.isEmpty else {
            return finish(.failed, [], message: "No folders are switched on for backup.")
        }

        // 1. Scan.
        state.phase = .scanning
        var scanned: [ScannedSource] = []
        for (index, source) in enabled.enumerated() {
            if cancel.isCancelled { break }
            state.sourceName = source.displayName
            send(true)
            var s = ScannedSource(report: SourceReport(name: source.backupName, path: source.path),
                                  destination: plan.destination(for: source))
            scan(source, index: index, oneDrive: oneDrive, exclusions: exclusions,
                 into: &s, state: &state, issues: &issues,
                 emit: { snapshot in if throttle.ready() { progress(snapshot) } }, cancel: cancel)
            scanned.append(s)
        }
        if cancel.isCancelled { return finish(.cancelled, scanned.map(\.report), message: nil) }

        // Room check. A copy to another disk needs its full size. On the same APFS
        // disk the copy starts as a clone that shares the original's storage, so
        // only the reserve matters there.
        let oneDriveURL = URL(fileURLWithPath: oneDrive)
        var needed: Int64 = 0
        for (i, s) in scanned.enumerated() where !s.work.isEmpty && !Self.clones(from: enabled[i].url, to: oneDriveURL) {
            needed += s.work.reduce(0) { $0 + $1.size }
        }
        let available = (try? oneDriveURL.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
        let hasWork = scanned.contains { !$0.work.isEmpty }
        if let problem = SpaceCheck.problem(needed: needed, available: available, hasWork: hasWork) {
            try? fm.removeItem(at: stagingDirectory)
            return finish(.failed, scanned.map(\.report), message: problem)
        }

        // 2. Copy.
        state.phase = .copying
        send(true)
        var createdDirectories: Set<String> = []
        var oneDriveGone = false
        for i in scanned.indices {
            state.sourceName = scanned[i].report.name
            for item in scanned[i].work {
                if cancel.isCancelled { break }
                state.currentItem = item.relativePath
                send()
                do {
                    try copy(item, oneDrive: oneDrive, createdDirectories: &createdDirectories)
                    scanned[i].report.copied += 1
                    scanned[i].report.bytesCopied += item.size
                } catch is OneDriveGone {
                    oneDriveGone = true
                    break
                } catch {
                    scanned[i].report.failed += 1
                    issues.add(.failed, item.source.path, Self.describe(error))
                }
                state.filesCopied += 1
                state.bytesCopied += item.size
            }
            if cancel.isCancelled || oneDriveGone { break }
        }
        if oneDriveGone {
            try? fm.removeItem(at: stagingDirectory)
            return finish(.failed, scanned.map(\.report),
                          message: "The OneDrive folder disappeared during the backup (signed out of OneDrive?). Kosha stopped rather than write outside it. Sign in again, then back up.")
        }
        if cancel.isCancelled { return finish(.cancelled, scanned.map(\.report), message: nil) }

        // 3. Mirror deletions.
        var removed: [String] = []
        if plan.deletionPolicy == .mirror {
            state.phase = .cleaning
            state.currentItem = ""
            send(true)
            for i in scanned.indices where scanned[i].active {
                if cancel.isCancelled { break }
                state.sourceName = scanned[i].report.name
                send(true)
                mirrorDeletions(&scanned[i], backupRoot: backupRoot, issues: &issues, removed: &removed, cancel: cancel)
            }
        }
        try? fm.removeItem(at: stagingDirectory)

        let reports = scanned.map(\.report)
        if cancel.isCancelled { return finish(.cancelled, reports, message: nil) }
        let readable = scanned.filter { $0.active && !$0.report.unreadable }
        let outcome: Outcome
        if readable.isEmpty && scanned.contains(where: \.report.unreadable) {
            outcome = .failed
        } else if reports.contains(where: { $0.failed > 0 || $0.unreadable || $0.incomplete == true }) {
            outcome = .partial
        } else {
            outcome = .success
        }
        var report = finish(outcome, reports, message: nil)
        if !removed.isEmpty { report.removed = removed }
        return report
    }

    // MARK: Scan

    private func scan(_ source: SourceFolder, index: Int, oneDrive: String, exclusions: Exclusions,
                      into s: inout ScannedSource, state: inout BackupProgress, issues: inout IssueLog,
                      emit: (BackupProgress) -> Void, cancel: CancelFlag) {
        let fm = FileManager.default
        guard let destination = s.destination else { s.active = false; return }

        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: source.path, isDirectory: &isDir), isDir.boolValue else {
            s.report.unreadable = true
            s.report.note = "The folder is missing."
            s.active = false
            return
        }
        // Desktop and Documents may already sync through OneDrive's own folder backup.
        if OneDriveLocator.isInside(source.path, root: oneDrive) {
            s.report.note = "Already inside OneDrive, so OneDrive syncs it itself."
            s.active = false
            return
        }
        // A folder that holds the OneDrive folder would back up the backup.
        if OneDriveLocator.isInside(oneDrive, root: source.path) {
            s.report.note = "This folder contains the OneDrive folder. Pick a folder inside it instead."
            s.report.unreadable = true
            s.active = false
            return
        }
        // The backup folder for this source must be a real folder inside the
        // backup root, never a link that would send copies (or deletions) elsewhere.
        if let root = plan.backupRoot, !Self.isSafeDestination(destination, backupRoot: root) {
            s.report.unreadable = true
            s.report.note = "Its backup folder in OneDrive is a link to somewhere else. Kosha skipped it; remove the link in OneDrive."
            s.active = false
            return
        }
        let base = source.url.resolvingSymlinksInPath()
        do {
            _ = try fm.contentsOfDirectory(atPath: base.path)
        } catch {
            s.report.unreadable = true
            s.report.note = "macOS did not let Kosha read this folder. Allow it in System Settings > Privacy & Security > Files and Folders."
            s.active = false
            return
        }

        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey,
                                      .fileSizeKey, .contentModificationDateKey]
        let errors = ErrorBox()
        guard let walker = fm.enumerator(at: base, includingPropertiesForKeys: keys, options: [],
                                         errorHandler: { url, error in
                                             errors.add(url.path, error)
                                             return true
                                         }) else {
            s.report.unreadable = true
            s.active = false
            return
        }

        while let url = walker.nextObject() as? URL {
            if cancel.isCancelled { return }
            let name = url.lastPathComponent
            let values: URLResourceValues
            do {
                values = try url.resourceValues(forKeys: Set(keys))
            } catch {
                // Count it as unreadable: the folder's mirror deletion is then
                // skipped, so this file's backup copy is never removed by mistake.
                errors.add(url.path, error)
                continue
            }
            let rel = Self.relativePath(of: url, under: base)

            if exclusions.excludes(name: name) {
                if values.isDirectory == true { walker.skipDescendants() }
                continue
            }
            if values.isSymbolicLink == true {
                s.report.skipped += 1
                issues.add(.skipped, url.path, "shortcut (symbolic link); OneDrive does not sync links")
                continue
            }
            if values.isDirectory == true {
                // An app is reinstalled, not restored from files, and its
                // internal links would not survive OneDrive anyway.
                if url.pathExtension.lowercased() == "app" {
                    walker.skipDescendants()
                    s.report.skipped += 1
                    issues.add(.skipped, url.path, "app bundle; reinstall apps instead of backing them up")
                    continue
                }
                if let problem = OneDriveRules.problem(withName: name) {
                    walker.skipDescendants()
                    s.report.skipped += 1
                    issues.add(.skipped, url.path, "folder skipped: " + problem)
                }
                continue
            }
            guard values.isRegularFile == true else { continue }

            let size = Int64(values.fileSize ?? 0)
            let modified = values.contentModificationDate ?? .distantPast
            s.report.filesSeen += 1
            s.seen.insert(Self.matchKey(rel))
            state.filesScanned += 1
            state.currentItem = rel
            emit(state)

            let pathInOneDrive = [plan.effectiveBackupFolderName, plan.effectiveComputerName, source.backupName, rel]
                .joined(separator: "/")
            if let problem = OneDriveRules.problem(pathInOneDrive: pathInOneDrive, size: size) {
                s.report.skipped += 1
                issues.add(.skipped, url.path, problem)
                continue
            }
            let target = destination.appendingPathComponent(rel)
            if Self.isUnchanged(target: target, size: size, modified: modified) {
                s.report.unchanged += 1
                continue
            }
            s.work.append(WorkItem(source: url, destination: target, relativePath: rel,
                                   size: size, modified: modified, sourceIndex: index))
            state.filesToCopy += 1
            state.bytesToCopy += size
        }
        if !errors.items.isEmpty {
            // Part of the folder could not be read: back up the rest, but never mirror-delete here.
            s.report.incomplete = true
            s.report.note = "\(errors.items.count) item(s) could not be read."
            for (path, error) in errors.items.prefix(50) { issues.add(.failed, path, Self.describe(error)) }
            s.report.failed += errors.items.count
        }
    }

    /// The backup copy matches when size and modification date agree (to 2 s,
    /// for file systems that round). Only metadata is read, so an online-only
    /// copy in OneDrive is not downloaded.
    static func isUnchanged(target: URL, size: Int64, modified: Date) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: target.path),
              (attrs[.type] as? FileAttributeType) == .typeRegular,
              let targetSize = (attrs[.size] as? NSNumber)?.int64Value,
              let targetDate = attrs[.modificationDate] as? Date
        else { return false }
        return targetSize == size && abs(targetDate.timeIntervalSince(modified)) < 2
    }

    /// How two relative paths are compared for mirror deletion. The Mac's disk
    /// ignores case, so "Report.pdf" and "report.pdf" are one file and must
    /// match here too. (Swift strings already treat the two Unicode forms of
    /// é or ṣ as equal; normalizing first keeps lowercasing consistent.)
    public static func matchKey(_ rel: String) -> String {
        rel.precomposedStringWithCanonicalMapping.lowercased()
    }

    static func relativePath(of url: URL, under base: URL) -> String {
        let p = url.standardizedFileURL.path
        for root in [base.standardizedFileURL.path, base.resolvingSymlinksInPath().standardizedFileURL.path] {
            let prefix = root.hasSuffix("/") ? root : root + "/"
            if p.hasPrefix(prefix) { return String(p.dropFirst(prefix.count)) }
        }
        let rp = url.resolvingSymlinksInPath().standardizedFileURL.path
        let rb = base.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        if rp.hasPrefix(rb) { return String(rp.dropFirst(rb.count)) }
        return url.lastPathComponent
    }

    // MARK: Copy

    private func copy(_ item: WorkItem, oneDrive: String, createdDirectories: inout Set<String>) throws {
        let fm = FileManager.default
        let parent = item.destination.deletingLastPathComponent()
        if !createdDirectories.contains(parent.path) {
            // Creating folders with intermediates would rebuild a vanished
            // OneDrive folder as a plain local one that nothing uploads.
            guard fm.fileExists(atPath: oneDrive) else { throw OneDriveGone() }
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            createdDirectories.insert(parent.path)
        }
        // The UUID alone (plus the extension), so a long original name never
        // pushes the staged name past macOS's 255-byte limit.
        let ext = item.source.pathExtension
        let stagedName = UUID().uuidString + (ext.isEmpty || ext.utf8.count > 32 ? "" : "." + ext)
        let staged = stagingDirectory.appendingPathComponent(stagedName)
        defer { try? fm.removeItem(at: staged) }
        // A file saved while it is being copied gives a mix of old and new.
        // Compare its size and date before and after; copy once more if it
        // moved, and leave the previous backup in place if it moves again.
        var before = Self.stamp(item.source)
        try fm.copyItem(at: item.source, to: staged)
        var after = Self.stamp(item.source)
        if before != after {
            try? fm.removeItem(at: staged)
            before = after
            try fm.copyItem(at: item.source, to: staged)
            after = Self.stamp(item.source)
            if before != after { throw ChangedWhileCopying() }
        }
        // The date the copy really has, so the next backup compares like with like.
        try? fm.setAttributes([.modificationDate: after?.modified ?? item.modified], ofItemAtPath: staged.path)
        if fm.fileExists(atPath: item.destination.path) {
            try Self.replace(item.destination, with: staged)
        } else {
            try fm.moveItem(at: staged, to: item.destination)
        }
    }

    /// Puts `staged` where `destination` is. replaceItemAt keeps the item's
    /// identity, so OneDrive records a new version instead of a delete and a
    /// new file. Where it fails (some synced folders refuse the swap), remove
    /// the old copy and move the new one in: the copy in staging is complete,
    /// so the gap is one rename long.
    public static func replace(_ destination: URL, with staged: URL) throws {
        let fm = FileManager.default
        do {
            _ = try fm.replaceItemAt(destination, withItemAt: staged)
        } catch {
            guard fm.fileExists(atPath: staged.path) else { throw error }
            try fm.removeItem(at: destination)
            try fm.moveItem(at: staged, to: destination)
        }
    }

    // MARK: Mirror

    private func mirrorDeletions(_ s: inout ScannedSource, backupRoot: URL, issues: inout IssueLog,
                                 removed: inout [String], cancel: CancelFlag) {
        let fm = FileManager.default
        guard s.active, !s.report.unreadable, s.report.incomplete != true, let destination = s.destination,
              fm.fileExists(atPath: destination.path),
              Self.isSafeDestination(destination, backupRoot: backupRoot) else { return }

        let errors = ErrorBox()
        guard let walker = fm.enumerator(at: destination, includingPropertiesForKeys: [.isRegularFileKey],
                                         options: [], errorHandler: { url, error in
                                             errors.add(url.path, error)
                                             return true
                                         }) else { return }
        var backupFiles = 0
        var orphans: [URL] = []
        while let url = walker.nextObject() as? URL {
            if cancel.isCancelled { return }
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            backupFiles += 1
            let rel = Self.relativePath(of: url, under: destination)
            if !s.seen.contains(Self.matchKey(rel)) { orphans.append(url) }
        }
        if !errors.items.isEmpty {
            s.report.note = "Removing deleted files was skipped: the backup folder could not be listed completely."
            return
        }
        if orphans.count > deletionGuardMinimum, Double(orphans.count) > Double(backupFiles) * deletionGuardShare {
            s.report.note = "Removing deleted files was skipped: \(orphans.count) of \(backupFiles) backed-up files would go, which looks wrong. Check the folder, then remove them in OneDrive yourself if that is right."
            return
        }
        var parents: Set<String> = []
        for url in orphans {
            if cancel.isCancelled { return }
            do {
                try fm.removeItem(at: url)
                s.report.deleted += 1
                if removed.count < RunReport.issueLimit { removed.append(url.path) }
                parents.insert(url.deletingLastPathComponent().path)
            } catch {
                issues.add(.failed, url.path, "could not remove from backup: " + Self.describe(error))
            }
        }
        // Remove folders that became empty, deepest first, never the folder itself.
        for dir in parents.sorted(by: { $0.count > $1.count }) {
            var current = URL(fileURLWithPath: dir)
            while current.path.count > destination.path.count,
                  let items = try? fm.contentsOfDirectory(atPath: current.path),
                  items.allSatisfy({ $0 == ".DS_Store" }) {
                try? fm.removeItem(at: current)
                current.deleteLastPathComponent()
            }
        }
    }

    // MARK: Helpers

    /// True when `destination` is not a link and, links followed, still sits inside `backupRoot`.
    static func isSafeDestination(_ destination: URL, backupRoot: URL) -> Bool {
        let fm = FileManager.default
        // Check every level from the backup root down for links.
        var current = destination.standardizedFileURL
        let rootPath = backupRoot.standardizedFileURL.path
        while current.path.count >= rootPath.count {
            if let type = (try? fm.attributesOfItem(atPath: current.path))?[.type] as? FileAttributeType,
               type == .typeSymbolicLink {
                return false
            }
            if current.path == rootPath { break }
            current.deleteLastPathComponent()
        }
        // No level is a link, so comparing the plain paths is enough (and avoids
        // resolving a folder that does not exist yet).
        let path = destination.standardizedFileURL.path
        return path == rootPath || path.hasPrefix(rootPath + "/")
    }

    /// Size and date of a file, read fresh (URL resource values are cached).
    public struct Stamp: Equatable, Sendable {
        public let size: Int64
        public let modified: Date
    }

    public static func stamp(_ url: URL) -> Stamp? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (a[.size] as? NSNumber)?.int64Value,
              let modified = a[.modificationDate] as? Date else { return nil }
        return Stamp(size: size, modified: modified)
    }

    /// True when a copy from `source` into `destination` can be an APFS clone:
    /// both on one volume that supports cloning.
    static func clones(from source: URL, to destination: URL) -> Bool {
        let keys: Set<URLResourceKey> = [.volumeIdentifierKey, .volumeSupportsFileCloningKey]
        guard let a = try? source.resourceValues(forKeys: keys),
              let b = try? destination.resourceValues(forKeys: keys),
              let va = a.volumeIdentifier as? NSObject, let vb = b.volumeIdentifier as? NSObject else { return false }
        return va.isEqual(vb) && b.volumeSupportsFileCloning == true
    }

    static func describe(_ error: Error) -> String {
        if error is ChangedWhileCopying {
            return "it kept changing while Kosha copied it; the last good copy is kept and it is copied again next time"
        }
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain {
            switch ns.code {
            case NSFileReadNoPermissionError, NSFileWriteNoPermissionError:
                return "permission denied"
            case NSFileWriteOutOfSpaceError:
                return "the disk is full"
            case NSFileReadNoSuchFileError, NSFileNoSuchFileError:
                return "the file disappeared while backing up"
            default: break
            }
        }
        return ns.localizedDescription
    }
}

/// Collects enumerator errors. The error handler is a closure, so it needs a box.
final class ErrorBox: @unchecked Sendable {
    private(set) var items: [(String, Error)] = []
    func add(_ path: String, _ error: Error) { items.append((path, error)) }
}

/// Lets progress through about seven times a second.
final class Throttle {
    private var last = Date.distantPast
    func ready() -> Bool {
        let now = Date()
        guard now.timeIntervalSince(last) >= 0.15 else { return false }
        last = now
        return true
    }
}

struct IssueLog {
    private(set) var items: [Issue] = []
    private(set) var count = 0

    mutating func add(_ kind: Issue.Kind, _ path: String, _ reason: String) {
        count += 1
        if items.count < RunReport.issueLimit { items.append(Issue(kind: kind, path: path, reason: reason)) }
    }
}

/// Thrown by `copy` when the OneDrive folder is gone mid-run.
struct OneDriveGone: Error {}
struct ChangedWhileCopying: Error {}

/// Whether the disk has room for a backup.
public enum SpaceCheck {
    /// Left free on top of copies from another disk, so the Mac keeps working.
    public static let reserve: Int64 = 2 * 1024 * 1024 * 1024
    /// Same-disk copies are clones and take almost no space; below this the
    /// disk is too full to copy anything safely.
    public static let cloneFloor: Int64 = 512 * 1024 * 1024

    /// nil when there is room, nothing to copy, or the free space is unknown;
    /// otherwise the message for the person. `needed` counts copies from
    /// another disk only.
    public static func problem(needed: Int64, available: Int64?, hasWork: Bool) -> String? {
        guard hasWork, let available else { return nil }
        let f = ByteCountFormatter()
        f.countStyle = .file
        let free = f.string(fromByteCount: max(available, 0))
        if needed <= 0 {
            guard available < cloneFloor else { return nil }
            return "Your Mac has only \(free) free, so Kosha didn't start the backup. Free up some space, then try again."
        }
        guard needed + reserve > available else { return nil }
        return "Not enough space on this Mac: the backup needs about \(f.string(fromByteCount: needed)) and \(free) is free. Free up some space, or back up fewer folders, then try again."
    }
}

/// `.kosha-owner` in <OneDrive>/<backup folder>/<this Mac>: which Kosha install
/// backs up there. A second Mac with the same folder name is stopped instead of
/// overwriting (and with mirror on, deleting) the first Mac's files.
public enum OwnerMarker {
    public static let fileName = ".kosha-owner"

    public enum Result: Equatable {
        case ours
        case other(computerName: String)
        case unreadable(String)
    }

    struct Content: Codable {
        var installID: UUID
        var computerName: String
        var claimed: Date
    }

    /// Reads the marker, writing it when there is none yet.
    public static func check(backupRoot: URL, installID: UUID, computerName: String) -> Result {
        let url = backupRoot.appendingPathComponent(fileName)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if FileManager.default.fileExists(atPath: url.path) {
            do {
                let data = try Data(contentsOf: url) // tiny; downloads if OneDrive made it online-only
                let content = try decoder.decode(Content.self, from: data)
                return content.installID == installID ? .ours : .other(computerName: content.computerName)
            } catch {
                // A damaged marker: claim the folder only if nothing else is in it yet.
                let others = (try? FileManager.default.contentsOfDirectory(atPath: backupRoot.path))?
                    .filter { $0 != fileName && $0 != ".DS_Store" } ?? []
                if !others.isEmpty { return .unreadable("the marker file is damaged (\(error.localizedDescription))") }
            }
        }
        do {
            try claim(backupRoot: backupRoot, installID: installID, computerName: computerName)
            return .ours
        } catch {
            return .unreadable(error.localizedDescription)
        }
    }

    /// Makes this install the owner. Used on first run, and by "Take Over" after a reinstall.
    public static func claim(backupRoot: URL, installID: UUID, computerName: String) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: backupRoot, withIntermediateDirectories: true)
        let data = try encoder.encode(Content(installID: installID, computerName: computerName, claimed: Date()))
        try data.write(to: backupRoot.appendingPathComponent(fileName), options: .atomic)
    }
}
