import Foundation

/// What one folder looks like in the menu-bar popover and on its dashboard card.
public struct FolderStatus: Sendable, Equatable, Identifiable {
    public enum State: String, Sendable {
        case upToDate, copying, waiting, needsAttention, notBackedUp, off
    }

    public var id: UUID
    public var name: String
    public var path: String
    public var state: State
    /// When this folder last finished a backup with nothing left out by mistake.
    public var lastBackup: Date?
    /// Files copied for this folder in its most recent backup.
    public var filesCopied: Int
    /// Why it needs attention, in plain words.
    public var detail: String?

    public var label: String {
        switch state {
        case .upToDate: "Up to date"
        case .copying: "Copying"
        case .waiting: "Waiting"
        case .needsAttention: "Needs attention"
        case .notBackedUp: "Not backed up yet"
        case .off: "Off"
        }
    }
}

/// The one-line summary at the top of the popover and the dashboard.
public struct OverallStatus: Sendable, Equatable {
    public enum State: String, Sendable { case upToDate, copying, attention, paused, notYet }

    public var state: State
    public var title: String
    public var detail: String
}

public enum StatusBuilder {
    /// Folder statuses from the plan, the history (newest first) and, while a
    /// backup runs, its progress.
    public static func folders(plan: BackupPlan, history: [RunReport], running: Bool,
                               progress: BackupProgress?) -> [FolderStatus] {
        plan.sources.map { source in
            var status = FolderStatus(id: source.id, name: source.displayName, path: source.path,
                                      state: .notBackedUp, lastBackup: nil, filesCopied: 0, detail: nil)
            // Most recent run that mentioned this folder.
            let reports = history.compactMap { run -> (RunReport, SourceReport)? in
                guard let s = run.sources.first(where: { $0.path == source.path }) else { return nil }
                return (run, s)
            }
            if let first = reports.first {
                let (run, latest) = first
                status.filesCopied = latest.copied
                if latest.unreadable || latest.incomplete == true || latest.failed > 0 {
                    status.state = .needsAttention
                    status.detail = latest.note
                        ?? (latest.failed == 1 ? "Kosha couldn't copy 1 file. It tries again next time."
                                               : "Kosha couldn't copy \(latest.failed) files. It tries again next time.")
                } else if run.outcome == .cancelled && latest.copied + latest.unchanged < latest.filesSeen {
                    status.state = .waiting
                    status.detail = "The last backup was stopped before this folder finished."
                } else {
                    status.state = .upToDate
                }
            }
            // Last clean backup of this folder.
            status.lastBackup = reports.first { pair in
                let s = pair.1
                return pair.0.outcome != .cancelled && !s.unreadable && s.incomplete != true && s.failed == 0
            }?.0.finished
            if status.state == .upToDate, status.lastBackup == nil { status.state = .notBackedUp }

            if !source.enabled {
                status.state = .off
                status.detail = nil
            } else if running, let progress {
                let current = progress.sourceName == source.backupName || progress.sourceName == source.displayName
                if current, progress.phase != .finishing { status.state = .copying; status.detail = nil }
            }
            return status
        }
    }

    /// The headline for the popover and dashboard.
    public static func overall(plan: BackupPlan, folders: [FolderStatus], history: [RunReport],
                               running: Bool, progress: BackupProgress?, now: Date = Date()) -> OverallStatus {
        if running {
            let p = progress ?? BackupProgress()
            let detail: String
            switch p.phase {
            case .scanning: detail = "Looking for changed files…"
            case .copying where p.filesToCopy > 0: detail = "Copied \(p.filesCopied) of \(p.filesToCopy) changed files"
            case .cleaning: detail = "Tidying the backup…"
            default: detail = "Getting ready…"
            }
            return OverallStatus(state: .copying, title: "Backing up", detail: detail)
        }
        if plan.isPaused(at: now), let until = plan.pausedUntil {
            // "Until I resume" is stored as the far future.
            let detail = BackupPlan.isUntilResumed(until, now: now) ? "Scheduled backups are paused until you resume them."
                : "Scheduled backups resume \(Self.when(until, now: now))."
            return OverallStatus(state: .paused, title: "Backups paused", detail: detail)
        }
        guard let last = history.first else {
            return OverallStatus(state: .notYet, title: "Not backed up yet", detail: "Click Back Up Now to make the first copy.")
        }
        let lastGood = history.first { $0.outcome == .success || $0.outcome == .partial }
        let lastText = lastGood.map { "Last backup: \(Self.when($0.finished, now: now))" } ?? "No finished backup yet"
        if last.outcome == .failed {
            return OverallStatus(state: .attention, title: "Kosha couldn't finish the last backup",
                                 detail: last.message ?? lastText)
        }
        let enabled = folders.filter { $0.state != .off }
        let attention = enabled.filter { $0.state == .needsAttention || $0.state == .waiting }
        if !attention.isEmpty {
            let names = attention.map(\.name)
            let title = names.count == 1 ? "\(names[0]) needs attention" : "\(names.count) folders need attention"
            return OverallStatus(state: .attention, title: title, detail: lastText)
        }
        if enabled.contains(where: { $0.state == .notBackedUp }) {
            return OverallStatus(state: .attention, title: "Some folders aren't backed up yet", detail: lastText)
        }
        return OverallStatus(state: .upToDate, title: "Everything’s up to date", detail: lastText)
    }

    /// "Today at 9:00 AM", "Yesterday at 6:00 PM", "Friday at 6:00 PM", "28 Jan at 6:00 PM".
    public static func when(_ date: Date, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        let time = DateFormatter()
        time.locale = locale
        time.dateStyle = .none
        time.timeStyle = .short
        let t = time.string(from: date)
        if calendar.isDate(date, inSameDayAs: now) { return "Today at \(t)" }
        if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: y) { return "Yesterday at \(t)" }
        if let tm = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tm) { return "Tomorrow at \(t)" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 99
        let d = DateFormatter()
        d.locale = locale
        d.setLocalizedDateFormatFromTemplate(days > 0 && days < 7 ? "EEEE" : "d MMM")
        return "\(d.string(from: date)) at \(t)"
    }
}
