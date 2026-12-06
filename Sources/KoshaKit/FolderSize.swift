import Foundation

/// How much disk space a folder uses, for the setup screen ("Movies · 12.4 GB").
/// Reading Desktop, Documents or Downloads makes macOS ask for permission,
/// which is the right moment for that question.
public enum FolderSize {
    /// Bytes on disk, or nil when the folder can't be read. Stops early when `cancel` is set.
    /// With `exclusions`, leaves out what the backup leaves out (and apps), so the
    /// number matches what will be copied.
    public static func bytes(of folder: URL, cancel: CancelFlag, exclusions: Exclusions? = nil) -> Int64? {
        let fm = FileManager.default
        guard (try? fm.contentsOfDirectory(atPath: folder.path)) != nil else { return nil }
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .totalFileAllocatedSizeKey, .fileSizeKey]
        guard let walker = fm.enumerator(at: folder, includingPropertiesForKeys: keys, options: [],
                                         errorHandler: { _, _ in true }) else { return nil }
        var total: Int64 = 0
        while let url = walker.nextObject() as? URL {
            if cancel.isCancelled { return nil }
            guard let v = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if let exclusions, exclusions.excludes(name: url.lastPathComponent)
                || (v.isDirectory == true && url.pathExtension.lowercased() == "app") {
                if v.isDirectory == true { walker.skipDescendants() }
                continue
            }
            guard v.isRegularFile == true else { continue }
            total += Int64(v.totalFileAllocatedSize ?? v.fileSize ?? 0)
        }
        return total
    }
}
