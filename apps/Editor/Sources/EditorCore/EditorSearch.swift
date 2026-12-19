import Foundation

public enum EditorSearchService {
    /// Returns case-insensitive literal match ranges in UTF-16 coordinates.
    public static func matchRanges(in text: String, query: String) -> [NSRange] {
        guard !query.isEmpty, !text.isEmpty else { return [] }
        let ns = text as NSString
        let fullLength = ns.length
        var ranges: [NSRange] = []
        var searchRange = NSRange(location: 0, length: fullLength)

        while searchRange.location < fullLength {
            let found = ns.range(of: query, options: [.caseInsensitive], range: searchRange)
            if found.location == NSNotFound { break }
            ranges.append(found)
            let nextLoc = found.location + max(1, found.length)
            searchRange = NSRange(location: nextLoc, length: fullLength - nextLoc)
        }
        return ranges
    }

    /// Replaces the single match at `matchIndex` (normalized modulo match count) and returns updated text/indices.
    public static func replaceMatch(
        in text: String,
        query: String,
        replacement: String,
        matchIndex: Int
    ) -> (text: String, nextMatchIndex: Int, remainingCount: Int)? {
        let ranges = matchRanges(in: text, query: query)
        guard !ranges.isEmpty else { return nil }
        let idx = ((matchIndex % ranges.count) + ranges.count) % ranges.count
        let target = ranges[idx]

        let mutable = NSMutableString(string: text)
        mutable.replaceCharacters(in: target, with: replacement)
        let updated = mutable as String
        let remaining = matchRanges(in: updated, query: query).count
        let nextIdx = remaining == 0 ? 0 : idx % remaining
        return (updated, nextIdx, remaining)
    }

    /// Replaces all case-insensitive literal matches from back to front (safe when replacement contains query).
    public static func replaceAll(
        in text: String,
        query: String,
        replacement: String
    ) -> (text: String, count: Int) {
        let ranges = matchRanges(in: text, query: query)
        guard !ranges.isEmpty else { return (text, 0) }
        let mutable = NSMutableString(string: text)
        for range in ranges.reversed() {
            mutable.replaceCharacters(in: range, with: replacement)
        }
        return (mutable as String, ranges.count)
    }
}
