import Foundation

public enum DirectoryScanner {
    private static let keys: Set<URLResourceKey> = [
        .isDirectoryKey,
        .isPackageKey,
        .isHiddenKey,
        .isSymbolicLinkKey,
        .fileSizeKey,
        .contentModificationDateKey,
        .localizedTypeDescriptionKey,
        .creationDateKey,
        .contentAccessDateKey,
    ]

    public static func scan(url: URL, showHidden: Bool) throws -> [FileItem] {
        let options: FileManager.DirectoryEnumerationOptions = showHidden ? [] : [.skipsHiddenFiles]
        let children = try FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: Array(keys),
            options: options
        )
        let ignore = IgnoreRules.load(for: url)
        return children.compactMap { child in
            guard let item = item(at: child, keys: keys) else { return nil }
            return ignore.ignores(item.url, isDirectory: item.isDirectory) ? nil : item
        }
    }

    /// Every child, including hidden names. The caller decides what to skip.
    public static func children(of url: URL) throws -> [FileItem] {
        let found = try FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: Array(keys),
            options: []
        )
        return found.compactMap { item(at: $0, keys: keys) }
    }

    private static func item(at url: URL, keys: Set<URLResourceKey>) -> FileItem? {
        let name = url.lastPathComponent
        if name.isEmpty || name == "." || name == ".." { return nil }
        let values = try? url.resourceValues(forKeys: keys)
        let isPackage = values?.isPackage ?? false
        let isLink = values?.isSymbolicLink ?? false
        // isDirectory does not follow links, so a symlink to a folder looks like a file until we check the target.
        let isDirectory = (values?.isDirectory ?? false) || (isLink && targetIsDirectory(url))
        let size: Int64?
        if isDirectory && !isPackage {
            size = nil
        } else if let fileSize = values?.fileSize {
            size = Int64(fileSize)
        } else {
            size = nil
        }
        let kind = values?.localizedTypeDescription ?? fallbackKind(isDirectory: isDirectory, isPackage: isPackage)
        var status = stat()
        let hasStatus = lstat(url.path, &status) == 0
        return FileItem(
            url: url.standardized,
            name: name,
            displayName: name,
            isDirectory: isDirectory,
            isPackage: isPackage,
            isSymbolicLink: isLink,
            isHidden: values?.isHidden ?? name.hasPrefix("."),
            size: size,
            modified: values?.contentModificationDate,
            kind: kind,
            created: values?.creationDate,
            accessed: values?.contentAccessDate,
            permissions: hasStatus ? Int(status.st_mode & 0o7777) : nil,
            owner: hasStatus ? OwnerNames.name(for: status.st_uid) : nil
        )
    }

    private static func targetIsDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        let resolved = url.resolvingSymlinksInPath()
        return FileManager.default.fileExists(atPath: resolved.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    private static func fallbackKind(isDirectory: Bool, isPackage: Bool) -> String {
        if isDirectory && !isPackage { return "Folder" }
        return "Document"
    }
}

/// User names for the owner column. Looked up once per user id.
private enum OwnerNames {
    private static let lock = NSLock()
    private static var cache: [uid_t: String] = [:]

    static func name(for uid: uid_t) -> String {
        lock.lock()
        defer { lock.unlock() }
        if let cached = cache[uid] { return cached }
        var entry = passwd()
        var result: UnsafeMutablePointer<passwd>?
        var buffer = [CChar](repeating: 0, count: 1024)
        let name: String
        if getpwuid_r(uid, &entry, &buffer, buffer.count, &result) == 0, result != nil {
            name = String(cString: entry.pw_name)
        } else {
            name = String(uid)
        }
        cache[uid] = name
        return name
    }
}
