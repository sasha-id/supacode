import Foundation
import SupacodeSettingsShared
import Testing

@testable import supacode

struct FileExplorerClientTests {
  private let fileManager = FileManager.default

  private func makeTempDir() throws -> URL {
    let dir = fileManager.temporaryDirectory
      .appending(path: "file-explorer-test-\(UUID().uuidString)", directoryHint: .isDirectory)
    try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  private func touch(_ name: String, in dir: URL) throws {
    try Data().write(to: dir.appending(path: name, directoryHint: .notDirectory))
  }

  private func makeDir(_ name: String, in dir: URL) throws {
    try fileManager.createDirectory(
      at: dir.appending(path: name, directoryHint: .isDirectory),
      withIntermediateDirectories: true
    )
  }

  private func git(_ arguments: [String]) throws {
    let process = try Process.run(URL(filePath: "/usr/bin/git"), arguments: arguments)
    process.waitUntilExit()
    try #require(process.terminationStatus == 0)
  }

  @Test func sortsDirectoriesFirstThenFinderLike() throws {
    let dir = try makeTempDir()
    defer { try? fileManager.removeItem(at: dir) }
    try touch("zebra.swift", in: dir)
    try touch("Apple.swift", in: dir)
    try touch("file10.txt", in: dir)
    try touch("file2.txt", in: dir)
    try makeDir("src", in: dir)
    try makeDir("Beta", in: dir)

    let listing = try FileExplorerClient.listDirectory(at: dir, limit: .max)

    #expect(listing.entries.map(\.name) == ["Beta", "src", "Apple.swift", "file2.txt", "file10.txt", "zebra.swift"])
    #expect(listing.totalCount == 6)
    #expect(!listing.isTruncated)
    // The sweep's staleness gate needs a baseline; a nil date would either
    // disable or endlessly churn the sweep.
    #expect(listing.modificationDate != nil)
  }

  @Test func includesDotfilesAndExcludesGitDirectory() throws {
    let dir = try makeTempDir()
    defer { try? fileManager.removeItem(at: dir) }
    try touch(".env", in: dir)
    try makeDir(".github", in: dir)
    try makeDir(".git", in: dir)
    try touch("a.txt", in: dir)

    let listing = try FileExplorerClient.listDirectory(at: dir, limit: .max)

    #expect(listing.entries.map(\.name) == [".github", ".env", "a.txt"])
  }

  @Test func allFilesAreTrackedAndNewOnesWithoutIgnored() async throws {
    let dir = try makeTempDir()
    defer { try? fileManager.removeItem(at: dir) }
    let path = dir.path(percentEncoded: false)
    try git(["init", path])
    try makeDir("src", in: dir)
    try touch("src/tracked ä.ts", in: dir)
    try git(["-C", path, "add", "."])
    try Data("*.log".utf8).write(to: dir.appending(path: ".gitignore"))
    try touch("src/new.ts", in: dir)
    try touch(" lead", in: dir)
    try touch("zz trail\r\n", in: dir)
    try touch("debug.log", in: dir)

    let files = await FileExplorerClient.liveValue.allFiles(dir)

    #expect(Set(files) == [" lead", ".gitignore", "src/new.ts", "src/tracked ä.ts", "zz trail\r\n"])
    #expect(files.count == 5)
  }

  /// A submodule is one entry in a flat list but a folder on disk; a link to a folder is not.
  @Test func onlyRealFoldersCountAsDirectories() throws {
    let dir = try makeTempDir()
    defer { try? fileManager.removeItem(at: dir) }
    try makeDir("module", in: dir)
    try touch("file", in: dir)
    let link = dir.appending(path: "link", directoryHint: .notDirectory)
    try fileManager.createSymbolicLink(at: link, withDestinationURL: dir.appending(path: "module"))
    #expect(FileExplorerClient.isDirectory(at: dir.appending(path: "module")))
    #expect(!FileExplorerClient.isDirectory(at: dir.appending(path: "file")))
    #expect(!FileExplorerClient.isDirectory(at: link))
    #expect(!FileExplorerClient.isDirectory(at: dir.appending(path: "gone")))
  }

  @Test(.timeLimit(.minutes(1))) func cancellingARawReadEndsTheProcess() async {
    let task = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return try await ShellClient.live.runData(URL(filePath: "/bin/sleep"), ["600"], nil)
    }
    await #expect(throws: ShellClientError.self) { try await task.value }
  }

