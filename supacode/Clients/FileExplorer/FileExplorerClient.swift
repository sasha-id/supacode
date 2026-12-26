import ComposableArchitecture
import Foundation
import SupacodeSettingsShared

/// Filesystem reads for the files inspector. Every closure hops off the main
/// actor: listing and sorting a large directory must never block the UI.
struct FileExplorerClient: Sendable {
  /// Lists `directory` non-recursively: dotfiles included, `.git` excluded,
  /// sorted directories-first then Finder-like, capped at `limit`.
  var list: @Sendable (_ directory: URL, _ limit: Int) async throws(FileExplorerListingError) -> FileExplorerListing
  /// Every tracked and new file below the root of a git worktree, by relative path, without ignored ones.
  var allFiles: @Sendable (_ root: URL) async -> [String]
  /// Content-modification dates of `directories`, skipping entries that fail
  /// to stat. Directory mtime moves on entry create/delete/rename, which is
  /// all the tree renders, so this drives the staleness sweep.
  var modificationDates: @Sendable (_ directories: [URL]) async -> [URL: Date]
  /// The subset of `names` that already exist in `directory`, so a move or
  /// paste can ask the user before overwriting.
  var existingNames: @Sendable (_ directory: URL, _ names: [String]) async -> Set<String>
  /// Moves or copies `source` into `directory` under `name`, resolving a name
  /// collision per `policy`.
  var transfer:
    @Sendable (
      _ source: URL, _ directory: URL, _ name: String,
      _ operation: FileTransferOperation, _ policy: FileConflictPolicy
    ) async throws -> Void
  /// Renames `source` to `newName` in place, throwing on a collision.
  var rename: @Sendable (_ source: URL, _ newName: String) async throws -> Void
  /// Moves `url` to the system Trash, recoverable by the user.
  var moveToTrash: @Sendable (_ url: URL) async throws -> Void
  /// Creates an empty file or folder in `directory` under a free name derived
  /// from `name`, returning the name it landed on.
  var createItem: @Sendable (_ directory: URL, _ name: String, _ isDirectory: Bool) async throws -> String
}

/// Whether a file transfer relocates the source or duplicates it.
nonisolated enum FileTransferOperation: Equatable, Sendable {
  case move
  case copy
}

/// How a transfer resolves an existing item at the destination name.
nonisolated enum FileConflictPolicy: Equatable, Sendable {
  /// Throw if the name is already taken. The caller passes this only after a
  /// collision check, so it also backstops a name that appeared since.
  case abort
  /// Take the place of the existing item, which goes to the Trash.
  case overwrite
  /// Land under a Finder-style " copy" name instead.
  case keepBoth
}

nonisolated struct FileTransferError: LocalizedError {
  let errorDescription: String?
}

extension FileExplorerClient: DependencyKey {
  static let liveValue = FileExplorerClient(
    list: { directory, limit throws(FileExplorerListingError) in
      do {
        return try await Task.detached(priority: .userInitiated) {
          try listDirectory(at: directory, limit: limit)
        }.value
      } catch {
        guard let listingError = error as? FileExplorerListingError else {
          logger.warning("Untyped listing error folded to unreadable: \(error)")
          throw .unreadable
        }
        throw listingError
      }
    },
    allFiles: { root in
      do {
        let arguments = [
          "git", "-C", root.path(percentEncoded: false), "--no-optional-locks",
          "ls-files", "--cached", "--others", "--exclude-standard", "--deduplicate", "-z",
        ]
        let output = try await ShellClient.live.runData(URL(filePath: "/usr/bin/env"), arguments, nil)
        return output.split(separator: 0).compactMap { bytes in
          // A nested repository ends in a slash. A name that is not UTF-8 is left out, never altered.
          String(validating: bytes.last == UInt8(ascii: "/") ? bytes.dropLast() : bytes, as: UTF8.self)
        }
      } catch {
        logger.warning("Listing all files failed: \(error.localizedDescription)")
        return []
      }
    },
    modificationDates: { directories in
      await Task.detached(priority: .utility) {
        contentModificationDates(of: directories)
      }.value
    },
    existingNames: { directory, names in
      // A stat failure reads as "absent" here; the transfer's own throw is the
      // real overwrite guard, so a false negative only skips the prompt.
      await Task.detached(priority: .userInitiated) {
        var present: Set<String> = []
        for name in names
        where FileManager.default.fileExists(atPath: directory.appending(path: name).path(percentEncoded: false)) {
          present.insert(name)
        }
        return present
      }.value
    },
    transfer: { source, directory, name, operation, policy in
      try await Task.detached(priority: .userInitiated) {
        try performTransfer(source: source, directory: directory, name: name, operation: operation, policy: policy)
      }.value
    },
    rename: { source, newName in
      try await Task.detached(priority: .userInitiated) { try renameItem(at: source, to: newName) }.value
    },
    moveToTrash: { url in
      try await Task.detached(priority: .userInitiated) {
        _ = try trash(url)
      }.value
    },
    createItem: { directory, name, isDirectory in
      try await Task.detached(priority: .userInitiated) {
        let manager = FileManager.default
        let finalName = uniqueName(for: name) {
          manager.fileExists(atPath: directory.appending(path: $0).path(percentEncoded: false))
        }
        let path = directory.appending(path: finalName, directoryHint: isDirectory ? .isDirectory : .notDirectory)
        if isDirectory {
          try manager.createDirectory(at: path, withIntermediateDirectories: false)
        } else {
          // Exclusive atomic create so a racing second create throws instead of
          // truncating the file that just appeared.
          try Data().write(to: path, options: .withoutOverwriting)
        }
        return finalName
      }.value
    }
  )

