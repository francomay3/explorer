import Foundation
import UniformTypeIdentifiers

public struct AdvancedSearchRequest: Equatable {
    public var query: String
    public var regex: Bool
    public var root: URL
    public var searchSubdirectories: Bool
    public var include: String
    public var exclude: String
    public var hiddenDirectories: Bool
    public var systemDirectories: Bool
    public var searchInsideFiles: Bool

    public init(
        query: String,
        regex: Bool,
        root: URL,
        searchSubdirectories: Bool,
        include: String,
        exclude: String,
        hiddenDirectories: Bool,
        systemDirectories: Bool,
        searchInsideFiles: Bool
    ) {
        self.query = query
        self.regex = regex
        self.root = root
        self.searchSubdirectories = searchSubdirectories
        self.include = include
        self.exclude = exclude
        self.hiddenDirectories = hiddenDirectories
        self.systemDirectories = systemDirectories
        self.searchInsideFiles = searchInsideFiles
    }
}

/// `/System`, `/bin`, `/sbin`, `/usr`, `/private`, `/dev`, `/Library`, and everything inside them.
public enum SystemLocations {
    public static let roots = ["/System", "/bin", "/sbin", "/usr", "/private", "/dev", "/Library"]

    public static func contains(_ url: URL) -> Bool {
        let path = url.resolvingSymlinksInPath().path
        return roots.contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    /// The chosen root is always searched, including its contents when that root is already a system location.
    /// Paths are resolved first so `/var`, which points at `/private/var`, is not thrown out.
    public static func skips(_ url: URL, searchingFrom root: URL) -> Bool {
        let item = url.resolvingSymlinksInPath()
        let start = root.resolvingSymlinksInPath()
        guard contains(item) else { return false }
        if contains(start), Paths.contains(directory: start, url: item) { return false }
        return true
    }
}

/// Include and exclude patterns for a walk below the root.
public enum SearchPatterns {
    public static func keepsFile(relativePath: String, name: String, include: String, exclude: String) -> Bool {
        if excluded(relativePath: relativePath, name: name, patterns: exclude) { return false }
        let wanted = tokens(include)
        if wanted.isEmpty { return true }
        return wanted.contains { matches($0, relativePath: relativePath, name: name) }
    }

    /// An excluded directory is not entered. An include pattern does not stop the walk.
    public static func blocksDirectory(relativePath: String, name: String, exclude: String) -> Bool {
        excluded(relativePath: relativePath, name: name, patterns: exclude)
    }

    private static func excluded(relativePath: String, name: String, patterns: String) -> Bool {
        tokens(patterns).contains { matches($0, relativePath: relativePath, name: name) }
    }

    private enum Token {
        case ext(String)
        case glob(NSRegularExpression)
    }

    private static func tokens(_ raw: String) -> [Token] {
        raw.split(separator: ",").compactMap { piece in
            let text = piece.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { return nil }
            // `.ts` is an extension. A slash or a star makes it a path glob.
            if text.hasPrefix("."), !text.contains("/"), !text.contains("*") {
                return .ext(String(text.dropFirst()).lowercased())
            }
            let pattern = glob(text)
            guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
                return nil
            }
            return .glob(expression)
        }
    }

    private static func matches(_ token: Token, relativePath: String, name: String) -> Bool {
        switch token {
        case let .ext(ext):
            return (name as NSString).pathExtension.lowercased() == ext
        case let .glob(expression):
            let subject = relativePath as NSString
            let range = NSRange(location: 0, length: subject.length)
            return expression.firstMatch(in: relativePath, options: [], range: range) != nil
        }
    }

