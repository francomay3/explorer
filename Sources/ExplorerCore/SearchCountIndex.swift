import Foundation

public struct SearchCountKey: Hashable {
    public var path: String
    public var rules: String

    public init(path: String, rules: String) {
        self.path = path
        self.rules = rules
    }
}

public struct SearchCountRecord: Equatable {
    public let count: Int
    public let computedAt: Date

    public init(count: Int, computedAt: Date) {
        self.count = count
        self.computedAt = computedAt
    }
}

/// Stored file counts for advanced search, one row per folder and rule set.
///
/// A count younger than 7 days is ready to show. Within 15 minutes it is left alone.
/// Until 7 days the stored count is shown and a background pass re-lists the folder,
/// reusing each cached child however old. That refreshed number is what the next search uses.
/// A missing count, or one older than 7 days, is not ready: the search recounts it and
/// shows a percent only after that walk finishes.
public final class SearchCountIndex {
    public var performsWorkInline = false
    public var now: () -> Date = { Date() }

    private struct Stored {
        var count: Int
        var computedAt: Date
    }

    private let database: SearchCountDatabase?
    private let lock = NSLock()
    private var records: [SearchCountKey: Stored] = [:]
    private var refreshing: Set<SearchCountKey> = []

    public init(databaseURL: URL) {
        let folder = databaseURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let database = SearchCountDatabase(url: databaseURL)
        self.database = database
        if let database {
            records = database.loadAll().mapValues { Stored(count: $0.count, computedAt: $0.computedAt) }
        }
    }

    public static func defaultDatabaseURL() -> URL {
        FolderSizeIndex.defaultDatabaseURL()
            .deletingLastPathComponent()
            .appendingPathComponent("search-counts.sqlite")
    }

    /// Rules that change which files a folder contributes. Include and exclude are relative to the search root,
    /// and they are ignored when subdirectories are off, so those are part of the key too.
    public static func rulesKey(for request: AdvancedSearchRequest) -> String {
        let root = FolderSizeIndex.cacheKey(for: request.root)
        let subdirs = request.searchSubdirectories
        let include = subdirs ? request.include : ""
        let exclude = subdirs ? request.exclude : ""
        let fields = [
            root,
            include,
            exclude,
            request.hiddenDirectories ? "1" : "0",
            request.systemDirectories ? "1" : "0",
            subdirs ? "1" : "0",
        ]
        return fields.map { "\($0.utf8.count):\($0)" }.joined(separator: "|")
    }

    public static func storageKey(for url: URL, request: AdvancedSearchRequest) -> SearchCountKey {
        SearchCountKey(path: FolderSizeIndex.cacheKey(for: url), rules: rulesKey(for: request))
    }

    public func storedCount(for request: AdvancedSearchRequest) -> Int? {
        record(for: request.root, request: request)?.count
    }

    /// A stored total younger than 7 days. Older totals have to be counted again.
    public func readyCount(for request: AdvancedSearchRequest) -> Int? {
        guard let stored = record(for: request.root, request: request) else { return nil }
        guard now().timeIntervalSince(stored.computedAt) < FolderSizePolicy.staleAfter else { return nil }
        return stored.count
    }

    public func record(for url: URL, request: AdvancedSearchRequest) -> SearchCountRecord? {
        let key = Self.storageKey(for: url, request: request)
        lock.lock()
        let stored = records[key]
        lock.unlock()
        guard let stored else { return nil }
        return SearchCountRecord(count: stored.count, computedAt: stored.computedAt)
    }

    public func remember(url: URL, request: AdvancedSearchRequest, count: Int, computedAt: Date? = nil) {
        let stamp = computedAt ?? now()
        let key = Self.storageKey(for: url, request: request)
        write([key: Stored(count: count, computedAt: stamp)])
    }

    /// A cached child total for this same rule set. `trustAnyAge` reuses it however old; otherwise only within 7 days.
    public func cachedChild(_ url: URL, request: AdvancedSearchRequest, trustAnyAge: Bool) -> Int? {
        let key = Self.storageKey(for: url, request: request)
        lock.lock()
        let stored = records[key]
        lock.unlock()
        guard let stored else { return nil }
        if trustAnyAge { return stored.count }
        if now().timeIntervalSince(stored.computedAt) < FolderSizePolicy.staleAfter {
            return stored.count
        }
        return nil
    }

    /// The count to show now. A total younger than 7 days is returned as stored.
    /// From 15 minutes until 7 days a background pass refreshes it for the next search.
    /// `nil` means nothing usable is stored, so the caller counts and then `store`.
    public func countForSearch(
        _ request: AdvancedSearchRequest,
        refresh: @escaping (_ trustAnyAge: Bool) -> [String: Int]?
    ) -> Int? {
        let key = Self.storageKey(for: request.root, request: request)
        lock.lock()
        let stored = records[key]
        lock.unlock()
        guard let stored else { return nil }
        let count = stored.count
        switch FolderSizePolicy.phase(age: now().timeIntervalSince(stored.computedAt)) {
        case .fresh:
            return count
        case .revalidating:
            scheduleRefresh(key: key, trustAnyAge: true, refresh: refresh)
            return count
        case .stale:
            return nil
        }
    }

    public func store(_ request: AdvancedSearchRequest, folders: [String: Int]) {
        let rules = Self.rulesKey(for: request)
        let stamp = now()
        var saving: [SearchCountKey: Stored] = [:]
        for (path, count) in folders {
            saving[SearchCountKey(path: path, rules: rules)] = Stored(count: count, computedAt: stamp)
        }
        write(saving)
    }

    private func scheduleRefresh(
        key: SearchCountKey,
        trustAnyAge: Bool,
        refresh: @escaping (_ trustAnyAge: Bool) -> [String: Int]?
    ) {
        lock.lock()
        if refreshing.contains(key) {
            lock.unlock()
            return
        }
        refreshing.insert(key)
        lock.unlock()
        let run = { [weak self] in
            let folders = refresh(trustAnyAge)
            guard let self else { return }
            if let folders {
                let rules = key.rules
                let stamp = self.now()
                var saving: [SearchCountKey: Stored] = [:]
                for (path, count) in folders {
                    saving[SearchCountKey(path: path, rules: rules)] = Stored(count: count, computedAt: stamp)
                }
                self.write(saving)
            }
            self.lock.lock()
            self.refreshing.remove(key)
            self.lock.unlock()
        }
        if performsWorkInline {
            run()
        } else {
            DispatchQueue.global(qos: .utility).async(execute: run)
        }
    }

    private func write(_ rows: [SearchCountKey: Stored]) {
        guard !rows.isEmpty else { return }
        lock.lock()
        for (key, stored) in rows {
            records[key] = stored
        }
        lock.unlock()
        database?.save(rows.map { (key: $0.key, record: SearchCountRecord(count: $0.value.count, computedAt: $0.value.computedAt)) })
    }
}
