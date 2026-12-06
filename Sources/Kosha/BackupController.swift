import AppKit
import Combine
import KoshaKit

/// The app's single source of truth: the plan, the running backup, history,
/// and the schedule. Views observe it; the engine runs off the main thread.
final class BackupController: ObservableObject {
    static let shared = BackupController()

    enum Trigger: String, Sendable { case manual, scheduled }

    @Published var plan: BackupPlan {
        didSet {
            guard plan != oldValue else { return }
            // A changed schedule counts from now: a time already passed today waits for its next turn.
            if plan.schedule != oldValue.schedule { plan.scheduleSince = Date() }
            for change in Self.changes(from: oldValue, to: plan) {
                if change.hasPrefix("Backup folder:") { noteBackupFolderChange(from: oldValue) } else { store.recordChange(change) }
            }
            savePlan()
        }
    }
    @Published private(set) var isRunning = false
    @Published private(set) var progress = BackupProgress()
    @Published private(set) var history: [RunReport] = []
    @Published private(set) var accounts: [OneDriveAccount] = []
    @Published private(set) var oneDriveRunning = true
    @Published private(set) var isFreeingSpace = false
    @Published private(set) var isRestoring = false
    @Published var notice: String?
    @Published var page: Page = .dashboard
    @Published var settingsTab: SettingsTab = .general
    /// Bytes per second over the last few seconds of copying.
    @Published private(set) var speed: Double = 0
    /// Folder sizes for the setup screen, by path. nil while counting or unreadable.
    @Published private(set) var folderSizes: [String: Int64] = [:]
    @Published private(set) var sizingFolders: Set<String> = []

    let store: KoshaStore
    private var cancelFlag: CancelFlag?
    /// What started the backup that is running now.
    private var runningTrigger: Trigger?
    private var timer: Timer?
    private var runStarted: Date?
    private var speedSamples: [(Date, Int64)] = []
    private var lastSpaceSweep: Date?
    private var activity: NSObjectProtocol?

    var lastReport: RunReport? { history.first }
    /// The last run that got files across (for the schedule and the status line).
    var lastGoodRun: RunReport? { history.first { $0.outcome == .success || $0.outcome == .partial } }

    private init() {
        store = KoshaStore(paths: .standard())
        let home = FileManager.default.homeDirectoryForCurrentUser
        let found = OneDriveLocator.accounts(home: home)
        let defaults = BackupPlan.defaults(home: home, computerName: MacSystem.computerName,
                                           oneDriveRoot: found.first(where: { $0.kind == .work })?.url.path ?? found.first?.url.path)
        var startupNotice: String?
        switch store.readPlan() {
        case .loaded(let saved):
            plan = saved
        case .missing:
            plan = defaults
        case .damaged(let movedTo):
            plan = defaults
            startupNotice = "Kosha's settings file could not be read, so it started with the standard settings. "
                + (movedTo.map { "The old file was kept as \($0.path)." } ?? "")
                + " Check Folders and Settings."
        }
        accounts = found
        history = store.loadHistory()
        notice = startupNotice
        let lastGood = history.first { $0.outcome == .success || $0.outcome == .partial }?.finished
        _ = plan.repairClock()
        _ = plan.startScheduleClockIfNeeded(lastBackup: lastGood, hasBackups: !history.isEmpty)
        savePlan()
    }

    // MARK: Lifecycle