    /// `*` is one path component. `**` is any depth, including none, so `src/**/include` matches `src/include`.
    private static func glob(_ pattern: String) -> String {
        let chars = Array(pattern)
        var out = "^"
        var index = 0
        while index < chars.count {
            if chars[index] == "*", index + 1 < chars.count, chars[index + 1] == "*" {
                let atEdge = index == 0 || chars[index - 1] == "/"
                let after = index + 2
                let slashAfter = after < chars.count && chars[after] == "/"
                if atEdge && (after == chars.count || slashAfter) {
                    out += "(?:[^/]+/)*"
                    index += 2
                    if slashAfter { index += 1 }
                    continue
                }
                out += ".*"
                index += 2
                continue
            }
            if chars[index] == "*" {
                out += "[^/]*"
                index += 1
                continue
            }
            out += NSRegularExpression.escapedPattern(for: String(chars[index]))
            index += 1
        }
        out += "$"
        return out
    }
}

/// Text the preview would show, read far enough to find a match past the first screen.
enum SearchFileText {
    static let maxBytes = 1024 * 1024
    private static let extra: Set<String> = [
        "md", "markdown", "yaml", "yml", "toml", "log", "csv", "json", "sh", "zsh", "txt",
    ]
    private static let archives: Set<String> = [
        "zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "dmg", "iso",
    ]

    static func read(_ url: URL) -> String? {
        let ext = url.pathExtension.lowercased()
        if archives.contains(ext) { return nil }
        let type = ext.isEmpty ? nil : UTType(filenameExtension: ext)
        // The preview shows images, PDFs, audio, and video itself, and it does not treat RTF as text.
        if let type, type.conforms(to: .rtf) || skips(type) { return nil }
        let knownText = extra.contains(ext) || (type?.conforms(to: .text) ?? false)
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maxBytes) else { return nil }
        return decode(data, strict: !knownText)
    }

    static func contains(_ query: String, regex: NSRegularExpression?, in text: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        if let regex {
            let subject = text as NSString
            let range = NSRange(location: 0, length: subject.length)
            return regex.firstMatch(in: text, options: [], range: range) != nil
        }
        return text.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    private static func skips(_ type: UTType) -> Bool {
        type.conforms(to: .image) || type.conforms(to: .pdf) || type.conforms(to: .audio)
            || type.conforms(to: .movie) || type.conforms(to: .video)
    }

    /// `strict` is for files we only guess are text: a NUL byte or invalid UTF-8 means binary.
    private static func decode(_ data: Data, strict: Bool) -> String? {
        if data.isEmpty { return "" }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16)
        }
        if strict, data.contains(0) { return nil }
        for cut in 0...min(3, max(0, data.count - 1)) {
            if let text = String(data: data.dropLast(cut), encoding: .utf8) { return text }
        }
        if strict { return nil }
        return String(data: data, encoding: .utf16) ?? String(data: data, encoding: .isoLatin1)
    }
}

/// Walks from a root and reports each matching file. `stop` ends the walk and keeps what was already reported.
public final class AdvancedSearch {
    private let queue = DispatchQueue(label: "explorer.advanced-search", qos: .userInitiated)
    private let lock = NSLock()
    private var stopped = false

    public init() {}

    /// Tests pause the parallel count here so a match can arrive before the total is known.
    public var beforeCountWalk: (() -> Void)?

    public static func isValid(_ request: AdvancedSearchRequest) -> Bool {
        let query = request.query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !request.regex || query.isEmpty { return true }
        return (try? NSRegularExpression(pattern: query, options: [.caseInsensitive])) != nil
    }

    public func stop() {
        lock.lock()
        stopped = true
        lock.unlock()
    }

