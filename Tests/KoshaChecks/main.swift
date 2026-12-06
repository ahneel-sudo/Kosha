import Foundation
import KoshaKit

/// A throwaway Mac folder and OneDrive folder under /tmp.
struct Sandbox {
    let root: URL
    let home: URL
    let oneDrive: URL
    let staging: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kosha-test-\(UUID().uuidString)")
        home = root.appendingPathComponent("home")
        oneDrive = home.appendingPathComponent("Library/CloudStorage/OneDrive-TestOrg")
        staging = root.appendingPathComponent("staging")
        try FileManager.default.createDirectory(at: oneDrive, withIntermediateDirectories: true)
    }

    func write(_ rel: String, _ text: String, modified: Date? = nil) throws {
        let url = home.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        if let modified {
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
        }
    }

    func plan(_ folders: [String] = ["Documents"]) -> BackupPlan {
        var plan = BackupPlan(sources: [], oneDriveRoot: oneDrive.path, computerName: "Test Mac")
        for f in folders {
            let url = home.appendingPathComponent(f)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            plan.addSource(path: url.path)
        }
        return plan
    }

    func backup(_ rel: String) -> URL {
        oneDrive.appendingPathComponent("Mac Backup/Test Mac").appendingPathComponent(rel)
    }

    func run(_ plan: BackupPlan) -> RunReport {
        BackupEngine(plan: plan, stagingDirectory: staging).run(progress: { _ in }, cancel: CancelFlag())
    }

    func cleanUp() { try? FileManager.default.removeItem(at: root) }
}

struct EngineTests {
    func copiesNewFilesAndSkipsUnchanged() throws {
        let box = try Sandbox(); defer { box.cleanUp() }
        try box.write("Documents/a.txt", "hello")
        try box.write("Documents/sub/b.txt", "world")
        let plan = box.plan()

        let first = box.run(plan)
        expect(first.outcome == .success)
        expect(first.copied == 2)
        expect(try String(contentsOf: box.backup("Documents/sub/b.txt"), encoding: .utf8) == "world")

        let second = box.run(plan)
        expect(second.copied == 0)
        expect(second.unchanged == 2)
    }

    func copiesChangedFile() throws {
        let box = try Sandbox(); defer { box.cleanUp() }
        try box.write("Documents/a.txt", "one", modified: Date(timeIntervalSince1970: 1_000_000))
        let plan = box.plan()
        _ = box.run(plan)
        try box.write("Documents/a.txt", "two!", modified: Date(timeIntervalSince1970: 2_000_000))
        let report = box.run(plan)
        expect(report.copied == 1)
        expect(try String(contentsOf: box.backup("Documents/a.txt"), encoding: .utf8) == "two!")
        let attrs = try FileManager.default.attributesOfItem(atPath: box.backup("Documents/a.txt").path)
        expect((attrs[.modificationDate] as? Date) == Date(timeIntervalSince1970: 2_000_000))
    }

    func skipsExcludedAndBadNames() throws {
        let box = try Sandbox(); defer { box.cleanUp() }
        try box.write("Documents/.DS_Store", "x")
        try box.write("Documents/keep.txt", "x")
        try box.write("Documents/what?.txt", "x")
        try box.write("Documents/cache.tmp", "x")
        let report = box.run(box.plan())
        expect(report.copied == 1)
        expect(report.skipped == 1)
        expect(report.outcome == .success)
        expect(!FileManager.default.fileExists(atPath: box.backup("Documents/.DS_Store").path))
    }

    func keepsDeletedFilesByDefault() throws {
        let box = try Sandbox(); defer { box.cleanUp() }
        try box.write("Documents/a.txt", "x")
        let plan = box.plan()
        _ = box.run(plan)
        try FileManager.default.removeItem(at: box.home.appendingPathComponent("Documents/a.txt"))
        let report = box.run(plan)
        expect(report.deleted == 0)
        expect(FileManager.default.fileExists(atPath: box.backup("Documents/a.txt").path))
    }

    func mirrorRemovesDeletedFiles() throws {
        let box = try Sandbox(); defer { box.cleanUp() }
        try box.write("Documents/a.txt", "x")
        try box.write("Documents/old/b.txt", "x")
        var plan = box.plan()
        plan.deletionPolicy = .mirror
        _ = box.run(plan)
        try FileManager.default.removeItem(at: box.home.appendingPathComponent("Documents/old"))
        let report = box.run(plan)
        expect(report.deleted == 1)
        expect(!FileManager.default.fileExists(atPath: box.backup("Documents/old").path))
        expect(FileManager.default.fileExists(atPath: box.backup("Documents/a.txt").path))
    }