  /// Benign defaults so fixtures with fake paths keep working; tests that
  /// exercise listing override explicitly.
  static let testValue = FileExplorerClient(
    list: { _, _ in FileExplorerListing(entries: [], totalCount: 0, modificationDate: nil) },
    allFiles: { _ in [] },
    modificationDates: { _ in [:] },
    existingNames: { _, _ in [] },
    transfer: { _, _, _, _, _ in },
    rename: { _, _ in },
    moveToTrash: { _ in },
    createItem: { _, name, _ in name }
  )
}

extension DependencyValues {
  var fileExplorerClient: FileExplorerClient {
    get { self[FileExplorerClient.self] }
    set { self[FileExplorerClient.self] = newValue }
  }
}

extension FileExplorerClient {
  nonisolated private static let logger = SupaLogger("FileExplorer")

  nonisolated static func listDirectory(at directory: URL, limit: Int) throws -> FileExplorerListing {
    // Defense in depth: a negative cap would trap in `removeSubrange`.
    let limit = max(0, limit)
    let modificationDate = contentModificationDates(of: [directory])[directory]
    let contents: [URL]
    do {
      // `contentsOfDirectory(at:)` throws ENOTDIR on a symlinked directory: it
      // does not follow the final link. Resolve it so a linked folder lists its
      // target; entries stay name-keyed under the original path downstream.
      contents = try FileManager.default.contentsOfDirectory(
        at: directory.resolvingSymlinksInPath(),
        includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
        options: []
      )
    } catch {
      throw listingError(from: error)
    }
    var entries: [FileExplorerEntry] = []
    entries.reserveCapacity(contents.count)
    for url in contents {
      let name = url.lastPathComponent
      guard name != ".git" else { continue }
      let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
      // A stat failure for a just-enumerated entry is rare; it degrades to a
      // plain, non-expandable row, so log rather than hide it.
      if values == nil {
        logger.warning("Unreadable resource values for \(name); rendering it as a plain file.")
      }
      let isSymbolicLink = values?.isSymbolicLink ?? false
      entries.append(
        FileExplorerEntry(
          name: name,
          isDirectory: isDirectory(url, resolvedValues: values, isSymbolicLink: isSymbolicLink),
          isSymbolicLink: isSymbolicLink
        )
      )
    }
    entries.sort { lhs, rhs in
      if lhs.isDirectory != rhs.isDirectory {
        return lhs.isDirectory
      }
      return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
    }
    let totalCount = entries.count
    if entries.count > limit {
      entries.removeSubrange(limit...)
    }
    return FileExplorerListing(entries: entries, totalCount: totalCount, modificationDate: modificationDate)
  }