  @Test func capsEntriesAndReportsTotalCount() throws {
    let dir = try makeTempDir()
    defer { try? fileManager.removeItem(at: dir) }
    for index in 0..<20 {
      try touch("file-\(index).txt", in: dir)
    }

    let listing = try FileExplorerClient.listDirectory(at: dir, limit: 5)

    // The cap keeps the first entries in sorted order, not read order.
    #expect(
      listing.entries.map(\.name) == ["file-0.txt", "file-1.txt", "file-2.txt", "file-3.txt", "file-4.txt"]
    )
    #expect(listing.totalCount == 20)
    #expect(listing.isTruncated)
  }

  @Test func listingExactlyAtTheCapIsNotTruncated() throws {
    let dir = try makeTempDir()
    defer { try? fileManager.removeItem(at: dir) }
    for index in 0..<5 {
      try touch("file-\(index).txt", in: dir)
    }

    let listing = try FileExplorerClient.listDirectory(at: dir, limit: 5)

    #expect(listing.entries.count == 5)
    #expect(listing.totalCount == 5)
    #expect(!listing.isTruncated)
  }

  @Test func negativeLimitYieldsEmptyTruncatedListing() throws {
    let dir = try makeTempDir()
    defer { try? fileManager.removeItem(at: dir) }
    try touch("a.txt", in: dir)

    let listing = try FileExplorerClient.listDirectory(at: dir, limit: -1)

    #expect(listing.entries.isEmpty)
    #expect(listing.totalCount == 1)
  }

  @Test func flagsSymlinksAndResolvesDirectoryTargets() throws {
    let dir = try makeTempDir()
    defer { try? fileManager.removeItem(at: dir) }
    try makeDir("target-dir", in: dir)
    try touch("target-file.txt", in: dir)
    try fileManager.createSymbolicLink(
      at: dir.appending(path: "dir-link", directoryHint: .notDirectory),
      withDestinationURL: dir.appending(path: "target-dir", directoryHint: .isDirectory)
    )
    try fileManager.createSymbolicLink(
      at: dir.appending(path: "file-link", directoryHint: .notDirectory),
      withDestinationURL: dir.appending(path: "target-file.txt", directoryHint: .notDirectory)
    )
    try fileManager.createSymbolicLink(
      at: dir.appending(path: "broken-link", directoryHint: .notDirectory),
      withDestinationURL: dir.appending(path: "missing", directoryHint: .notDirectory)
    )

    let listing = try FileExplorerClient.listDirectory(at: dir, limit: .max)
    let byName = Dictionary(uniqueKeysWithValues: listing.entries.map { ($0.name, $0) })

    #expect(byName["dir-link"]?.isDirectory == true)
    #expect(byName["dir-link"]?.isSymbolicLink == true)
    #expect(byName["file-link"]?.isDirectory == false)
    #expect(byName["file-link"]?.isSymbolicLink == true)
    #expect(byName["broken-link"]?.isDirectory == false)
    #expect(byName["target-dir"]?.isSymbolicLink == false)
  }

  @Test func survivesHostileFilenames() throws {
    let dir = try makeTempDir()
    defer { try? fileManager.removeItem(at: dir) }
    try touch("emoji-🚀.txt", in: dir)
    try touch("with space.txt", in: dir)
    try touch("new\nline.txt", in: dir)

    let listing = try FileExplorerClient.listDirectory(at: dir, limit: .max)

    #expect(listing.entries.count == 3)
    #expect(listing.entries.contains { $0.name == "new\nline.txt" })
    #expect(listing.entries.contains { $0.name == "emoji-🚀.txt" })
    #expect(listing.entries.contains { $0.name == "with space.txt" })
  }

  @Test func takenNameRefused() throws {
    let dir = try makeTempDir()
    defer { try? fileManager.removeItem(at: dir) }
    try touch("index.ts", in: dir)
    try touch("limits.ts", in: dir)
    let source = dir.appending(path: "index.ts")
    #expect(FileExplorerClient.renameRefusal(of: source, to: " limits.ts ") == "“limits.ts” already exists")
    #expect(FileExplorerClient.renameRefusal(of: source, to: "Index.ts") == nil)
    #expect(FileExplorerClient.renameRefusal(of: source, to: "free.ts") == nil)
  }

  @Test func dropsMoveOnlyInsideTheWorktree() throws {
    let dir = try makeTempDir()
    defer { try? fileManager.removeItem(at: dir) }
    try makeDir("wt/src/tiles", in: dir)
    try makeDir("other", in: dir)
    let root = dir.appending(path: "wt", directoryHint: .isDirectory)
    try fileManager.createSymbolicLink(
      at: root.appending(path: "linked"), withDestinationURL: dir.appending(path: "other"))
    func operation(_ path: String, into directory: String, option: Bool = false) -> FileTransferOperation? {
      FileDrop(sources: [dir.appending(path: path)], root: root)
        .operation(into: directory, canMove: !option, canCopy: true)
    }

    #expect(operation("wt/a.ts", into: "src") == .move)
    #expect(operation("wt/a.ts", into: "src", option: true) == .copy)
    #expect(operation("other/a.ts", into: "src") == .copy)
    // A link leads out of the worktree.
    #expect(operation("wt/linked/a.ts", into: "src") == .copy)
    #expect(operation("wt/a.ts", into: "linked") == .copy)
    // Already there, and a folder into itself.
    #expect(operation("wt/a.ts", into: "") == nil)
    #expect(operation("wt/a.ts", into: "", option: true) == .copy)
    #expect(operation("wt/src", into: "src/tiles") == nil)
    #expect(operation("wt/src", into: "src", option: true) == nil)
    let mixed = FileDrop(sources: ["wt/a.ts", "other/b.ts"].map { dir.appending(path: $0) }, root: root)
    #expect(mixed.operation(into: "src", canMove: true, canCopy: true) == .copy)
  }

  /// Stands in for the Trash.
  private func trash(in dir: URL) -> (URL) throws -> URL? {
    { url in
      let target = dir.appending(path: "trashed-" + url.lastPathComponent)
      try FileManager.default.moveItem(at: url, to: target)
      return target
    }
  }

  private func contents(_ path: String, in dir: URL) -> String? {
    try? String(contentsOf: dir.appending(path: path), encoding: .utf8)
  }

  private func write(_ text: String, to path: String, in dir: URL) throws {
    try makeDir((path as NSString).deletingLastPathComponent, in: dir)
    try Data(text.utf8).write(to: dir.appending(path: path))
  }

  @Test(arguments: [FileTransferOperation.move, .copy])
  func replaceTrashesWhatWasThere(_ operation: FileTransferOperation) throws {
    let dir = try makeTempDir()
    defer { try? fileManager.removeItem(at: dir) }
    try write("new", to: "from/src/a.ts", in: dir)
    try write("old", to: "to/src/a.ts", in: dir)
    try write("only old", to: "to/src/b.ts", in: dir)
    try FileExplorerClient.performTransfer(
      source: dir.appending(path: "from/src"), directory: dir.appending(path: "to"), name: "src",
      operation: operation, policy: .overwrite, trash: trash(in: dir))
    #expect(contents("to/src/a.ts", in: dir) == "new")
    #expect(contents("trashed-src/a.ts", in: dir) == "old" && contents("trashed-src/b.ts", in: dir) == "only old")
    #expect(contents("from/src/a.ts", in: dir) == (operation == .copy ? "new" : nil))
    #expect(try fileManager.contentsOfDirectory(atPath: dir.appending(path: "to").path) == ["src"])
  }

  @Test(arguments: [FileTransferOperation.move, .copy])
  func foldersThatContainEachOtherAreRefused(_ operation: FileTransferOperation) throws {
    let dir = try makeTempDir()
    defer { try? fileManager.removeItem(at: dir) }
    // Moving the inner "src" up would replace the folder it lies in.
    try write("inner", to: "src/lib/src/a.ts", in: dir)
    func transfer(_ source: String, into directory: String) throws {
      try FileExplorerClient.performTransfer(
        source: dir.appending(path: source), directory: dir.appending(path: directory), name: "src",
        operation: operation, policy: .overwrite, trash: trash(in: dir))
    }
    #expect(throws: FileTransferError.self) { try transfer("src/lib/src", into: "") }
    #expect(throws: FileTransferError.self) { try transfer("src", into: "src/lib") }
    #expect(contents("src/lib/src/a.ts", in: dir) == "inner")
    #expect(try fileManager.contentsOfDirectory(atPath: dir.path) == ["src"])
  }

  @Test func aNameTakenMeanwhileIsReported() throws {
    let dir = try makeTempDir()
    defer { try? fileManager.removeItem(at: dir) }
    try write("new", to: "from/a.ts", in: dir)
    try write("old", to: "to/a.ts", in: dir)
    #expect(throws: FileTransferError.self) {
      try FileExplorerClient.performTransfer(
        source: dir.appending(path: "from/a.ts"), directory: dir.appending(path: "to"), name: "a.ts",
        operation: .move, policy: .abort)
    }
    #expect(contents("to/a.ts", in: dir) == "old" && contents("from/a.ts", in: dir) == "new")
  }

  @Test func aCopyThatFailsHalfWayLeavesNothingBehind() throws {
    let dir = try makeTempDir()
    defer { try? fileManager.removeItem(at: dir) }
    try write("new", to: "from/src/a.ts", in: dir)
    try write("secret", to: "from/src/z.ts", in: dir)
    try write("old", to: "to/src/a.ts", in: dir)
    let unreadable = dir.appending(path: "from/src/z.ts").path(percentEncoded: false)
    try fileManager.setAttributes([.posixPermissions: 0o000], ofItemAtPath: unreadable)
    #expect(throws: (any Error).self) {
      try FileExplorerClient.performTransfer(
        source: dir.appending(path: "from/src"), directory: dir.appending(path: "to"), name: "src",
        operation: .copy, policy: .overwrite, trash: trash(in: dir))
    }
    #expect(contents("to/src/a.ts", in: dir) == "old" && contents("from/src/a.ts", in: dir) == "new")
    #expect(try fileManager.contentsOfDirectory(atPath: dir.appending(path: "to").path) == ["src"])
  }

  @Test func replaceKeepsBothSidesWithoutATrash() throws {
    let dir = try makeTempDir()
    defer { try? fileManager.removeItem(at: dir) }
    try write("new", to: "from/a.ts", in: dir)
    try write("old", to: "to/a.ts", in: dir)
    #expect(throws: CocoaError.self) {
      try FileExplorerClient.performTransfer(
        source: dir.appending(path: "from/a.ts"), directory: dir.appending(path: "to"), name: "a.ts",
        operation: .move, policy: .overwrite, trash: { _ in throw CocoaError(.featureUnsupported) })
    }
    #expect(contents("to/a.ts", in: dir) == "old" && contents("from/a.ts", in: dir) == "new")
  }

  @Test func missingDirectoryThrowsNotFound() throws {
    let dir = try makeTempDir()
    defer { try? fileManager.removeItem(at: dir) }
    let missing = dir.appending(path: "missing", directoryHint: .isDirectory)

    #expect(throws: FileExplorerListingError.notFound) {
      try FileExplorerClient.listDirectory(at: missing, limit: .max)
    }
  }

  @Test func unreadableDirectoryThrowsPermissionDenied() throws {
    let dir = try makeTempDir()
    defer { try? fileManager.removeItem(at: dir) }
    let locked = dir.appending(path: "locked", directoryHint: .isDirectory)
    try fileManager.createDirectory(at: locked, withIntermediateDirectories: true)
    try fileManager.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path(percentEncoded: false))
    defer {
      try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path(percentEncoded: false))
    }

    #expect(throws: FileExplorerListingError.permissionDenied) {
      try FileExplorerClient.listDirectory(at: locked, limit: .max)
    }
  }

  @Test func modificationDatesSkipUnstattableDirectories() throws {
    let dir = try makeTempDir()
    defer { try? fileManager.removeItem(at: dir) }
    try makeDir("real", in: dir)
    let real = dir.appending(path: "real", directoryHint: .isDirectory)
    let missing = dir.appending(path: "missing", directoryHint: .isDirectory)

    let dates = FileExplorerClient.contentModificationDates(of: [real, missing])

    #expect(dates[real] != nil)
    #expect(dates[missing] == nil)
  }

  @Test func modificationDatesBypassTheURLResourceCache() throws {
    let dir = try makeTempDir()
    defer { try? fileManager.removeItem(at: dir) }
    // Deliberately reuse the SAME URL instance for both reads: URLs memoize
    // resource values, and the sweep must observe fresh mtimes anyway.
    let before = try #require(FileExplorerClient.contentModificationDates(of: [dir])[dir])
    try fileManager.setAttributes(
      [.modificationDate: before.addingTimeInterval(2)],
      ofItemAtPath: dir.path(percentEncoded: false)
    )

    let after = try #require(FileExplorerClient.contentModificationDates(of: [dir])[dir])

    #expect(after > before)
  }

  @Test func listsALargeDirectoryWithinBudget() throws {
    let dir = try makeTempDir()
    defer { try? fileManager.removeItem(at: dir) }
    for index in 0..<10_000 {
      try touch("file-\(index).txt", in: dir)
    }
    try makeDir("directory", in: dir)

    let start = ContinuousClock.now
    let listing = try FileExplorerClient.listDirectory(at: dir, limit: 1_000)
    let elapsed = ContinuousClock.now - start

    #expect(listing.entries.first?.name == "directory")
    #expect(listing.entries.count == 1_000)
    #expect(listing.totalCount == 10_001)
    // Generous bound: catches accidental quadratic behavior, not CI jitter.
    #expect(elapsed < .seconds(10))
  }
}
