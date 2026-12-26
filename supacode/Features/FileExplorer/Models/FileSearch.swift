import Foundation

/// The files a query finds.
nonisolated struct FileSearch: Equatable, Sendable {
  /// More rows than this help nobody and only cost time.
  static let limit = 1_000

  /// Changed files first, at most `limit`.
  let paths: [String]
  /// How many match, shown or not.
  let count: Int

  /// Matches the name, or the whole path once the query has a slash. `nil` when cancelled.
  @concurrent
  static func run(_ query: String, changed: [String], files: [String]) async -> FileSearch? {
    let searchesPath = query.contains("/")
    func matches(_ path: String) -> Bool {
      let text =
        searchesPath ? path[...] : path[(path.lastIndex(of: "/").map(path.index(after:)) ?? path.startIndex)...]
      return text.localizedCaseInsensitiveContains(query)
    }
    let known = Set(changed)
    var paths: [String] = []
    var count = 0
    for (list, isChanged) in [(changed, true), (files, false)] {
      for path in list {
        guard !Task.isCancelled else { return nil }
        guard isChanged || !known.contains(path), matches(path) else { continue }
        count += 1
        if paths.count < limit { paths.append(path) }
      }
    }
    return FileSearch(paths: paths, count: count)
  }
}