    public func start(
        _ request: AdvancedSearchRequest,
        counts: SearchCountIndex,
        onProgress: @escaping (Int) -> Void,
        onMatch: @escaping (FileItem) -> Void,
        onFinish: @escaping () -> Void
    ) {
        lock.lock()
        stopped = false
        lock.unlock()
        let ready = counts.countForSearch(request, refresh: { trustAnyAge in
            AdvancedSearch().collectCounts(request, cachedChild: { url in
                counts.cachedChild(url, request: request, trustAnyAge: trustAnyAge)
            }, honorStop: false)
        })
        let progress = SearchProgress()
        let publish: (Int) -> Void = { percent in
            DispatchQueue.main.async { onProgress(percent) }
        }
        if let ready, let percent = progress.noteTotal(ready) {
            publish(percent)
        }
        queue.async { [weak self] in
            guard let self else { return }
            if self.isStopped {
                progress.markFinished()
                DispatchQueue.main.async { onFinish() }
                return
            }
            var checked = 0
            if let percent = progress.noteChecked(checked) {
                publish(percent)
            }
            self.run(request, onFileChecked: {
                checked += 1
                if let percent = progress.noteChecked(checked) {
                    publish(percent)
                }
            }, onMatch: { item in
                DispatchQueue.main.async { onMatch(item) }
            })
            progress.markFinished()
            DispatchQueue.main.async { onFinish() }
        }
        guard ready == nil else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            self.beforeCountWalk?()
            guard !self.isStopped else { return }
            guard let total = self.recount(request, counts: counts) else { return }
            if let percent = progress.noteTotal(total) {
                publish(percent)
            }
        }
    }

    /// Files the search would check. The walk enters the same directories and does not read file contents.
    public func fileCount(_ request: AdvancedSearchRequest) -> Int {
        let key = FolderSizeIndex.cacheKey(for: request.root)
        return collectCounts(request, cachedChild: { _ in nil }, honorStop: true)?[key] ?? 0
    }

    /// File totals for the root and every folder the walk had to measure. `nil` when the walk was stopped.
    public func collectCounts(
        _ request: AdvancedSearchRequest,
        cachedChild: (URL) -> Int?,
        honorStop: Bool
    ) -> [String: Int]? {
        guard Self.isValid(request) else { return nil }
        let root = request.root.standardized
        var folders: [String: Int] = [:]
        func measure(_ directory: URL) -> Int? {
            if honorStop, isStopped { return nil }
            let ignore = IgnoreRules.load(for: directory)
            let children = (try? DirectoryScanner.children(of: directory)) ?? []
            let ordered = children.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            var total = 0
            for item in ordered {
                if honorStop, isStopped { return nil }
                let listed = directory.appendingPathComponent(item.name)
                guard let plan = Self.disposition(of: item, listed: listed, ignore: ignore, request: request, root: root) else {
                    continue
                }
                if plan.enter {
                    if let cached = cachedChild(item.url) {
                        total += cached
                    } else if let sub = measure(item.url) {
                        total += sub
                    } else {
                        return nil
                    }
                }
                if plan.check, !item.opensAsFolder {
                    total += 1
                }
            }
            folders[FolderSizeIndex.cacheKey(for: directory)] = total
            return total
        }
        guard measure(root) != nil else { return nil }
        return folders
    }

    /// A stored total younger than 7 days, otherwise a recount that is stored.
    public func resolvedFileCount(_ request: AdvancedSearchRequest, counts: SearchCountIndex) -> Int? {
        if let stored = counts.countForSearch(request, refresh: { trustAnyAge in
            AdvancedSearch().collectCounts(request, cachedChild: { url in
                counts.cachedChild(url, request: request, trustAnyAge: trustAnyAge)
            }, honorStop: false)
        }) {
            return stored
        }
        return recount(request, counts: counts)
    }

    /// Counts this folder again. Children younger than 7 days are reused. `nil` when the walk was stopped.
    private func recount(_ request: AdvancedSearchRequest, counts: SearchCountIndex) -> Int? {
        guard let measured = collectCounts(request, cachedChild: { url in
            counts.cachedChild(url, request: request, trustAnyAge: false)
        }, honorStop: true) else { return nil }
        counts.store(request, folders: measured)
        return measured[FolderSizeIndex.cacheKey(for: request.root)] ?? 0
    }

    public func run(_ request: AdvancedSearchRequest, onMatch: (FileItem) -> Void) {
        run(request, onFileChecked: nil, onMatch: onMatch)
    }

    private func run(
        _ request: AdvancedSearchRequest,
        onFileChecked: (() -> Void)?,
        onMatch: (FileItem) -> Void
    ) {
        guard Self.isValid(request) else { return }
        let query = request.query.trimmingCharacters(in: .whitespacesAndNewlines)
        let expression = request.regex && !query.isEmpty
            ? try? NSRegularExpression(pattern: query, options: [.caseInsensitive])
            : nil
        visit(request) { item in
            let file = !item.opensAsFolder
            if ItemFilter.matches(item, query: query, regex: expression) {
                onMatch(item)
                if file { onFileChecked?() }
                return
            }
            if request.searchInsideFiles, file,
               let text = SearchFileText.read(item.url),
               SearchFileText.contains(query, regex: expression, in: text) {
                onMatch(item)
            }
            if file { onFileChecked?() }
        }
    }

    /// Items that reach a name or content check, after ignore, hidden, system, include, and exclude.
    private func visit(_ request: AdvancedSearchRequest, _ body: (FileItem) -> Void) {
        let root = request.root.standardized
        var pending = [root]
        while let directory = pending.popLast() {
            if isStopped { return }
            let ignore = IgnoreRules.load(for: directory)
            let children = (try? DirectoryScanner.children(of: directory)) ?? []
            let ordered = children.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            for item in ordered {
                if isStopped { return }
                // The listed URL can resolve `/var` to `/private/var`, which would miss rules stored on the path we opened.
                let listed = directory.appendingPathComponent(item.name)
                guard let plan = Self.disposition(of: item, listed: listed, ignore: ignore, request: request, root: root) else {
                    continue
                }
                if plan.enter {
                    pending.append(item.url)
                }
                if plan.check {
                    body(item)
                }
            }
        }
    }

    /// `enter` walks a real directory. `check` counts the item or tests it for a match. `nil` skips it.
    private static func disposition(
        of item: FileItem,
        listed: URL,
        ignore: IgnoreRules,
        request: AdvancedSearchRequest,
        root: URL
    ) -> (enter: Bool, check: Bool)? {
        if ignore.ignores(listed, isDirectory: item.isDirectory) { return nil }
        if !request.systemDirectories, SystemLocations.skips(item.url, searchingFrom: root) { return nil }
        if !request.hiddenDirectories, item.opensAsFolder, item.isHidden || item.name.hasPrefix(".") { return nil }
        let relative = displayPath(of: item.url, root: root)
        let excluded = request.searchSubdirectories
            && SearchPatterns.blocksDirectory(relativePath: relative, name: item.name, exclude: request.exclude)
        let enter = item.opensAsFolder && !item.isSymbolicLink && request.searchSubdirectories && !excluded
        if excluded { return (enter, false) }
        if request.searchSubdirectories,
           !SearchPatterns.keepsFile(relativePath: relative, name: item.name, include: request.include, exclude: request.exclude) {
            return (enter, false)
        }
        return (enter, true)
    }

    private var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    public static func displayPath(of url: URL, root: URL) -> String {
        let base = root.resolvingSymlinksInPath().standardized.path
        let path = url.resolvingSymlinksInPath().standardized.path
        if base == "/" { return String(path.dropFirst()) }
        guard path.hasPrefix(base + "/") else { return url.lastPathComponent }
        return String(path.dropFirst(base.count + 1))
    }
}

/// Files checked against a total that may arrive while the search is already running.
private final class SearchProgress {
    private let lock = NSLock()
    private var total: Int?
    private var checked = 0
    private var finished = false
    private var reported = -1

    func noteTotal(_ total: Int) -> Int? {
        lock.lock()
        defer { lock.unlock() }
        self.total = total
        return publishLocked()
    }

    func noteChecked(_ checked: Int) -> Int? {
        lock.lock()
        defer { lock.unlock() }
        self.checked = checked
        return publishLocked()
    }

    func markFinished() {
        lock.lock()
        finished = true
        lock.unlock()
    }

    private func publishLocked() -> Int? {
        guard !finished, let total else { return nil }
        let percent = total == 0 ? 0 : min(100, checked * 100 / total)
        if percent == reported { return nil }
        reported = percent
        return percent
    }
}
