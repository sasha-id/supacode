import Foundation

/// The files a query finds.
nonisolated struct FileSearch: Equatable, Sendable {
  /// More rows than this help nobody and only cost time.
  static let limit = 1_000

  /// Changed files first, at most `limit`.
  let paths: [String]
  /// How many match, shown or not.
  let count: Int

  /// Matches the name, or the whole path once the query has a slash.
  @concurrent
  static func run(_ query: String, changed: [String], files: [String]) async -> FileSearch {
    let searchesPath = query.contains("/")
    func matches(_ path: String) -> Bool {
      let text =
        searchesPath ? path[...] : path[(path.lastIndex(of: "/").map(path.index(after:)) ?? path.startIndex)...]
      return text.localizedCaseInsensitiveContains(query)
    }
    let known = Set(changed)
    let found = changed.filter(matches) + files.filter { !known.contains($0) && matches($0) }
    return FileSearch(paths: Array(found.prefix(limit)), count: found.count)
  }
}