    func mirrorRefusesMassDeletion() throws {
        let box = try Sandbox(); defer { box.cleanUp() }
        for i in 0..<10 { try box.write("Documents/f\(i).txt", "x") }
        var plan = box.plan()
        plan.deletionPolicy = .mirror
        _ = box.run(plan)
        for i in 0..<9 { try FileManager.default.removeItem(at: box.home.appendingPathComponent("Documents/f\(i).txt")) }
        var engine = BackupEngine(plan: plan, stagingDirectory: box.staging)
        engine.deletionGuardMinimum = 5
        let report = engine.run(progress: { _ in }, cancel: CancelFlag())
        expect(report.deleted == 0)
        expect(report.sources.first?.note?.contains("looks wrong") == true)
    }

    func mirrorKeepsFileRenamedByCaseOnly() throws {
        let box = try Sandbox(); defer { box.cleanUp() }
        try box.write("Documents/Report.txt", "x")
        var plan = box.plan()
        plan.deletionPolicy = .mirror
        expect(box.run(plan).copied == 1)
        // A case-only rename, in two steps so it works on a case-insensitive disk.
        let fm = FileManager.default
        let docs = box.home.appendingPathComponent("Documents")
        try fm.moveItem(at: docs.appendingPathComponent("Report.txt"), to: docs.appendingPathComponent("tmp-rename"))
        try fm.moveItem(at: docs.appendingPathComponent("tmp-rename"), to: docs.appendingPathComponent("report.txt"))
        let report = box.run(plan)
        expect(report.deleted == 0)
        let names = try fm.contentsOfDirectory(atPath: box.backup("Documents").path).map { $0.lowercased() }
        expect(names.contains("report.txt"))
    }

    func matchKeyIgnoresCaseAndUnicodeForm() {
        let composed = "Pr\u{1E63}\u{1E6D}ha\u{1E43}.pdf"            // ṣ ṭ ṃ as single characters
        let decomposed = composed.decomposedStringWithCanonicalMapping  // letters + combining dots
        expect(composed.unicodeScalars.count != decomposed.unicodeScalars.count)
        expect(BackupEngine.matchKey(composed) == BackupEngine.matchKey(decomposed.lowercased()))
        expect(BackupEngine.matchKey("Report.PDF") == BackupEngine.matchKey("report.pdf"))
    }

    func copiesFileWithLongName() throws {
        let box = try Sandbox(); defer { box.cleanUp() }
        let name = String(repeating: "a", count: 240) + ".txt" // 244 bytes: legal, but not with a 37-character prefix
        try box.write("Documents/\(name)", "long")
        let report = box.run(box.plan())
        expect(report.failed == 0)
        expect(report.copied == 1)
    }

    func replaceSwapsInNewContent() throws {
        let box = try Sandbox(); defer { box.cleanUp() }
        let fm = FileManager.default
        try fm.createDirectory(at: box.staging, withIntermediateDirectories: true)
        let target = box.oneDrive.appendingPathComponent("t.txt")
        let staged = box.staging.appendingPathComponent("s.txt")
        try Data("old".utf8).write(to: target)
        try Data("new".utf8).write(to: staged)
        try BackupEngine.replace(target, with: staged)
        expect(try String(contentsOf: target, encoding: .utf8) == "new")
    }

    func appBundleIsOneSkippedItem() throws {
        let box = try Sandbox(); defer { box.cleanUp() }
        try box.write("Documents/Tool.app/Contents/Info.plist", "x")
        try box.write("Documents/Tool.app/Contents/MacOS/Tool", "x")
        try box.write("Documents/keep.txt", "x")
        let report = box.run(box.plan())
        expect(report.copied == 1)
        expect(report.skipped == 1)
        expect(report.issues.first?.reason.contains("app bundle") == true)
    }

    func emptyNamesFallBack() throws {
        let box = try Sandbox(); defer { box.cleanUp() }
        try box.write("Documents/a.txt", "x")
        var plan = box.plan()
        plan.computerName = "  "
        plan.backupFolderName = ""
        expect(plan.backupRoot?.path.hasSuffix("Mac Backup/My Mac") == true)
        expect(box.run(plan).copied == 1)
        expect(FileManager.default.fileExists(atPath: box.oneDrive.appendingPathComponent("Mac Backup/My Mac/Documents/a.txt").path))
    }

    func missingOneDriveFails() throws {
        let box = try Sandbox(); defer { box.cleanUp() }
        var plan = box.plan()
        plan.oneDriveRoot = box.root.appendingPathComponent("nope").path
        expect(box.run(plan).outcome == .failed)
        plan.oneDriveRoot = nil
        expect(box.run(plan).outcome == .failed)
    }

    func folderInsideOneDriveIsLeftToOneDrive() throws {
        let box = try Sandbox(); defer { box.cleanUp() }
        let inside = box.oneDrive.appendingPathComponent("Desktop")
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        var plan = box.plan([])
        plan.addSource(path: inside.path)
        let report = box.run(plan)
        expect(report.copied == 0)
        expect(report.sources.first?.note?.contains("Already inside OneDrive") == true)
    }