  nonisolated static func contentModificationDates(of directories: [URL]) -> [URL: Date] {
    var dates: [URL: Date] = [:]
    dates.reserveCapacity(directories.count)
    for url in directories {
      // Stat the symlink target (its mtime moves on a content edit, the link's
      // own does not), keyed by the original url so the sweep and the listing
      // compare the same mtime. Tradeoff: re-pointing a link to a same-mtime
      // target is missed until a manual re-expand. URLs memoize resource values
      // per instance; drop the cache so repeated sweeps see fresh mtimes.
      var resolved = url.resolvingSymlinksInPath()
      resolved.removeCachedResourceValue(forKey: .contentModificationDateKey)
      guard
        let values = try? resolved.resourceValues(forKeys: [.contentModificationDateKey]),
        let date = values.contentModificationDate
      else { continue }
      dates[url] = date
    }
    return dates
  }

  /// A symlink's own `isDirectory` is false; resolve it so a link to a
  /// directory still renders as an expandable row.
  private nonisolated static func isDirectory(
    _ url: URL,
    resolvedValues: URLResourceValues?,
    isSymbolicLink: Bool
  ) -> Bool {
    guard isSymbolicLink else {
      return resolvedValues?.isDirectory ?? false
    }
    var resolvedIsDirectory: ObjCBool = false
    let resolvedPath = url.resolvingSymlinksInPath().path(percentEncoded: false)
    guard FileManager.default.fileExists(atPath: resolvedPath, isDirectory: &resolvedIsDirectory) else {
      return false
    }
    return resolvedIsDirectory.boolValue
  }

  /// Moves or copies `source` to the name that `policy` gives it in `directory`. A copy is
  /// written under a temporary name and takes its own once it is whole; what it replaces goes
  /// to `trash`. A failure leaves both sides as they were.
  nonisolated static func performTransfer(
    source: URL,
    directory: URL,
    name: String,
    operation: FileTransferOperation,
    policy: FileConflictPolicy,
    trash: (URL) throws -> URL? = FileExplorerClient.trash
  ) throws {
    let manager = FileManager.default
    func exists(_ name: String) -> Bool {
      manager.fileExists(atPath: directory.appending(path: name).path(percentEncoded: false))
    }
    let source = resolvingFolder(of: source)
    let finalName = policy == .keepBoth ? uniqueName(for: name, isTaken: exists) : name
    let target = resolvingFolder(of: directory.appending(path: finalName))
    let isTaken = exists(finalName)
    if isTaken, policy != .overwrite {
      throw FileTransferError(errorDescription: "“\(finalName)” already exists in this location.")
    }
    if isTaken, isSameEntry(source, target) { return }
    guard !isFolder(directory, inside: source), !isFolder(source.deletingLastPathComponent(), inside: target) else {
      throw FileTransferError(
        errorDescription: "“\(name)” cannot be placed there, because one folder contains the other.")
    }

    var origin = source
    if operation == .copy {
      origin = directory.appending(path: ".supacode-copy-\(UUID().uuidString)")
    }
    var trashed: URL?
    do {
      if operation == .copy { try manager.copyItem(at: source, to: origin) }
      if isTaken { trashed = try trash(target) }
      try manager.moveItem(at: origin, to: target)
    } catch {
      if let trashed { try? manager.moveItem(at: trashed, to: target) }
      if operation == .copy { try? manager.removeItem(at: origin) }
      throw error
    }
  }

  /// Returns where in the Trash the item is.
  nonisolated static func trash(_ url: URL) throws -> URL? {
    var result: NSURL?
    try FileManager.default.trashItem(at: url, resultingItemURL: &result)
    return result as URL?
  }

  /// Follows links in the folders of `url`, but not one that `url` itself is.
  private nonisolated static func resolvingFolder(of url: URL) -> URL {
    url.deletingLastPathComponent().resolvingSymlinksInPath()
      .appending(path: url.lastPathComponent, directoryHint: .notDirectory)
  }

  /// Whether `folder` is `ancestor` or lies in it. Compared on disk, as case and accents of
  /// the names may differ.
  private nonisolated static func isFolder(_ folder: URL, inside ancestor: URL) -> Bool {
    guard isDirectory(at: ancestor) else { return false }
    var folder = folder.resolvingSymlinksInPath()
    while !isSameItem(folder, ancestor) {
      guard folder.pathComponents.count > 1 else { return false }
      folder.deleteLastPathComponent()
    }
    return true
  }

