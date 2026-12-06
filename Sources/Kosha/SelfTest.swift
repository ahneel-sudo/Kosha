import Foundation
import KoshaKit

/// `Kosha --selftest` (tools/selftest.sh): runs the real engine on this Mac
/// against folders in /tmp, plus the checks that need macOS itself, then
/// prints PASS or FAIL per check. Nothing is written to your real OneDrive.
enum SelfTest {
    private static var failures = 0

    static func run() -> Int32 {
        print("Kosha self-test")
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("kosha-selftest-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let home = root.appendingPathComponent("home")
        let oneDrive = home.appendingPathComponent("Library/CloudStorage/OneDrive-SelfTest")
        let docs = home.appendingPathComponent("Documents")

        do {
            try fm.createDirectory(at: oneDrive, withIntermediateDirectories: true)
            try fm.createDirectory(at: docs.appendingPathComponent("Projects"), withIntermediateDirectories: true)
            try Data("hello".utf8).write(to: docs.appendingPathComponent("note.txt"))
            try Data(repeating: 7, count: 5_000_000).write(to: docs.appendingPathComponent("Projects/big.bin"))
            try Data("x".utf8).write(to: docs.appendingPathComponent("bad|name.txt"))
            try Data("x".utf8).write(to: docs.appendingPathComponent(".DS_Store"))
            try fm.createSymbolicLink(at: docs.appendingPathComponent("link"), withDestinationURL: docs.appendingPathComponent("note.txt"))
        } catch {
            check("set up test folders", false, "\(error)")
            return 1
        }

        // Finding OneDrive.
        let found = OneDriveLocator.accounts(home: home)
        check("finds a OneDrive-<name> folder", found.first?.label == "SelfTest")
        let real = OneDriveLocator.accounts(home: fm.homeDirectoryForCurrentUser)
        info("OneDrive folders on this Mac: " + (real.isEmpty ? "none (sign in to the OneDrive app)" : real.map(\.title).joined(separator: ", ")))

        // A first backup.
        var plan = BackupPlan(sources: [], oneDriveRoot: oneDrive.path, computerName: "SelfTest Mac")
        plan.addSource(path: docs.path)
        let staging = root.appendingPathComponent("staging")
        let engine = BackupEngine(plan: plan, stagingDirectory: staging)
        let sawProgress = CancelFlag() // used as a thread-safe "it happened" flag
        let report = engine.run(progress: { _ in sawProgress.cancel() }, cancel: CancelFlag())
        let backup = oneDrive.appendingPathComponent("Mac Backup/SelfTest Mac/Documents")
        check("first backup succeeds", report.outcome == .success, report.message ?? "\(report.outcome)")
        check("copies two files", report.copied == 2, "copied \(report.copied)")
        check("skips the bad name and the link", report.skipped == 2, "skipped \(report.skipped)")
        check("leaves out .DS_Store", !fm.fileExists(atPath: backup.appendingPathComponent(".DS_Store").path))
        check("big file arrives intact",
              (try? Data(contentsOf: backup.appendingPathComponent("Projects/big.bin")))?.count == 5_000_000)
        check("progress was reported", sawProgress.isCancelled)
        check("staging folder is cleaned up", !fm.fileExists(atPath: staging.path))

        // A second backup copies nothing.
        let again = engine.run(progress: { _ in }, cancel: CancelFlag())
        check("second backup copies nothing", again.copied == 0 && again.unchanged == 2,
              "copied \(again.copied), unchanged \(again.unchanged)")

        // A changed file is copied again, as a replacement.
        do {
            try Data("hello again".utf8).write(to: docs.appendingPathComponent("note.txt"))
            try fm.setAttributes([.modificationDate: Date().addingTimeInterval(10)],
                                 ofItemAtPath: docs.appendingPathComponent("note.txt").path)
        } catch {}
        let third = engine.run(progress: { _ in }, cancel: CancelFlag())
        check("changed file is copied", third.copied == 1)
        check("changed file has new content",
              (try? String(contentsOf: backup.appendingPathComponent("note.txt"), encoding: .utf8)) == "hello again")

        // Storage in a /tmp KOSHA_HOME.
        let store = KoshaStore(paths: KoshaPaths.standard(environment: ["KOSHA_HOME": root.appendingPathComponent("kosha").path]))
        do {
            try store.save(plan)
            try store.save(history: [report])
            try store.writeLog(report)
            check("saves plan, history, and log", store.loadPlan() == plan && store.loadHistory().count == 1)
        } catch {
            check("saves plan, history, and log", false, "\(error)")
        }

        // macOS bits.
        info("Power: " + (MacSystem.onPowerAdapter ? "on adapter" : "on battery"))
        info("OneDrive app " + (MacSystem.oneDriveIsRunning ? "is running" : "is NOT running"))
        if let account = real.first {
            let paths = KoshaPaths.standard(environment: [:]) // the real staging folder, not KOSHA_HOME
            try? fm.createDirectory(at: paths.staging, withIntermediateDirectories: true)
            let a = try? paths.staging.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
            let b = try? account.url.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
            check("staging folder is on the same disk as OneDrive (copies are clones)", a != nil && a == b)
        }

        if CommandLine.arguments.contains("--onedrive") {
            realOneDriveCheck(real.first)
        } else {
            info("Skipped the real OneDrive check. Run tools/selftest.sh --onedrive to write and replace one small test file there.")
        }

        print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
        return failures == 0 ? 0 : 1
    }

    /// Writes a 1 KB file into <OneDrive>/Mac Backup/.kosha-selftest, replaces
    /// it the way a changed file is replaced, then removes the folder. Proves
    /// the swap works inside the synced folder. OneDrive may upload the file
    /// briefly; it ends up in the OneDrive recycle bin.
    private static func realOneDriveCheck(_ account: OneDriveAccount?) {
        guard let account else {
            check("real OneDrive folder found", false, "sign in to the OneDrive app first")
            return
        }
        let fm = FileManager.default
        let dir = account.url.appendingPathComponent("Mac Backup/.kosha-selftest", isDirectory: true)
        let target = dir.appendingPathComponent("replace-test.txt")
        let staging = KoshaPaths.standard(environment: [:]).staging.appendingPathComponent("selftest")
        defer {
            try? fm.removeItem(at: dir)
            try? fm.removeItem(at: staging)
        }
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            try Data(repeating: 65, count: 1024).write(to: target)
            let staged = staging.appendingPathComponent(UUID().uuidString + ".txt")
            try Data(repeating: 66, count: 1024).write(to: staged)
            try BackupEngine.replace(target, with: staged)
            let data = try Data(contentsOf: target)
            check("replacing a file inside \(account.title) works", data.first == 66 && data.count == 1024)
        } catch {
            check("replacing a file inside \(account.title) works", false, error.localizedDescription)
        }
    }

    private static func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if !ok { failures += 1 }
        print((ok ? "PASS  " : "FAIL  ") + name + (ok || detail.isEmpty ? "" : "  (\(detail))"))
    }

    private static func info(_ text: String) {
        print("INFO  " + text)
    }
}
