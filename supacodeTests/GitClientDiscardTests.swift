import Foundation
import Testing

@testable import supacode

struct GitClientDiscardTests {
  @Test(arguments: [true, false]) func aFolderInPlaceOfTheFileIsKept(isRepository: Bool) async throws {
    let root = try Self.makeRepository()
    defer { try? FileManager.default.removeItem(at: root) }
    let folder = root.appending(path: "a.txt")
    try FileManager.default.removeItem(at: folder)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    if isRepository { try Self.git(["init", "-q", folder.path(percentEncoded: false)]) }
    let notes = folder.appending(path: "notes.txt")
    try "precious".write(to: notes, atomically: true, encoding: .utf8)

    await #expect(throws: GitClientError.self) {
      try await GitClient().discardTrackedFile("a.txt", in: root)
    }
    #expect(try String(contentsOf: notes, encoding: .utf8) == "precious")
  }

  @Test func aDeletedFileComesBack() async throws {
    let root = try Self.makeRepository()
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appending(path: "a.txt")
    try FileManager.default.removeItem(at: file)

    try await GitClient().discardTrackedFile("a.txt", in: root)
    #expect(try String(contentsOf: file, encoding: .utf8) == "committed")
  }

  /// Its folder is what was committed.
  @Test func aSubmoduleCanStillBeDiscarded() async throws {
    let root = try Self.makeRepository()
    defer { try? FileManager.default.removeItem(at: root) }
    let path = root.path(percentEncoded: false)
    let module = root.appending(path: "module").path(percentEncoded: false)
    try Self.git(["clone", "-q", path, module])
    try Self.git(["-C", path, "add", "module"])
    try Self.commit(in: path)
    try Self.commit(in: module)
    try Self.git(["-C", path, "add", "module"])

    try await GitClient().discardTrackedFile("module", in: root)
    #expect(try Self.git(["-C", path, "diff", "--cached", "--name-only"]).isEmpty)
  }

  private static func makeRepository() throws -> URL {
    let root = URL(filePath: "/tmp", directoryHint: .isDirectory)
      .appending(path: "discard-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let path = root.path(percentEncoded: false)
    try git(["init", "-q", path])
    try "committed".write(to: root.appending(path: "a.txt"), atomically: true, encoding: .utf8)
    try git(["-C", path, "add", "a.txt"])
    try commit(in: path)
    return root
  }

  private static func commit(in path: String) throws {
    try git([
      "-C", path, "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false", "commit", "-q",
      "--allow-empty", "-m", "i",
    ])
  }

  @discardableResult
  private static func git(_ arguments: [String]) throws -> String {
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/git")
    process.arguments = arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    try #require(process.terminationStatus == 0)
    return try #require(String(bytes: data, encoding: .utf8))
  }
}