    func cancelStops() throws {
        let box = try Sandbox(); defer { box.cleanUp() }
        try box.write("Documents/a.txt", "x")
        let flag = CancelFlag()
        flag.cancel()
        let report = BackupEngine(plan: box.plan(), stagingDirectory: box.staging).run(progress: { _ in }, cancel: flag)
        expect(report.outcome == .cancelled)
        expect(report.copied == 0)
    }
}

struct RuleTests {
    func oneDriveNames() {
        expect(OneDriveRules.problem(withName: "report.pdf") == nil)
        expect(OneDriveRules.problem(withName: "a:b") != nil)
        expect(OneDriveRules.problem(withName: "CON") != nil)
        expect(OneDriveRules.problem(withName: "desktop.ini") != nil)
        expect(OneDriveRules.problem(withName: "~$doc.docx") != nil)
        expect(OneDriveRules.problem(withName: " lead") != nil)
        expect(OneDriveRules.problem(withName: "my_vti_x") != nil)
        expect(OneDriveRules.problem(pathInOneDrive: String(repeating: "a/", count: 201), size: 1) != nil)
        expect(OneDriveRules.problem(pathInOneDrive: "a/b.txt", size: OneDriveRules.maxFileSize + 1) != nil)
        expect(OneDriveRules.safeName("My Mac: Pro", fallback: "x") == "Ahneel's Mac- Pro")
        expect(OneDriveRules.safeName("CON", fallback: "x") == "x")
    }

    func exclusions() {
        let e = Exclusions(patterns: ["*.tmp", ".DS_Store", "node_modules", " "], skipHidden: false)
        expect(e.excludes(name: "A.TMP"))
        expect(e.excludes(name: ".DS_Store"))
        expect(e.excludes(name: "node_modules"))
        expect(!e.excludes(name: "notes.txt"))
        expect(!e.excludes(name: ".zshrc"))
        expect(Exclusions(patterns: [], skipHidden: true).excludes(name: ".zshrc"))
    }

    func uniqueBackupNames() {
        var plan = BackupPlan(sources: [], oneDriveRoot: "/x", computerName: "Mac")
        expect(plan.addSource(path: "/a/Projects"))
        expect(plan.addSource(path: "/b/Projects"))
        expect(!plan.addSource(path: "/a/Projects/"))
        expect(plan.sources.map(\.backupName) == ["Projects", "Projects 2"])
    }

    func defaultsHaveSixFolders() {
        let plan = BackupPlan.defaults(home: URL(fileURLWithPath: "/Users/me"), computerName: "Mac mini", oneDriveRoot: nil)
        expect(plan.sources.map(\.backupName) == ["Desktop", "Documents", "Pictures", "Movies", "Music", "Downloads"])
        expect(plan.excludes.contains("*.photoslibrary"))
        expect(plan.backupRoot == nil)
    }

    func oldPlanJSONStillLoads() throws {
        let json = #"{"sources":[],"computerName":"Mac"}"#
        let plan = try JSONDecoder().decode(BackupPlan.self, from: Data(json.utf8))
        expect(plan.deletionPolicy == .keep)
        expect(plan.schedule == Schedule())
    }
}

struct ScheduleTests {
    let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return c
    }()

    func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    func manualNeverDue() {
        expect(!Schedule(kind: .manual).isDue(lastRun: nil, now: Date(), calendar: cal))
    }

    func firstBackupIsDueAtOnce() {
        expect(Schedule(kind: .daily).isDue(lastRun: nil, now: Date(), calendar: cal))
    }

    func hourly() {
        let last = date(2026, 11, 27, 10, 0)
        let s = Schedule(kind: .hourly)
        expect(!s.isDue(lastRun: last, now: date(2026, 11, 27, 10, 59), calendar: cal))
        expect(s.isDue(lastRun: last, now: date(2026, 11, 27, 11, 0), calendar: cal))
    }

    func dailyAtTime() {
        let s = Schedule(kind: .daily, hour: 13, minute: 0)
        let last = date(2026, 11, 27, 13, 5)
        expect(s.nextRun(after: last, calendar: cal) == date(2026, 11, 28, 13, 0))
        expect(!s.isDue(lastRun: last, now: date(2026, 11, 28, 12, 59), calendar: cal))
        // Mac asleep at 1 pm: due as soon as it wakes.
        expect(s.isDue(lastRun: last, now: date(2026, 11, 29, 9, 0), calendar: cal))
    }
}

struct LocatorTests {
    func findsWorkAndPersonal() throws {
        let box = try Sandbox(); defer { box.cleanUp() }
        try FileManager.default.createDirectory(at: box.home.appendingPathComponent("Library/CloudStorage/OneDrive-Personal"),
                                                withIntermediateDirectories: true)
        let accounts = OneDriveLocator.accounts(home: box.home)
        expect(accounts.map(\.label) == ["TestOrg", "Personal"])
        expect(accounts.first?.kind == .work)
        expect(accounts.first?.title == "OneDrive – TestOrg")
    }

