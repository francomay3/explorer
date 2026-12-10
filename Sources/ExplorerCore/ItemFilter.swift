import Foundation

/// Keeps items in the open folder whose names match a query. It does not look in subfolders.
public struct ItemFilter: Equatable {
    public var items: [FileItem]
    public var invalidPattern: Bool

    public static func filter(_ items: [FileItem], query rawQuery: String, regex: Bool) -> ItemFilter {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty {
            return ItemFilter(items: items, invalidPattern: false)
        }
        if regex {
            guard let expression = try? NSRegularExpression(pattern: query, options: [.caseInsensitive]) else {
                return ItemFilter(items: [], invalidPattern: true)
            }
            return ItemFilter(items: items.filter { matches($0, query: query, regex: expression) }, invalidPattern: false)
        }
        return ItemFilter(items: items.filter { matches($0, query: query, regex: nil) }, invalidPattern: false)
    }

    /// `regex` nil is a plain, case-insensitive name match. An empty query matches every name.
    public static func matches(_ item: FileItem, query rawQuery: String, regex: NSRegularExpression?) -> Bool {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty { return true }
        if let regex {
            let name = item.name as NSString
            let range = NSRange(location: 0, length: name.length)
            return regex.firstMatch(in: item.name, options: [], range: range) != nil
        }
        return item.name.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            || item.displayName.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }
}