    /// Starts the minute timer that runs scheduled backups. Called once at launch.
    func startScheduler() {
        refreshEnvironment()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            MainActor.assumeIsolated { BackupController.shared.tick() }
        }
        timer?.tolerance = 10
        _ = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
                                                          object: nil, queue: .main) { _ in
            // Give Wi-Fi and OneDrive a moment after waking.
            DispatchQueue.main.asyncAfter(deadline: .now() + 90) {
                MainActor.assumeIsolated { BackupController.shared.tick() }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    /// Re-reads the OneDrive folders and whether the OneDrive app runs.
    /// Assigns only on a change, so open windows (and an open menu) are not redrawn every minute.
    func refreshEnvironment() {
        let found = OneDriveLocator.accounts(home: FileManager.default.homeDirectoryForCurrentUser)
        if found != accounts { accounts = found }
        let running = MacSystem.oneDriveIsRunning
        if running != oneDriveRunning { oneDriveRunning = running }
    }

    /// Runs a due backup, and the hourly free-up-space sweep when it is on.
    func tick() {
        refreshEnvironment()
        guard !isRunning, !isFreeingSpace else { return }
        // After a failed or stopped run, wait an hour before trying again,
        // so a missing OneDrive folder does not retry every minute.
        let backingOff = lastReport.map {
            ($0.outcome == .failed || $0.outcome == .cancelled) && Date().timeIntervalSince($0.finished) < 3600
        } ?? false
        // Paused: scheduled backups wait (Back Up Now still works). An expired pause clears itself.
        if let until = plan.pausedUntil, until <= Date() { plan.pausedUntil = nil }
        // Assign only on a change, so the plan is not re-published every minute.
        var clocked = plan
        let repaired = clocked.repairClock()
        if clocked.startScheduleClockIfNeeded(lastBackup: lastGoodRun?.finished, hasBackups: !history.isEmpty) || repaired {
            plan = clocked
        }
        let base = plan.scheduleBase(lastBackup: lastGoodRun?.finished)
        if !backingOff, !plan.isPaused(), !needsSetup, let base, hasWork,
           plan.schedule.isDue(lastRun: base, now: Date()) {
            if plan.onlyOnPowerAdapter && !MacSystem.onPowerAdapter { return }
            start(.scheduled)
            return
        }
        if plan.freeUpSpaceAfterUpload, Date().timeIntervalSince(lastSpaceSweep ?? .distantPast) > 3600 {
            freeUpSpace(quiet: true)
        }
    }

    var nextScheduledRun: Date? {
        guard let base = plan.scheduleBase(lastBackup: lastGoodRun?.finished),
              let next = plan.schedule.nextRun(after: base) else { return nil }
        return max(next, Date())
    }

    /// The backup folder name changes with every key typed; log it once typing stops.
    private var backupFolderChangeFrom: String?
    private var backupFolderChangeTask: Task<Void, Never>?

    private func noteBackupFolderChange(from old: BackupPlan) {
        if backupFolderChangeFrom == nil { backupFolderChangeFrom = old.backupRoot?.path ?? "none" }
        backupFolderChangeTask?.cancel()
        backupFolderChangeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, !Task.isCancelled, let from = self.backupFolderChangeFrom else { return }
            let to = self.plan.backupRoot?.path ?? "none"
            if from != to { self.store.recordChange("Backup folder: \(from) → \(to)") }
            self.backupFolderChangeFrom = nil
        }
    }

    /// Plain-words lines for changes.log: the settings that decide what is
    /// backed up, where, and what is removed.
    static func changes(from old: BackupPlan, to new: BackupPlan) -> [String] {
        var out: [String] = []
        if old.deletionPolicy != new.deletionPolicy {
            out.append(new.deletionPolicy == .mirror ? "Deleted files: now removed from the backup too"
                                                      : "Deleted files: now kept in the backup")
        }
        if old.oneDriveRoot != new.oneDriveRoot {
            out.append("OneDrive folder: \(old.oneDriveRoot ?? "none") → \(new.oneDriveRoot ?? "none")")
        }
        if old.backupRoot != new.backupRoot {
            out.append("Backup folder: \(old.backupRoot?.path ?? "none") → \(new.backupRoot?.path ?? "none")")
        }
        let before = Set(old.sources.map(\.path)), after = Set(new.sources.map(\.path))
        for path in after.subtracting(before).sorted() { out.append("Folder added: \(path)") }
        for path in before.subtracting(after).sorted() { out.append("Folder removed: \(path)") }
        for s in new.sources {
            if let was = old.sources.first(where: { $0.path == s.path }), was.enabled != s.enabled {
                out.append("Folder \(s.enabled ? "switched on" : "switched off"): \(s.path)")
            }
        }
        return out
    }

    /// A OneDrive folder and at least one folder switched on: something to back up.
    var hasWork: Bool { plan.oneDriveRoot != nil && plan.sources.contains(where: \.enabled) }

    // MARK: Status for the popover, dashboard and menu-bar icon

    var folderStatuses: [FolderStatus] {
        StatusBuilder.folders(plan: plan, history: history, running: isRunning, progress: isRunning ? progress : nil)
    }

    var overallStatus: OverallStatus {
        StatusBuilder.overall(plan: plan, folders: folderStatuses, history: history,
                              running: isRunning, progress: isRunning ? progress : nil)
    }

    /// "Today at 6:00 PM", "Paused", or nil for no schedule.
    var nextBackupText: String? {
        if plan.schedule.kind == .manual { return nil }
        if plan.isPaused() { return "Paused" }
        if !hasWork { return "Waiting for folders and a OneDrive folder" }
        guard let next = nextScheduledRun else { return nil }
        return next.timeIntervalSinceNow < 90 ? "Starting soon" : StatusBuilder.when(next)
    }

    /// First launch: no setup finished and nothing backed up yet.
    /// While true, scheduled backups wait.
    var needsSetup: Bool { !plan.schedulingAllowed(hasBackups: !history.isEmpty) }

    // MARK: Pause

    enum PauseLength { case hour, untilTomorrow, untilResumed }

    func pause(_ length: PauseLength) {
        let now = Date()
        switch length {
        case .hour: plan.pausedUntil = now.addingTimeInterval(3600)
        case .untilTomorrow:
            let cal = Calendar.current
            let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) ?? now.addingTimeInterval(86400)
            plan.pausedUntil = cal.date(bySettingHour: 8, minute: 0, second: 0, of: tomorrow) ?? tomorrow
        case .untilResumed: plan.pausedUntil = .distantFuture
        }
        // Pause is about the schedule: a backup started with Back Up Now keeps going.
        if isRunning, runningTrigger == .scheduled { stop() }
    }

    func resume() {
        plan.pausedUntil = nil
        tick()
    }

    // MARK: First-run setup

    /// Counts the size of each folder for the setup screen, one at a time.
    func measureFolders() {
        for source in plan.sources where folderSizes[source.path] == nil && !sizingFolders.contains(source.path) {
            sizingFolders.insert(source.path)
            let url = source.url
            let path = source.path
            let exclusions = Exclusions(patterns: plan.excludes, skipHidden: plan.skipHiddenFiles)
            Task.detached(priority: .utility) {
                let bytes = FolderSize.bytes(of: url, cancel: CancelFlag(), exclusions: exclusions)
                await MainActor.run {
                    BackupController.shared.sizingFolders.remove(path)
                    if let bytes { BackupController.shared.folderSizes[path] = bytes }
                }
            }
        }
    }

    /// Ends setup and makes the first copy.
    func finishSetup(startBackup: Bool) {
        // A dated folder name gets the moment the backup really starts.
        if BackupPlan.hasDate(plan.backupFolderName) {
            plan.backupFolderName = BackupPlan.datedName(plan.backupFolderName)
        }
        if plan.backupFolderName != plan.effectiveBackupFolderName {
            plan.backupFolderName = plan.effectiveBackupFolderName
        }
        plan.setupComplete = true
        plan.scheduleSince = Date()
        if startBackup { start(.manual) }
    }

    // MARK: Backup

    func start(_ trigger: Trigger = .manual) {
        guard !isRunning else { return }
        notice = nil
        if trigger == .manual { refreshEnvironment() }
        let flag = CancelFlag()
        cancelFlag = flag
        isRunning = true
        progress = BackupProgress()
        speed = 0
        speedSamples = []
        runStarted = Date()
        runningTrigger = trigger

        let engine = BackupEngine(plan: plan, stagingDirectory: store.paths.staging)
        // Keep the Mac awake (the screen may sleep) while the backup runs.
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                         reason: "Backing up to OneDrive")
        Task.detached(priority: .utility) {
            let report = engine.run(progress: { p in
                Task { @MainActor in BackupController.shared.update(p) }
            }, cancel: flag)
            await MainActor.run { BackupController.shared.finish(report, trigger: trigger) }
        }
    }

    func stop() {
        cancelFlag?.cancel()
    }

    private func update(_ p: BackupProgress) {
        guard isRunning else { return }
        progress = p
        let now = Date()
        speedSamples.append((now, p.bytesCopied))
        speedSamples.removeAll { now.timeIntervalSince($0.0) > 5 }
        if let first = speedSamples.first, now.timeIntervalSince(first.0) > 0.5 {
            speed = Double(p.bytesCopied - first.1) / now.timeIntervalSince(first.0)
        }
    }

    private func finish(_ report: RunReport, trigger: Trigger) {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        isRunning = false
        runningTrigger = nil
        cancelFlag = nil
        let previous = history.first
        history.insert(report, at: 0)
        if history.count > KoshaStore.historyLimit { history.removeLast(history.count - KoshaStore.historyLimit) }
        do {
            try store.save(history: history)
            try store.writeLog(report)
        } catch {
            notice = "Could not save the backup history: \(error.localizedDescription)"
        }
        refreshEnvironment()
        if report.outcome == .failed { notice = report.message }

        let summary: String
        let title: String
        let files = { (n: Int) in n == 1 ? "1 changed file" : "\(n.formatted()) changed files" }
        switch report.outcome {
        case .success:
            title = "Your folders are up to date."
            summary = report.copied == 0 ? "Nothing had changed since the last backup."
                : "Copied \(files(report.copied)). OneDrive will upload these files."
        case .partial:
            title = "Some files need attention"
            summary = "Copied \(files(report.copied)). Kosha couldn't copy \(report.failed == 1 ? "1 file" : "\(report.failed.formatted()) files"). It tries again next time."
        case .failed:
            title = "Kosha couldn't finish the backup"
            summary = report.message ?? "Open Kosha to see why, then try again."
        case .cancelled:
            title = "Backup stopped"
            summary = "Files already copied stay in OneDrive. The next backup picks up the rest."
        }
        // Quiet when a scheduled run had nothing to do.
        // Quiet, too, when a scheduled run failed the same way within the day
        // (a full disk would otherwise notify every hour). The dashboard still shows it.
        let repeatFailure = trigger == .scheduled && report.outcome == .failed
            && previous?.outcome == .failed && previous?.message == report.message
            && report.finished.timeIntervalSince(previous?.finished ?? .distantPast) < 86_400
        if !repeatFailure, !(trigger != .manual && report.outcome == .success && report.copied == 0) {
            MacSystem.notify(title: title, body: summary)
        }
        if report.outcome != .failed && report.outcome != .cancelled && plan.freeUpSpaceAfterUpload {
            lastSpaceSweep = nil // sweep on the next tick, after OneDrive had a minute to upload
        }
    }

    // MARK: Free up space

    func freeUpSpace(quiet: Bool = false) {
        guard !isFreeingSpace, !isRunning, let root = plan.backupRoot,
              FileManager.default.fileExists(atPath: root.path) else { return }
        isFreeingSpace = true
        lastSpaceSweep = Date()
        let flag = CancelFlag()
        Task.detached(priority: .background) {
            let result = SpaceSaver.freeUpSpace(in: root, cancel: flag)
            await MainActor.run { BackupController.shared.finishFreeingSpace(result, quiet: quiet) }
        }
    }

    private func finishFreeingSpace(_ r: SpaceSaver.Result, quiet: Bool) {
        isFreeingSpace = false
        if quiet && r.freed == 0 { return }
        var parts: [String] = []
        if r.freed > 0 { parts.append("Freed \(Format.bytes(r.bytesFreed)) from \(r.freed.formatted()) files.") }
        if r.waitingForUpload > 0 { parts.append("\(r.waitingForUpload.formatted()) files are still uploading and stay on this Mac for now.") }
        if r.notManaged > 0 && r.freed == 0 {
            parts.append("OneDrive did not let Kosha free space here. In Finder, right-click the backup folder and choose Free Up Space.")
        }
        if r.failed > 0 { parts.append("\(r.failed.formatted()) files could not be freed.") }
        if parts.isEmpty { parts.append("Nothing to free: the backup is already online-only.") }
        notice = parts.joined(separator: " ")
    }

    // MARK: Plan edits

    func addFolders(_ urls: [URL]) {
        var skipped: [String] = []
        for url in urls {
            if let root = plan.oneDriveRoot, OneDriveLocator.isInside(url.path, root: root) {
                skipped.append("\(url.lastPathComponent) is inside OneDrive already")
                continue
            }
            if let root = plan.oneDriveRoot, OneDriveLocator.isInside(root, root: url.path) {
                skipped.append("\(url.lastPathComponent) holds the OneDrive folder")
                continue
            }
            if !plan.addSource(path: url.path) { skipped.append("\(url.lastPathComponent) is already in the list") }
        }
        notice = skipped.isEmpty ? nil : "Not added: " + skipped.joined(separator: "; ") + "."
    }

    func remove(_ source: SourceFolder) {
        plan.sources.removeAll { $0.id == source.id }
    }

    /// Uses `path` as the OneDrive folder after checking it is one: shared
    /// SharePoint libraries are refused, other folders need a yes.
    func chooseOneDrive(_ path: String) {
        switch OneDriveLocator.kind(of: path, home: FileManager.default.homeDirectoryForCurrentUser) {
        case .oneDrive:
            plan.oneDriveRoot = path
            notice = nil
        case .sharedLibrary:
            notice = "\(URL(fileURLWithPath: path).lastPathComponent) is a shared SharePoint library that colleagues can open. Pick your own OneDrive folder (OneDrive – <your organisation>)."
        case .notOneDrive:
            let alert = NSAlert()
            alert.messageText = "This is not a OneDrive folder"
            alert.informativeText = "\(path) is not inside the folders the OneDrive app syncs, so nothing copied there will be uploaded. Use it anyway?"
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Use Anyway")
            if alert.runModal() == .alertSecondButtonReturn {
                plan.oneDriveRoot = path
                notice = "Backups go to \(path), which OneDrive does not upload."
            }
        }
    }

    /// After a reinstall the backup folder still names the old install as its
    /// owner. This makes this install the owner, then backs up.
    func takeOverBackupFolder() {
        guard let root = plan.backupRoot else { return }
        do {
            try OwnerMarker.claim(backupRoot: root, installID: plan.installID, computerName: plan.effectiveComputerName)
            store.recordChange("Took over the backup folder \(root.path) from \(lastReport?.otherOwner ?? "another Mac")")
            notice = nil
            start()
        } catch {
            notice = "Could not take over the folder: \(error.localizedDescription)"
        }
    }

    func restoreDefaultFolders() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        for name in BackupPlan.defaultFolderNames {
            plan.addSource(path: home.appendingPathComponent(name).path)
        }
    }

    // MARK: Panels

    func chooseFoldersToAdd() {
        let panel = NSOpenPanel()
        panel.title = "Add Folders to Back Up"
        panel.prompt = "Add"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        NSApp.activate()
        if panel.runModal() == .OK { addFolders(panel.urls) }
    }

    func chooseOneDriveFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose Your OneDrive Folder"
        panel.message = "Pick the folder the OneDrive app syncs, usually in Library > CloudStorage."
        panel.prompt = "Use This Folder"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/CloudStorage", isDirectory: true)
        NSApp.activate()
        if panel.runModal() == .OK, let url = panel.url { chooseOneDrive(url.path) }
    }

    // MARK: Restore

    /// Copies files or folders out of the backup into ~/Kosha Restore/<date>,
    /// or a folder the person picks. Never writes over a file: a name that is
    /// taken gets " 2". Online-only files download as they copy.
    func chooseFilesToRestore() {
        guard let root = plan.backupRoot, !isRestoring else { return }
        let panel = NSOpenPanel()
        panel.title = "Restore From Your OneDrive Backup"
        panel.message = "Pick files or folders. Next you choose where they go; your current files are never overwritten."
        panel.prompt = "Restore"
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.directoryURL = FileManager.default.fileExists(atPath: root.path) ? root : root.deletingLastPathComponent()
        NSApp.activate()
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        let items = panel.urls

        let alert = NSAlert()
        alert.messageText = "Where should the restored files go?"
        alert.informativeText = "Kosha never overwrites a file. If a name is already taken, the restored copy gets a number, like \"Report 2.pdf\"."
        alert.addButton(withTitle: "Kosha Restore Folder")
        alert.addButton(withTitle: "Choose Folder…")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            restore(items)
        case .alertSecondButtonReturn:
            let place = NSOpenPanel()
            place.title = "Restore To"
            place.message = "Pick the folder for the restored files."
            place.prompt = "Restore Here"
            place.canChooseDirectories = true
            place.canChooseFiles = false
            place.canCreateDirectories = true
            place.directoryURL = items[0].deletingLastPathComponent()
            guard place.runModal() == .OK, let folder = place.url else { return }
            // Inside the backup the restored files would be backed up again as Kosha's own.
            if OneDriveLocator.isInside(folder.path, root: root.path) {
                notice = "Pick a folder outside Kosha's backup in OneDrive, so restored files stay separate."
                return
            }
            restore(items, to: folder)
        default:
            return
        }
    }

    func restore(_ items: [URL], to folder: URL? = nil) {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let target = folder ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Kosha Restore", isDirectory: true)
            .appendingPathComponent(f.string(from: Date()), isDirectory: true)
        isRestoring = true
        notice = "Restoring \(items.count == 1 ? items[0].lastPathComponent : "\(items.count) items")… Online-only files download first, so large folders take a while."
        Task.detached(priority: .userInitiated) {
            let failures = BackupController.copyForRestore(items, into: target)
            await MainActor.run { BackupController.shared.finishRestore(target: target, failures: failures) }
        }
    }

    /// Copies each item into `target`. Two items with the same name become
    /// "Report.pdf" and "Report 2.pdf". Returns one line per failure.
    nonisolated static func copyForRestore(_ items: [URL], into target: URL) -> [String] {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: target, withIntermediateDirectories: true)
        } catch {
            return ["could not create \(target.path): \(error.localizedDescription)"]
        }
        var failures: [String] = []
        for item in items {
            let name = item.deletingPathExtension().lastPathComponent
            let ext = item.pathExtension
            var destination = target.appendingPathComponent(item.lastPathComponent)
            var n = 2
            while fm.fileExists(atPath: destination.path) {
                destination = target.appendingPathComponent(ext.isEmpty ? "\(name) \(n)" : "\(name) \(n).\(ext)")
                n += 1
            }
            do {
                try fm.copyItem(at: item, to: destination)
            } catch {
                failures.append("\(item.lastPathComponent): \(error.localizedDescription)")
            }
        }
        return failures
    }

    private func finishRestore(target: URL, failures: [String]) {
        isRestoring = false
        if failures.isEmpty {
            notice = "Restored to \(target.path)."
            NSWorkspace.shared.activateFileViewerSelecting([target])
        } else {
            notice = "Some items were not restored: " + failures.prefix(5).joined(separator: "; ")
            if FileManager.default.fileExists(atPath: target.path) {
                NSWorkspace.shared.activateFileViewerSelecting([target])
            }
        }
    }

    // MARK: Finder

    func showBackupInFinder() {
        guard let root = plan.backupRoot else { return }
        if FileManager.default.fileExists(atPath: root.path) {
            NSWorkspace.shared.activateFileViewerSelecting([root])
        } else if let od = plan.oneDriveRoot {
            NSWorkspace.shared.open(URL(fileURLWithPath: od))
        }
    }

    func showLog(_ report: RunReport) {
        let url = store.logURL(for: report)
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.open(store.paths.logs)
        }
    }

    func clearHistory() {
        history = []
        try? store.save(history: [])
    }

    private func savePlan() {
        do { try store.save(plan) } catch { notice = "Could not save settings: \(error.localizedDescription)" }
    }
}

/// The main window's sidebar pages.
enum Page: String, CaseIterable, Identifiable {
    case dashboard, history

    var id: String { rawValue }
    var title: String {
        switch self {
        case .dashboard: "Dashboard"
        case .history: "History"
        }
    }

    var symbol: String {
        switch self {
        case .dashboard: "square.grid.2x2"
        case .history: "clock.arrow.circlepath"
        }
    }
}