    func storeRoundTrip() throws {
        let box = try Sandbox(); defer { box.cleanUp() }
        let store = KoshaStore(paths: KoshaPaths.standard(environment: ["KOSHA_HOME": box.root.path]))
        try store.save(box.plan())
        expect(store.loadPlan()?.sources.count == 1)
        let report = box.run(box.plan())
        try store.save(history: [report])
        expect(store.loadHistory().first?.id == report.id)
        let log = try store.writeLog(report)
        expect(FileManager.default.fileExists(atPath: log.path))
    }
}

struct SecurityChecks {
    @discardableResult
    func makeDir(_ url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func sharedLibrariesAreNotOffered() throws {
        let box = try Sandbox(); defer { box.cleanUp() }
        let shared = try makeDir(box.home.appendingPathComponent("Library/CloudStorage/OneDrive-SharedLibraries-AAA"))
        let accounts = OneDriveLocator.accounts(home: box.home)
        expect(accounts.map(\.label) == ["TestOrg"])
        expect(OneDriveLocator.kind(of: shared.path, home: box.home) == .sharedLibrary)
        expect(OneDriveLocator.kind(of: shared.appendingPathComponent("Docs").path, home: box.home) == .sharedLibrary)
        expect(OneDriveLocator.kind(of: box.oneDrive.path, home: box.home) == .oneDrive)
        expect(OneDriveLocator.kind(of: box.home.appendingPathComponent("OneDrive - TestOrg").path, home: box.home) == .oneDrive)
        expect(OneDriveLocator.kind(of: box.home.appendingPathComponent("Documents").path, home: box.home) == .notOneDrive)
    }

    func engineRefusesSharedLibrary() throws {
        let box = try Sandbox(); defer { box.cleanUp() }
        try box.write("Documents/a.txt", "x")
        var plan = box.plan()
        plan.oneDriveRoot = try makeDir(box.home.appendingPathComponent("Library/CloudStorage/OneDrive-SharedLibraries-TestOrg")).path
        let report = box.run(plan)
        expect(report.outcome == .failed)
        expect(report.copied == 0)
        expect(report.message?.contains("shared SharePoint library") == true)
    }

    func secondMacWithSameNameIsStopped() throws {
        let box = try Sandbox(); defer { box.cleanUp() }
        try box.write("Documents/a.txt", "x")
        let first = box.plan()
        expect(box.run(first).outcome == .success)
        var second = first
        second.installID = UUID() // another Mac (or a reinstall), same folder name
        second.deletionPolicy = .mirror
        let report = box.run(second)
        expect(report.outcome == .failed)
        expect(report.otherOwner == "Test Mac")
        expect(FileManager.default.fileExists(atPath: box.backup("Documents/a.txt").path))
        // Taking over makes the second install the owner.
        try OwnerMarker.claim(backupRoot: second.backupRoot!, installID: second.installID, computerName: "Test Mac")
        expect(box.run(second).outcome == .success)
        expect(box.run(first).otherOwner == "Test Mac")
    }

    func linkedDestinationIsSkipped() throws {
        let box = try Sandbox(); defer { box.cleanUp() }
        try box.write("Documents/a.txt", "x")
        let elsewhere = try makeDir(box.root.appendingPathComponent("elsewhere"))
        try Data("precious".utf8).write(to: elsewhere.appendingPathComponent("precious.txt"))
        var plan = box.plan()
        plan.deletionPolicy = .mirror
        _ = box.run(plan) // creates the backup root and the owner marker
        let dest = box.backup("Documents")
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.createSymbolicLink(at: dest, withDestinationURL: elsewhere)
        let report = box.run(plan)
        expect(report.copied == 0)
        expect(report.deleted == 0)
        expect(report.sources.first?.note?.contains("link") == true)
        expect(FileManager.default.fileExists(atPath: elsewhere.appendingPathComponent("precious.txt").path))
        expect(!FileManager.default.fileExists(atPath: elsewhere.appendingPathComponent("a.txt").path))
    }

    func mirrorListsRemovedFiles() throws {
        let box = try Sandbox(); defer { box.cleanUp() }
        try box.write("Documents/a.txt", "x")
        try box.write("Documents/gone.txt", "x")
        var plan = box.plan()
        plan.deletionPolicy = .mirror
        _ = box.run(plan)
        try FileManager.default.removeItem(at: box.home.appendingPathComponent("Documents/gone.txt"))
        let report = box.run(plan)
        expect(report.removed?.count == 1)
        expect(report.removed?.first?.hasSuffix("Documents/gone.txt") == true)
        expect(report.logText().contains("gone.txt"))
    }

    func damagedSettingsAreKeptAside() throws {
        let box = try Sandbox(); defer { box.cleanUp() }
        let store = KoshaStore(paths: KoshaPaths.standard(environment: ["KOSHA_HOME": box.root.path]))
        try makeDir(store.paths.support)
        try Data("{ not json".utf8).write(to: store.paths.planFile)
        guard case .damaged(let moved?) = store.readPlan() else { expect(false); return }
        expect(FileManager.default.fileExists(atPath: moved.path))
        expect(!FileManager.default.fileExists(atPath: store.paths.planFile.path))
        guard case .missing = store.readPlan() else { expect(false); return }
    }

    func oldPlanGetsAnInstallID() throws {
        let plan = try JSONDecoder().decode(BackupPlan.self, from: Data(#"{"sources":[],"computerName":"Mac"}"#.utf8))
        let again = try JSONDecoder().decode(BackupPlan.self, from: JSONEncoder().encode(plan))
        expect(plan.installID == again.installID)
    }
}

struct RedesignChecks {
    let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return c
    }()

    func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    func weeklySchedule() {
        // Friday (weekday 6) at 18:00. 4 Dec 2026 is a Friday.
        let s = Schedule(kind: .weekly, hour: 18, minute: 0, weekday: 6)
        expect(s.nextRun(after: date(2026, 12, 4, 18, 5), calendar: cal) == date(2026, 12, 11, 18, 0))
        expect(s.nextRun(after: date(2026, 12, 1, 9, 0), calendar: cal) == date(2026, 12, 4, 18, 0))
        expect(!s.isDue(lastRun: date(2026, 12, 4, 18, 5), now: date(2026, 12, 10, 23, 0), calendar: cal))
        expect(s.isDue(lastRun: date(2026, 12, 4, 18, 5), now: date(2026, 12, 11, 18, 1), calendar: cal))
    }

    func oldScheduleStillLoads() throws {
        let old = try JSONDecoder().decode(Schedule.self, from: Data(#"{"kind":"daily","hour":13,"minute":30}"#.utf8))
        expect(old.kind == .daily && old.hour == 13 && old.minute == 30 && old.weekday == 6)
        let future = try JSONDecoder().decode(Schedule.self, from: Data(#"{"kind":"fortnightly"}"#.utf8))
        expect(future.kind == .daily)
        expect(Schedule().kind == .daily && Schedule().hour == 18)
    }

    func pauseAndSetupFlags() throws {
        var plan = BackupPlan(sources: [], oneDriveRoot: "/x", computerName: "Mac")
        expect(!plan.setupComplete)
        expect(!plan.isPaused())
        plan.pausedUntil = Date().addingTimeInterval(3600)
        expect(plan.isPaused())
        expect(!plan.isPaused(at: Date().addingTimeInterval(7200)))
        let old = try JSONDecoder().decode(BackupPlan.self, from: Data(#"{"sources":[],"computerName":"Mac"}"#.utf8))
        expect(old.setupComplete && old.pausedUntil == nil)
    }

    func schedulingAfterSkippedOrResetSetup() throws {
        let now = Date()
        // Setup skipped, Back Up Now used: history exists, setup never finished.
        var skipped = BackupPlan(sources: [], oneDriveRoot: "/x", computerName: "Mac")
        expect(!skipped.schedulingAllowed(hasBackups: false))
        expect(skipped.schedulingAllowed(hasBackups: true))
        expect(!skipped.startScheduleClockIfNeeded(lastBackup: now, hasBackups: true, now: now))
        expect(skipped.scheduleBase(lastBackup: now) == now)
        // ...and that first backup failed: no good run to count from, so the clock starts.
        expect(skipped.startScheduleClockIfNeeded(lastBackup: nil, hasBackups: true, now: now))
        expect(skipped.scheduleBase(lastBackup: nil) == now)
        // A 1.0 plan that never finished a backup: past setup, no start point.
        var old = try JSONDecoder().decode(BackupPlan.self, from: Data(#"{"sources":[],"computerName":"Mac"}"#.utf8))
        expect(old.scheduleBase(lastBackup: nil) == nil)
        expect(old.startScheduleClockIfNeeded(lastBackup: nil, hasBackups: false, now: now))
        expect(old.scheduleBase(lastBackup: nil) == now)
        expect(!old.startScheduleClockIfNeeded(lastBackup: nil, hasBackups: false, now: now.addingTimeInterval(60)))
        // Fresh install still in setup: nothing scheduled yet.
        var fresh = BackupPlan(sources: [], oneDriveRoot: "/x", computerName: "Mac")
        expect(!fresh.startScheduleClockIfNeeded(lastBackup: nil, hasBackups: false, now: now))
        expect(fresh.scheduleSince == nil)
    }

    func folderStatuses() {
        var plan = BackupPlan(sources: [], oneDriveRoot: "/x", computerName: "Mac")
        for name in ["Desktop", "Documents", "Movies", "Music"] { plan.addSource(path: "/Users/me/\(name)") }
        plan.sources[3].enabled = false
        var desk = SourceReport(name: "Desktop", path: "/Users/me/Desktop"); desk.copied = 12; desk.filesSeen = 40; desk.unchanged = 28
        var docs = SourceReport(name: "Documents", path: "/Users/me/Documents"); docs.failed = 2
        let run = RunReport(started: Date(), finished: Date(), outcome: .partial, sources: [desk, docs],
                            issues: [], issueCount: 2, message: nil)
        let f = StatusBuilder.folders(plan: plan, history: [run], running: false, progress: nil)
        expect(f[0].state == .upToDate && f[0].filesCopied == 12 && f[0].lastBackup != nil)
        expect(f[1].state == .needsAttention && f[1].detail?.contains("couldn't copy 2 files") == true && f[1].lastBackup == nil)
        expect(f[2].state == .notBackedUp)
        expect(f[3].state == .off)
        var p = BackupProgress(); p.phase = .copying; p.sourceName = "Movies"
        expect(StatusBuilder.folders(plan: plan, history: [run], running: true, progress: p)[2].state == .copying)

        let overall = StatusBuilder.overall(plan: plan, folders: f, history: [run], running: false, progress: nil)
        expect(overall.state == .attention && overall.title == "Documents needs attention")
        plan.sources[1].enabled = false; plan.sources[2].enabled = false
        let calm = StatusBuilder.overall(plan: plan, folders: StatusBuilder.folders(plan: plan, history: [run], running: false, progress: nil),
                                         history: [run], running: false, progress: nil)
        expect(calm.state == .upToDate && calm.title == "Everything’s up to date" && calm.detail.hasPrefix("Last backup: Today at"))
        plan.pausedUntil = .distantFuture
        expect(StatusBuilder.overall(plan: plan, folders: [], history: [run], running: false, progress: nil).detail.contains("until you resume"))
        expect(StatusBuilder.overall(plan: plan, folders: [], history: [], running: true, progress: nil).state == .copying)
    }

    func spaceCheck() {
        let gb: Int64 = 1024 * 1024 * 1024
        expect(SpaceCheck.problem(needed: 5 * gb, available: nil, hasWork: true) == nil)      // unknown: don't block
        expect(SpaceCheck.problem(needed: 0, available: gb / 10, hasWork: false) == nil)       // nothing to copy
        expect(SpaceCheck.problem(needed: 0, available: gb, hasWork: true) == nil)             // clones need almost nothing
        expect(SpaceCheck.problem(needed: 0, available: gb / 4, hasWork: true)?.contains("only") == true)
        expect(SpaceCheck.problem(needed: 1 * gb, available: 10 * gb, hasWork: true) == nil)
        expect(SpaceCheck.problem(needed: 9 * gb, available: 10 * gb, hasWork: true)?.contains("needs about") == true)
    }

    func stampSeesChanges() throws {
        let box = try Sandbox(); defer { box.cleanUp() }
        try box.write("Documents/a.txt", "one")
        let url = box.home.appendingPathComponent("Documents/a.txt")
        let first = BackupEngine.stamp(url)
        expect(first != nil && BackupEngine.stamp(url) == first)
        try box.write("Documents/a.txt", "one and two")
        expect(BackupEngine.stamp(url) != first)
        expect(BackupEngine.stamp(box.home.appendingPathComponent("Documents/none.txt")) == nil)
    }

    func wrongClockDoesNotStopTheSchedule() {
        let now = Date()
        let year: TimeInterval = 365 * 86_400
        var plan = BackupPlan(sources: [], oneDriveRoot: "/x", computerName: "Mac", setupComplete: true)
        // A backup "finished" next year (clock was ahead) is ignored as a start point.
        expect(plan.scheduleBase(lastBackup: now.addingTimeInterval(year), now: now) == nil)
        expect(plan.startScheduleClockIfNeeded(lastBackup: now.addingTimeInterval(year), hasBackups: true, now: now))
        expect(plan.scheduleBase(lastBackup: now.addingTimeInterval(year), now: now) == now)
        // A schedule set "next year" starts counting now once repaired.
        plan.scheduleSince = now.addingTimeInterval(year)
        expect(plan.repairClock(now: now) && plan.scheduleSince == now)
        expect(!plan.repairClock(now: now))
        // A timed pause can't reach a year ahead; "until I resume" stays.
        plan.pausedUntil = now.addingTimeInterval(year)
        expect(!plan.isPaused(at: now))
        expect(plan.repairClock(now: now) && plan.pausedUntil == nil)
        plan.pausedUntil = .distantFuture
        expect(plan.isPaused(at: now) && !plan.repairClock(now: now) && plan.pausedUntil == .distantFuture)
        plan.pausedUntil = now.addingTimeInterval(30 * 3600)   // until tomorrow 8 AM, from 2 AM
        expect(plan.isPaused(at: now))
    }

    func logsShowSettingsAndChanges() throws {
        var plan = BackupPlan(sources: [], oneDriveRoot: "/Users/me/OneDrive - Org", computerName: "Mac")
        plan.addSource(path: "/Users/me/Documents")
        plan.deletionPolicy = .mirror
        let lines = plan.settingsSummary()
        expect(lines.contains { $0.contains("removed from the backup too") })
        expect(lines.contains { $0.contains("Documents") })
        var run = RunReport(started: Date(), finished: Date(), outcome: .success, sources: [], issues: [], issueCount: 0, message: nil)
        run.settings = lines
        expect(run.logText().contains("Settings for this backup:"))
        // History written before 1.1 has no settings and still loads.
        let data = try JSONEncoder().encode([RunReport(started: Date(), finished: Date(), outcome: .success, sources: [], issues: [], issueCount: 0, message: nil)])
        expect((try? JSONDecoder().decode([RunReport].self, from: data))?.first?.settings == nil)
        // changes.log keeps appending dated lines.
        let box = try Sandbox(); defer { box.cleanUp() }
        let store = KoshaStore(paths: KoshaPaths(support: box.home.appendingPathComponent("s"),
                                                 logs: box.home.appendingPathComponent("l"),
                                                 staging: box.home.appendingPathComponent("t")))
        store.recordChange("Deleted files: now removed from the backup too")
        store.recordChange("Folder added: /Users/me/Movies")
        let text = (try? String(contentsOf: store.changesLog, encoding: .utf8)) ?? ""
        expect(text.split(separator: "\n").count == 2 && text.contains("now removed") && text.contains("Movies"))
    }

    func datedFolderName() {
        var parts = DateComponents(); parts.year = 2026; parts.month = 12; parts.day = 5; parts.hour = 18; parts.minute = 30
        let date = Calendar(identifier: .gregorian).date(from: parts)!
        let named = BackupPlan.datedName("Mac Backup", at: date)
        expect(named == "Mac Backup 2026-12-05 18.30")
        expect(OneDriveRules.problem(withName: named) == nil)
        expect(BackupPlan.hasDate(named) && !BackupPlan.hasDate("Mac Backup"))
        expect(BackupPlan.removingDate(named) == "Mac Backup")
        expect(BackupPlan.datedName(named, at: date) == named)          // no second date
        expect(BackupPlan.datedName("  ", at: date) == "Mac Backup 2026-12-05 18.30")
    }

    func folderSizeLeavesOutExclusions() throws {
        let box = try Sandbox(); defer { box.cleanUp() }
        try box.write("Pictures/photo.jpg", String(repeating: "x", count: 5_000))
        try box.write("Pictures/Photos Library.photoslibrary/database/big.db", String(repeating: "y", count: 200_000))
        let pictures = box.home.appendingPathComponent("Pictures")
        let all = FolderSize.bytes(of: pictures, cancel: CancelFlag()) ?? 0
        let ex = Exclusions(patterns: BackupPlan.defaultExcludes, skipHidden: false)
        let counted = FolderSize.bytes(of: pictures, cancel: CancelFlag(), exclusions: ex) ?? 0
        expect(all >= 200_000 && counted < 100_000 && counted >= 5_000)
    }

    func folderSize() throws {
        let box = try Sandbox(); defer { box.cleanUp() }
        try box.write("Documents/a.bin", String(repeating: "x", count: 10_000))
        let n = FolderSize.bytes(of: box.home.appendingPathComponent("Documents"), cancel: CancelFlag()) ?? 0
        expect(n >= 10_000)
        expect(FolderSize.bytes(of: box.home.appendingPathComponent("Nope"), cancel: CancelFlag()) == nil)
    }
}

// MARK: Runner

/// Runs every check and exits 0 when all pass. No test framework needed:
/// the Command Line Tools on some Macs ship without Swift Testing or XCTest.
///   swift run --scratch-path ~/Library/Developer/Kosha/check-build KoshaChecks
nonisolated(unsafe) var failures = 0
nonisolated(unsafe) var currentCheck = ""

func expect(_ condition: @autoclosure () throws -> Bool, line: Int = #line) {
    do {
        if try condition() { return }
        failures += 1
        print("FAIL  \(currentCheck), line \(line)")
    } catch {
        failures += 1
        print("FAIL  \(currentCheck), line \(line): threw \(error)")
    }
}

func check(_ name: String, _ body: () throws -> Void) {
    currentCheck = name
    let before = failures
    do { try body() } catch {
        failures += 1
        print("FAIL  \(name): threw \(error)")
    }
    if failures == before { print("PASS  \(name)") }
}

check("EngineTests.copiesNewFilesAndSkipsUnchanged") { try EngineTests().copiesNewFilesAndSkipsUnchanged() }
check("EngineTests.copiesChangedFile") { try EngineTests().copiesChangedFile() }
check("EngineTests.skipsExcludedAndBadNames") { try EngineTests().skipsExcludedAndBadNames() }
check("EngineTests.keepsDeletedFilesByDefault") { try EngineTests().keepsDeletedFilesByDefault() }
check("EngineTests.mirrorRemovesDeletedFiles") { try EngineTests().mirrorRemovesDeletedFiles() }
check("EngineTests.mirrorRefusesMassDeletion") { try EngineTests().mirrorRefusesMassDeletion() }
check("EngineTests.mirrorKeepsFileRenamedByCaseOnly") { try EngineTests().mirrorKeepsFileRenamedByCaseOnly() }
check("EngineTests.matchKeyIgnoresCaseAndUnicodeForm") { EngineTests().matchKeyIgnoresCaseAndUnicodeForm() }
check("EngineTests.copiesFileWithLongName") { try EngineTests().copiesFileWithLongName() }
check("EngineTests.replaceSwapsInNewContent") { try EngineTests().replaceSwapsInNewContent() }
check("EngineTests.appBundleIsOneSkippedItem") { try EngineTests().appBundleIsOneSkippedItem() }
check("EngineTests.emptyNamesFallBack") { try EngineTests().emptyNamesFallBack() }
check("EngineTests.missingOneDriveFails") { try EngineTests().missingOneDriveFails() }
check("EngineTests.folderInsideOneDriveIsLeftToOneDrive") { try EngineTests().folderInsideOneDriveIsLeftToOneDrive() }
check("EngineTests.cancelStops") { try EngineTests().cancelStops() }
check("RuleTests.oneDriveNames") { RuleTests().oneDriveNames() }
check("RuleTests.exclusions") { RuleTests().exclusions() }
check("RuleTests.uniqueBackupNames") { RuleTests().uniqueBackupNames() }
check("RuleTests.defaultsHaveSixFolders") { RuleTests().defaultsHaveSixFolders() }
check("RuleTests.oldPlanJSONStillLoads") { try RuleTests().oldPlanJSONStillLoads() }
check("ScheduleTests.manualNeverDue") { ScheduleTests().manualNeverDue() }
check("ScheduleTests.firstBackupIsDueAtOnce") { ScheduleTests().firstBackupIsDueAtOnce() }
check("ScheduleTests.hourly") { ScheduleTests().hourly() }
check("ScheduleTests.dailyAtTime") { ScheduleTests().dailyAtTime() }
check("LocatorTests.findsWorkAndPersonal") { try LocatorTests().findsWorkAndPersonal() }
check("LocatorTests.storeRoundTrip") { try LocatorTests().storeRoundTrip() }

check("SecurityChecks.sharedLibrariesAreNotOffered") { try SecurityChecks().sharedLibrariesAreNotOffered() }
check("SecurityChecks.engineRefusesSharedLibrary") { try SecurityChecks().engineRefusesSharedLibrary() }
check("SecurityChecks.secondMacWithSameNameIsStopped") { try SecurityChecks().secondMacWithSameNameIsStopped() }
check("SecurityChecks.linkedDestinationIsSkipped") { try SecurityChecks().linkedDestinationIsSkipped() }
check("SecurityChecks.mirrorListsRemovedFiles") { try SecurityChecks().mirrorListsRemovedFiles() }
check("SecurityChecks.damagedSettingsAreKeptAside") { try SecurityChecks().damagedSettingsAreKeptAside() }
check("SecurityChecks.oldPlanGetsAnInstallID") { try SecurityChecks().oldPlanGetsAnInstallID() }

check("RedesignChecks.weeklySchedule") { RedesignChecks().weeklySchedule() }
check("RedesignChecks.oldScheduleStillLoads") { try RedesignChecks().oldScheduleStillLoads() }
check("RedesignChecks.pauseAndSetupFlags") { try RedesignChecks().pauseAndSetupFlags() }
check("RedesignChecks.schedulingAfterSkippedOrResetSetup") { try RedesignChecks().schedulingAfterSkippedOrResetSetup() }
check("RedesignChecks.folderStatuses") { RedesignChecks().folderStatuses() }
check("RedesignChecks.spaceCheck") { RedesignChecks().spaceCheck() }
check("RedesignChecks.stampSeesChanges") { try RedesignChecks().stampSeesChanges() }
check("RedesignChecks.wrongClockDoesNotStopTheSchedule") { RedesignChecks().wrongClockDoesNotStopTheSchedule() }
check("RedesignChecks.logsShowSettingsAndChanges") { try RedesignChecks().logsShowSettingsAndChanges() }
check("RedesignChecks.datedFolderName") { RedesignChecks().datedFolderName() }
check("RedesignChecks.folderSizeLeavesOutExclusions") { try RedesignChecks().folderSizeLeavesOutExclusions() }
check("RedesignChecks.folderSize") { try RedesignChecks().folderSize() }

print(failures == 0 ? "ALL PASS (\(45) checks)" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
