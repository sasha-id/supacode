import Foundation
import Testing

@testable import supacode

struct SSHConfigHostsTests {
  @Test func patternsAreNotHosts() {
    let hosts = SSHConfigHosts.hosts(
      in: """
        # Host commented-out
        Host build-box gpu-lab
          User dev
        Host * !gpu-lab
          Port 2222
        host=staging-box # the old one
        \tUSER = "deploy bot"
        Host web-?? !web-01 -oProxyCommand=x
          User nobody
        Match host build-box
          User someone
        """)
    #expect(
      hosts == [
        SSHConfigHost(alias: "build-box", user: "dev", port: "2222"),
        SSHConfigHost(alias: "gpu-lab", user: "dev", port: nil),
        SSHConfigHost(alias: "staging-box", user: "deploy bot", port: "2222"),
      ])
  }

  @Test func theFirstValueWinsAndAHostIsListedOnce() {
    let hosts = SSHConfigHosts.hosts(in: "User first\nHost a\nUser second\nHost a a\n")
    #expect(hosts == [SSHConfigHost(alias: "a", user: "first", port: nil)])
  }

  @Test func includeIsFollowed() throws {
    let folder = try makeFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let whole = folder.appending(path: "elsewhere").path(percentEncoded: false)
    try write("Include work/*.conf \"\(whole)\" missing\nHost last\n  User me\n", to: "config", in: folder)
    try write("Host one\n  User dev\n", to: "work/1.conf", in: folder)
    try write("Host two\n", to: "work/2.conf", in: folder)
    try write("Host three\n", to: "elsewhere", in: folder)

    let hosts = SSHConfigHosts.hosts(inFolder: folder)
    #expect(hosts.map(\.alias) == ["one", "two", "three", "last"])
    #expect(hosts.map(\.user) == ["dev", nil, nil, "me"])
  }

  /// Read again each time, these would take 2^12 rounds and more.
  @Test func eachFileIsReadOnce() throws {
    let folder = try makeFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let everything = "Include config work/*.conf work/*.conf\n"
    try write(everything, to: "config", in: folder)
    for index in 10..<22 { try write("Host h\(index)\n\(everything)", to: "work/\(index).conf", in: folder) }
    #expect(SSHConfigHosts.hosts(inFolder: folder).count == 12)
  }

  @Test func aCancelledReadOpensNoMoreFiles() async throws {
    let folder = try makeFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    try write("Include work/1.conf\nHost last\n", to: "config", in: folder)
    try write("Host one\n", to: "work/1.conf", in: folder)
    let hosts = await Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return SSHConfigHosts.hosts(inFolder: folder)
    }.value
    #expect(hosts.map(\.alias) == ["last"])
  }

  @Test func noConfigNoList() throws {
    let folder = try makeFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    #expect(SSHConfigHosts.hosts(inFolder: folder).isEmpty)
  }

  private func makeFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "ssh-config-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(
      at: folder.appending(path: "work"), withIntermediateDirectories: true)
    return folder
  }

  private func write(_ text: String, to name: String, in folder: URL) throws {
    try text.write(to: folder.appending(path: name), atomically: true, encoding: .utf8)
  }
}
