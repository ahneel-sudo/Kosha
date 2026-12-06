import Foundation

#if canImport(Darwin)
/// Asks OneDrive to remove the local copy of backed-up files it has already
/// uploaded, so they live only in the cloud ("Free Up Space" in Finder).
/// Files OneDrive has not uploaded yet stay put.
public enum SpaceSaver {
    public struct Result: Sendable {
        public var freed = 0
        public var bytesFreed: Int64 = 0
        public var waitingForUpload = 0
        public var notManaged = 0
        public var failed = 0
    }

    public static func freeUpSpace(in root: URL, cancel: CancelFlag) -> Result {
        var result = Result()
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .isUbiquitousItemKey, .ubiquitousItemIsUploadedKey,
                                      .ubiquitousItemDownloadingStatusKey, .fileSizeKey]
        guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: keys, options: [],
                                         errorHandler: { _, _ in true }) else { return result }
        while let url = walker.nextObject() as? URL {
            if cancel.isCancelled { break }
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            guard v.isUbiquitousItem == true else { result.notManaged += 1; continue }
            // Already online-only: nothing to do.
            if v.ubiquitousItemDownloadingStatus == .notDownloaded { continue }
            guard v.ubiquitousItemIsUploaded == true else { result.waitingForUpload += 1; continue }
            do {
                try fm.evictUbiquitousItem(at: url)
                result.freed += 1
                result.bytesFreed += Int64(v.fileSize ?? 0)
            } catch {
                result.failed += 1
            }
        }
        return result
    }
}
#endif
