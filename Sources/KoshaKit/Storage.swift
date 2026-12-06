import Foundation

/// Where Kosha keeps its settings, history, and logs.
///   ~/Library/Application Support/Kosha/plan.json      the backup plan
///   ~/Library/Application Support/Kosha/history.json   the last runs
///   ~/Library/Logs/Kosha/<date>.log                    one log per run
///   ~/Library/Caches/Kosha/staging                     copies on their way into OneDrive
/// KOSHA_HOME=<dir> puts all of it under <dir> instead (self-test, experiments).
public struct KoshaPaths: Sendable {
    public let support: URL
    public let logs: URL
    public let staging: URL

    public init(support: URL, logs: URL, staging: URL) {
        self.support = support
        self.logs = logs
        self.staging = staging
    }

    public static func standard(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                environment: [String: String] = ProcessInfo.processInfo.environment) -> KoshaPaths {
        if let custom = environment["KOSHA_HOME"], !custom.isEmpty {
            let root = URL(fileURLWithPath: custom, isDirectory: true)
            return KoshaPaths(support: root.appendingPathComponent("Support", isDirectory: true),
                              logs: root.appendingPathComponent("Logs", isDirectory: true),
                              staging: root.appendingPathComponent("Staging", isDirectory: true))
        }
        let library = home.appendingPathComponent("Library", isDirectory: true)
        return KoshaPaths(support: library.appendingPathComponent("Application Support/Kosha", isDirectory: true),
                          logs: library.appendingPathComponent("Logs/Kosha", isDirectory: true),
                          staging: library.appendingPathComponent("Caches/Kosha/staging", isDirectory: true))
    }

    public var planFile: URL { support.appendingPathComponent("plan.json") }
    public var historyFile: URL { support.appendingPathComponent("history.json") }
}

/// Reads and writes the plan and the history as JSON.
public struct KoshaStore: Sendable {
    public let paths: KoshaPaths
    /// Runs kept in history; older ones drop off.
    public static let historyLimit = 200

    public init(paths: KoshaPaths) {
        self.paths = paths
    }

    private static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    public enum PlanFile {
        case missing
        case loaded(BackupPlan)
        /// The file exists but cannot be read; it was renamed to `movedTo` so
        /// the settings are not silently written over.
        case damaged(movedTo: URL?)
    }

    public func loadPlan() -> BackupPlan? {
        if case .loaded(let plan) = readPlan() { return plan }
        return nil
    }

    /// Reads plan.json. A damaged file is moved aside as plan-<date>.json.broken.
    public func readPlan() -> PlanFile {
        let fm = FileManager.default
        guard fm.fileExists(atPath: paths.planFile.path) else { return .missing }
        if let data = try? Data(contentsOf: paths.planFile),
           let plan = try? Self.decoder.decode(BackupPlan.self, from: data) {
            return .loaded(plan)
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let aside = paths.support.appendingPathComponent("plan-\(f.string(from: Date())).json.broken")
        do {
            try fm.moveItem(at: paths.planFile, to: aside)
            return .damaged(movedTo: aside)
        } catch {
            return .damaged(movedTo: nil)
        }
    }

    public func save(_ plan: BackupPlan) throws {
        try write(Self.encoder.encode(plan), to: paths.planFile)
    }

    /// Newest first.
    public func loadHistory() -> [RunReport] {
        guard let data = try? Data(contentsOf: paths.historyFile),
              let runs = try? Self.decoder.decode([RunReport].self, from: data) else { return [] }
        return runs
    }

    public func save(history: [RunReport]) throws {
        try write(Self.encoder.encode(Array(history.prefix(Self.historyLimit))), to: paths.historyFile)
    }

    /// ~/Library/Logs/Kosha/changes.log: one dated line per change that decides
    /// what is backed up or removed (deletion rule, OneDrive folder, backup
    /// folder, folders, taking over a backup folder). Kept to the last 1,000 lines.
    public var changesLog: URL { paths.logs.appendingPathComponent("changes.log") }

    public func recordChange(_ text: String, at date: Date = Date()) {
        let iso = ISO8601DateFormatter()
        let line = iso.string(from: date) + "  " + text.replacingOccurrences(of: "\n", with: " ")
        var lines = ((try? String(contentsOf: changesLog, encoding: .utf8)) ?? "")
            .split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        lines.append(line)
        try? write(Data((lines.suffix(1000).joined(separator: "\n") + "\n").utf8), to: changesLog)
    }

    /// Writes the run's log and returns its location.
    @discardableResult
    public func writeLog(_ report: RunReport) throws -> URL {
        let url = logURL(for: report)
        try write(Data(report.logText().utf8), to: url)
        // Keep the newest 100 logs.
        if let names = try? FileManager.default.contentsOfDirectory(atPath: paths.logs.path) {
            for old in names.filter({ $0.hasSuffix(".log") }).sorted().dropLast(100) {
                try? FileManager.default.removeItem(at: paths.logs.appendingPathComponent(old))
            }
        }
        return url
    }

    public func logURL(for report: RunReport) -> URL {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return paths.logs.appendingPathComponent(f.string(from: report.started) + ".log")
    }

    private func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
