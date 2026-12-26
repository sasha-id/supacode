import Foundation

/// Files dragged onto the tree: moved within the worktree, copied from anywhere else.
nonisolated struct FileDrop: Equatable, Sendable {
  let sources: [URL]
  let root: URL
  private let rootPath: String
  /// Links in the folders are followed, so one that leads out of the worktree counts as outside.
  private let parents: Set<String>
  private let paths: [String]

  init(sources: [URL], root: URL) {
    self.sources = sources
    self.root = root
    rootPath = Self.path(of: root)
    let folders = sources.map { Self.path(of: $0.deletingLastPathComponent()) }
    parents = Set(folders)
    paths = zip(folders, sources).map { $0 + "/" + $1.lastPathComponent }
  }

  /// What a drop into `directory` does, or `nil` when it does nothing. `canMove` is false while Option is held.
  func operation(into directory: String, canMove: Bool, canCopy: Bool) -> FileTransferOperation? {
    let target = Self.path(of: FileExplorerFeature.url(for: directory, root: root))
    guard !sources.isEmpty, !paths.contains(where: { Self.isPath(target, atOrUnder: $0) }) else { return nil }
    if canMove, parents.union([target]).allSatisfy({ Self.isPath($0, atOrUnder: rootPath) }) {
      return parents.contains(target) ? nil : .move
    }
    return canCopy ? .copy : nil
  }

  private static func path(of folder: URL) -> String {
    FileExplorerFeature.slashFreePath(folder.resolvingSymlinksInPath())
  }

  private static func isPath(_ path: String, atOrUnder ancestor: String) -> Bool {
    path == ancestor || path.hasPrefix(ancestor + "/")
  }
}