  /// One name in one folder; hard links are different entries.
  private nonisolated static func isSameEntry(_ lhs: URL, _ rhs: URL) -> Bool {
    lhs.lastPathComponent.lowercased() == rhs.lastPathComponent.lowercased() && isSameItem(lhs, rhs)
      && isSameItem(lhs.deletingLastPathComponent(), rhs.deletingLastPathComponent())
  }

  private nonisolated static func isSameItem(_ lhs: URL, _ rhs: URL) -> Bool {
    func identifier(_ url: URL) -> (any NSObjectProtocol)? {
      (try? url.resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier
    }
    guard let left = identifier(lhs), let right = identifier(rhs) else { return false }
    return left.isEqual(right)
  }

  /// A real directory, not a symlink to one: `fileExists(isDirectory:)` follows
  /// links, which would make a merge recurse into (and a move drain) whatever
  /// the link points at, so resolve the flags without traversing.
  nonisolated static func isDirectory(at url: URL) -> Bool {
    let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
    return (values?.isDirectory ?? false) && !(values?.isSymbolicLink ?? false)
  }

  /// Why `source` cannot take `newName`, or `nil` when it can. A change of case is no collision.
  nonisolated static func renameRefusal(of source: URL, to newName: String) -> String? {
    let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
    let isSame = name.lowercased() == source.lastPathComponent.lowercased()
    guard !name.isEmpty, !name.contains("/"), !isSame else { return nil }
    let target = source.deletingLastPathComponent().appending(path: name)
    guard FileManager.default.fileExists(atPath: target.path(percentEncoded: false)) else { return nil }
    return "“\(name)” already exists"
  }

  /// Renames `source` to `newName` in its own directory. A case-only change on
  /// a case-insensitive volume goes through a temp name, since moving straight
  /// to the new case reads as "already exists".
  nonisolated static func renameItem(at source: URL, to newName: String) throws {
    let manager = FileManager.default
    let directory = source.deletingLastPathComponent()
    let destination = directory.appending(path: newName)
    let current = source.lastPathComponent
    guard current != newName, current.lowercased() == newName.lowercased() else {
      try manager.moveItem(at: source, to: destination)
      return
    }
    let staged = directory.appending(path: ".supacode-rename-\(UUID().uuidString)")
    try manager.moveItem(at: source, to: staged)
    do {
      try manager.moveItem(at: staged, to: destination)
    } catch {
      // The source is already at the temp name, so put it back rather than
      // stranding it there if the second move fails.
      try? manager.moveItem(at: staged, to: source)
      throw error
    }
  }

  /// A Finder-style non-colliding name: "foo.txt" -> "foo copy.txt" -> "foo
  /// copy 2.txt". The suffix lands before the final extension.
  nonisolated static func uniqueName(for name: String, isTaken: (String) -> Bool) -> String {
    guard isTaken(name) else { return name }
    let ext = (name as NSString).pathExtension
    let base = (name as NSString).deletingPathExtension
    let compose: (String) -> String = { stem in ext.isEmpty ? stem : stem + "." + ext }
    var candidate = compose("\(base) copy")
    var counter = 2
    while isTaken(candidate) {
      candidate = compose("\(base) copy \(counter)")
      counter += 1
    }
    return candidate
  }

  private nonisolated static func listingError(from error: Error) -> FileExplorerListingError {
    let nsError = error as NSError
    if nsError.domain == NSCocoaErrorDomain {
      switch nsError.code {
      case CocoaError.fileReadNoSuchFile.rawValue, CocoaError.fileNoSuchFile.rawValue:
        return .notFound
      case CocoaError.fileReadNoPermission.rawValue:
        return .permissionDenied
      default:
        break
      }
    }
    if let posixError = nsError.userInfo[NSUnderlyingErrorKey] as? NSError,
      posixError.domain == NSPOSIXErrorDomain
    {
      switch posixError.code {
      case Int(ENOENT), Int(ENOTDIR):
        return .notFound
      case Int(EACCES), Int(EPERM):
        return .permissionDenied
      default:
        break
      }
    }
    logger.warning("Unmapped listing error folded to unreadable: \(nsError.domain) \(nsError.code)")
    return .unreadable
  }
}
