import Foundation

/// The names and sizes OneDrive for work or school refuses. A file that breaks
/// one of these rules would sit in the OneDrive folder and never upload, so
/// Kosha skips it and says why.
/// Source: Microsoft's "Restrictions and limitations in OneDrive and SharePoint".
public enum OneDriveRules {
    public static let invalidCharacters: Set<Character> = ["\"", "*", ":", "<", ">", "?", "/", "\\", "|"]
    /// Names OneDrive rejects anywhere, compared without case.
    public static let reservedNames: Set<String> = {
        var names: Set<String> = [".lock", "con", "prn", "aux", "nul", "desktop.ini"]
        for n in 0...9 {
            names.insert("com\(n)")
            names.insert("lpt\(n)")
        }
        return names
    }()
    /// 250 GB, the largest file OneDrive accepts.
    public static let maxFileSize: Int64 = 250 * 1024 * 1024 * 1024
    /// The whole path inside OneDrive, folders and file name, in characters.
    public static let maxPathLength = 400

    /// Why OneDrive would refuse this one name, or nil when it is fine.
    public static func problem(withName name: String) -> String? {
        if let bad = name.first(where: { invalidCharacters.contains($0) }) {
            return "name contains \"\(bad)\", which OneDrive does not allow"
        }
        let lower = name.lowercased()
        if reservedNames.contains(lower) {
            return "\"\(name)\" is a name OneDrive reserves"
        }
        if name.hasPrefix("~$") { return "names starting with ~$ are Office lock files OneDrive skips" }
        if lower.contains("_vti_") { return "names containing _vti_ are not allowed in OneDrive" }
        if name != name.trimmingCharacters(in: .whitespaces) {
            return "name starts or ends with a space"
        }
        return nil
    }

    /// Why OneDrive would refuse this file, or nil. `pathInOneDrive` is the
    /// path below the OneDrive folder, like "Mac Backup/Mac mini/Documents/a.txt".
    public static func problem(pathInOneDrive: String, size: Int64) -> String? {
        for part in pathInOneDrive.split(separator: "/") {
            if let p = problem(withName: String(part)) { return p }
        }
        if pathInOneDrive.count > maxPathLength {
            return "path is \(pathInOneDrive.count) characters; OneDrive allows \(maxPathLength)"
        }
        if size > maxFileSize { return "file is larger than 250 GB, OneDrive's limit" }
        return nil
    }

    /// A name made safe for OneDrive, for folder names Kosha creates itself.
    public static func safeName(_ name: String, fallback: String) -> String {
        var out = String(name.map { invalidCharacters.contains($0) ? "-" : $0 })
        out = out.trimmingCharacters(in: .whitespaces)
        while out.hasSuffix(".") { out.removeLast() }
        if out.isEmpty || problem(withName: out) != nil { return fallback }
        return out
    }
}
