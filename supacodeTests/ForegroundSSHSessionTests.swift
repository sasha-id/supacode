import Darwin
import Foundation
import Testing

@testable import supacode

private typealias Snapshot = ForegroundSSHProcess.Snapshot

/// Which member of a terminal's foreground process group is the `ssh` session.
nonisolated struct ForegroundSSHProcessDecisionTests {
  private static let terminal: dev_t = 0x1000_0007
  private static let group: pid_t = 200

  /// The session's root shell: on the terminal, in its own background group.
  private static func root(terminal: dev_t? = terminal, foregroundGroup: pid_t = group) -> Snapshot {
    process(100, parent: 1, "zsh", group: 100, terminal: terminal, foregroundGroup: foregroundGroup)
  }

  private static func process(
    _ processID: pid_t,
    parent: pid_t,
    _ name: String,
    group: pid_t = group,
    terminal: dev_t? = terminal,
    foregroundGroup: pid_t = group
  ) -> Snapshot {
    Snapshot(
      processID: processID,
      parentID: parent,
      groupID: group,
      name: name,
      startTime: Date(timeIntervalSince1970: 1_000 + Double(processID)),
      terminal: terminal,
      foregroundGroupID: foregroundGroup
    )
  }

  private static func session(_ processes: [Snapshot], root: Snapshot = root()) -> pid_t? {
    ForegroundSSHProcess.session(among: processes, root: root)?.processID
  }

  // MARK: - Accepted

  @Test func leaderThatIsSSHIsTheSession() {
    #expect(Self.session([Self.process(200, parent: 100, "ssh")]) == 200)
  }

  @Test(arguments: ["sh", "bash", "zsh", "dash", "fish"])
  func shellRunningSSHYieldsTheSSH(shell: String) {
    #expect(Self.session([Self.process(200, parent: 100, shell), Self.process(201, parent: 200, "ssh")]) == 201)
  }

  @Test func nyxHostYieldsItsSSH() {
    // `nyx --host <key>` runs on bun and starts the ssh itself.
    #expect(Self.session([Self.process(200, parent: 100, "bun"), Self.process(201, parent: 200, "ssh")]) == 201)
  }

  @Test func rootShellItselfMayLeadTheForegroundGroup() {
    // A remote pane: the session's root is the `/bin/sh -c` reconnect loop.
    let root = Self.process(200, parent: 1, "bash")
    #expect(Self.session([root, Self.process(201, parent: 200, "ssh")], root: root) == 201)
  }

  @Test func nestedShellsYieldTheSSH() {
    let processes = [
      Self.process(202, parent: 201, "ssh"),
      Self.process(200, parent: 100, "zsh"),
      Self.process(201, parent: 200, "sh"),
    ]
    #expect(Self.session(processes) == 202)
  }

  @Test func proxyJumpYieldsTheOuterSSH() {
    let processes = [
      Self.process(202, parent: 201, "ssh"),
      Self.process(201, parent: 200, "ssh"),
      Self.process(200, parent: 100, "ssh"),
    ]
    #expect(Self.session(processes) == 200)
  }

  @Test func proxyCommandUnderAShellYieldsTheOuterSSH() {
    let processes = [
      Self.process(200, parent: 100, "sh"),
      Self.process(204, parent: 203, "ssh"),
      Self.process(201, parent: 200, "ssh"),
      Self.process(203, parent: 201, "zsh"),
      Self.process(205, parent: 203, "nc"),
    ]
    #expect(Self.session(processes) == 201)
  }

  @Test func processesOutsideTheForegroundAreIgnored() {
    let processes = [
      Self.process(200, parent: 100, "ssh"),
      Self.process(300, parent: 1, "ssh", terminal: 0x1000_0008),
      Self.process(301, parent: 1, "vim", terminal: nil),
      Self.process(302, parent: 100, "vim", group: 302),
    ]
    #expect(Self.session(processes) == 200)
  }

  // MARK: - Refused

  @Test(arguments: ["git", "scp", "rsync", "sftp", "mosh", "autossh", "sudo", "tmux", "sshd", "SSH", "ssh-add", ""])
  func otherLeaderRunningSSHIsRefused(leader: String) {
    #expect(Self.session([Self.process(200, parent: 100, leader), Self.process(201, parent: 200, "ssh")]) == nil)
  }

  @Test(arguments: ["git", "scp", "rsync", "sftp", "mosh", "autossh", "sudo"])
  func otherProgramBetweenShellAndSSHIsRefused(program: String) {
    let processes = [
      Self.process(200, parent: 100, "sh"),
      Self.process(201, parent: 200, program),
      Self.process(202, parent: 201, "ssh"),
    ]
    #expect(Self.session(processes) == nil)
  }

  @Test func shellWithoutSSHIsRefused() {
    #expect(Self.session([Self.process(200, parent: 100, "zsh")]) == nil)
    #expect(Self.session([Self.process(200, parent: 100, "sh"), Self.process(201, parent: 200, "sleep")]) == nil)
  }

  @Test func bunRunningMoreThanTheSSHIsRefused() {
    let processes = [
      Self.process(200, parent: 100, "bun"),
      Self.process(201, parent: 200, "ssh"),
      Self.process(202, parent: 200, "vim"),
    ]
    #expect(Self.session(processes) == nil)
  }

  @Test func twoUnrelatedSSHProcessesAreRefused() {
    let underOneShell = [
      Self.process(200, parent: 100, "sh"),
      Self.process(201, parent: 200, "ssh"),
      Self.process(202, parent: 200, "ssh"),
    ]
    #expect(Self.session(underOneShell) == nil)
    // `ssh a | ssh b`
    #expect(Self.session([Self.process(200, parent: 100, "ssh"), Self.process(201, parent: 100, "ssh")]) == nil)
  }

  @Test func anotherProgramBesideTheSSHIsRefused() {
    // `ssh -N host & vim` in a script shows vim, not ssh.
    let underOneShell = [
      Self.process(200, parent: 100, "sh"),
      Self.process(201, parent: 200, "ssh"),
      Self.process(202, parent: 200, "vim"),
    ]
    #expect(Self.session(underOneShell) == nil)
    // `ssh host | less`
    #expect(Self.session([Self.process(200, parent: 100, "ssh"), Self.process(201, parent: 100, "less")]) == nil)
  }

  @Test func missingLeaderIsRefused() {
    #expect(Self.session([Self.process(201, parent: 200, "ssh")]) == nil)
  }

  @Test func emptyGroupIsRefused() {
    #expect(Self.session([]) == nil)
  }

  @Test func processOutsideTheForegroundGroupIsRefused() {
    #expect(Self.session([Self.process(300, parent: 100, "ssh", group: 300)]) == nil)
  }

  @Test func leaderOnAnotherTerminalIsRefused() {
    #expect(Self.session([Self.process(200, parent: 100, "ssh", terminal: 0x1000_0008)]) == nil)
  }

  @Test func leaderThatJustLostTheTerminalIsRefused() {
    // Suspended between the root's read and the group's: the shell has the terminal again.
    #expect(Self.session([Self.process(200, parent: 100, "ssh", foregroundGroup: 100)]) == nil)
  }

  @Test func rootWithoutATerminalIsRefused() {
    let processes = [Self.process(200, parent: 100, "ssh", terminal: nil)]
    #expect(Self.session(processes, root: Self.root(terminal: nil)) == nil)
  }

  @Test(arguments: [0, -1])
  func terminalWithoutAForegroundGroupIsRefused(group: pid_t) {
    let processes = [Self.process(group, parent: 100, "ssh", group: group, foregroundGroup: group)]
    #expect(Self.session(processes, root: Self.root(foregroundGroup: group)) == nil)
  }

  @Test func parentCycleIsRefused() {
    // A listing is not atomic, so a reused pid can close a loop.
    #expect(Self.session([Self.process(200, parent: 201, "sh"), Self.process(201, parent: 200, "sh")]) == nil)
  }
}

/// The `KERN_PROCARGS2` layout: argc, the exec path NUL-padded to 8 bytes, argv, environment.
nonisolated struct ForegroundSSHProcessArgumentsTests {
  private static func buffer(argc: Int32, executable: String = "/usr/bin/ssh", strings: [String]) -> [UInt8] {
    var path = Array(executable.utf8) + [0]
    while !path.count.isMultiple(of: 8) { path.append(0) }
    return withUnsafeBytes(of: argc) { Array($0) } + path + strings.flatMap { Array($0.utf8) + [0] }
  }

  private static func parse(_ buffer: [UInt8]) -> [String]? {
    ForegroundSSHProcess.arguments(parsing: buffer)
  }

  @Test func argumentsStopBeforeTheEnvironment() {
    let buffer = Self.buffer(argc: 3, strings: ["ssh", "-p2222", "me@host", "HOME=/Users/me", "TERM=xterm"])
    #expect(Self.parse(buffer) == ["ssh", "-p2222", "me@host"])
  }

  @Test func emptyArgumentsAreKept() {
    let buffer = Self.buffer(argc: 5, strings: ["ssh", "", "host", "", "", "HOME=/Users/me"])
    #expect(Self.parse(buffer) == ["ssh", "", "host", "", ""])
  }

  @Test(arguments: ["/a/ssh", "/ab/ssh", "/usr/bin/ssh", "/opt/bin/ssh-abc", "/opt/bin/ssh-abcd"])
  func everyPaddingLengthIsSkipped(executable: String) {
    let buffer = Self.buffer(argc: 2, executable: executable, strings: ["ssh", "host", "HOME=/"])
    #expect(Self.parse(buffer) == ["ssh", "host"])
  }

  @Test func everyTruncationIsRefused() {
    let buffer = Self.buffer(argc: 3, strings: ["ssh", "", "héllo wörld"])
    #expect(Self.parse(buffer) == ["ssh", "", "héllo wörld"])
    for length in 0..<buffer.count {
      #expect(Self.parse(Array(buffer[..<length])) == nil, "accepted \(length) of \(buffer.count) bytes")
    }
  }

  @Test(arguments: [0, -1, 4, Int32.max, Int32.min])
  func impossibleCountIsRefused(argc: Int32) {
    #expect(Self.parse(Self.buffer(argc: argc, strings: ["ssh", "-v", "host"])) == nil)
  }

  @Test func emptyFirstArgumentIsRefused() {
    // Read as padding, it would shift the environment into the arguments.
    #expect(Self.parse(Self.buffer(argc: 2, strings: ["", "host", "HOME=/Users/me"])) == nil)
  }

  @Test func missingExecutablePathIsRefused() {
    #expect(Self.parse(Self.buffer(argc: 1, executable: "", strings: ["ssh"])) == nil)
  }

  @Test func nonZeroPaddingIsRefused() {
    var buffer = Self.buffer(argc: 1, strings: ["ssh"])
    buffer[4 + 14] = UInt8(ascii: "x")
    #expect(Self.parse(buffer) == nil)
  }

  @Test func invalidUTF8IsRefused() {
    var buffer = Self.buffer(argc: 2, strings: ["ssh", "host"])
    buffer[buffer.count - 2] = 0xFF
    #expect(Self.parse(buffer) == nil)
  }
}

/// Reads local stand-in processes only; no `ssh` is started and no zmx session is probed.
/// Serialized so no session inherits another's terminal descriptor: if the test process dies, every
/// terminal then hangs up and takes its processes with it.
@Suite(.serialized)
nonisolated struct ForegroundSSHProcessLookupTests {
  private static func makeDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory
      .appending(path: "foreground ssh-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    // The kernel reports `/private/var/...`; `resolvingSymlinksInPath` strips `/private`.
    let resolved = try #require(realpath(url.path(percentEncoded: false), nil))
    defer { free(resolved) }
    return URL(filePath: String(cString: resolved), directoryHint: .isDirectory)
  }

  /// `cat` blocks on a pipe this process holds, so it cannot outlive the test.
  private static func withBlockedCat(
    arguments: [String],
    in directory: URL,
    _ body: (pid_t) throws -> Void
  ) throws {
    let input = Pipe()
    let process = Process()
    process.executableURL = URL(filePath: "/bin/cat")
    process.arguments = arguments
    process.currentDirectoryURL = directory
    process.standardInput = input
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    defer {
      kill(process.processIdentifier, SIGKILL)
      process.waitUntilExit()
    }
    try body(process.processIdentifier)
  }

  @Test func readsArgumentsStartTimeAndWorkingDirectoryOfARealProcess() throws {
    let directory = try Self.makeDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let arguments = ["-", "", "a b", "'\"$HOME\"'", "-oX=1", "naïve ☃", "line\nbreak", ""]
    let before = Date()

    try Self.withBlockedCat(arguments: arguments, in: directory) { processID in
      let snapshot = try #require(Snapshot(processID: processID))
      let process = try #require(ForegroundSSHProcess(matching: snapshot))

      #expect(snapshot.name == "cat")
      #expect(snapshot.parentID == getpid())
      #expect(process.processID == processID)
      #expect(process.arguments == ["/bin/cat"] + arguments)
      #expect(process.workingDirectory == directory)
      #expect(process.startTime >= before.addingTimeInterval(-0.001))
      #expect(process.startTime <= Date())
    }
  }

  @Test func reusedProcessIDIsRefused() throws {
    let directory = try Self.makeDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }

    try Self.withBlockedCat(arguments: ["-"], in: directory) { processID in
      var snapshot = try #require(Snapshot(processID: processID))
      #expect(ForegroundSSHProcess(matching: snapshot) != nil)
      snapshot.startTime -= 1
      #expect(ForegroundSSHProcess(matching: snapshot) == nil)
    }
  }

  @Test func processThatDoesNotExistIsRefused() {
    // Above the kernel's largest pid.
    #expect(Snapshot(processID: 9_999_999) == nil)
    #expect(ForegroundSSHProcess.find(sessionRootPID: 9_999_999) == nil)
  }

  @Test func processWithoutATerminalReportsNone() throws {
    let launchd = try #require(Snapshot(processID: 1))
    #expect(launchd.name == "launchd")
    #expect(launchd.terminal == nil)
  }

  /// Runs `script` as the root of a new terminal session, the way a zmx daemon does, and calls
  /// `body` once the stand-in `ssh` (a copy of `cat`) has echoed a line typed into the terminal.
  private static func withTerminalSession(
    running script: String,
    _ body: (_ root: pid_t, _ standIn: URL) throws -> Void
  ) throws {
    let directory = try makeDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let standIn = directory.appending(path: "ssh", directoryHint: .notDirectory)
    try FileManager.default.copyItem(at: URL(filePath: "/bin/cat"), to: standIn)

    let words = [
      "/bin/bash", "-c", script, standIn.path(percentEncoded: false), directory.path(percentEncoded: false),
    ]
    var arguments = words.map { strdup($0) } + [nil]
    defer { for argument in arguments { free(argument) } }
    var controller: Int32 = -1
    let root = arguments.withUnsafeMutableBufferPointer { buffer in
      let child = forkpty(&controller, nil, nil, nil)
      if child == 0 {
        execv(buffer[0], buffer.baseAddress)
        _exit(127)
      }
      return child
    }
    try #require(root > 0)
    defer {
      let foreground = tcgetpgrp(controller)
      if foreground > 0 { kill(-foreground, SIGKILL) }
      kill(-root, SIGKILL)
      close(controller)
      var status: Int32 = 0
      waitpid(root, &status, 0)
    }

    // Once from the terminal's echo and once from the stand-in reading it.
    try #require(write(controller, "ready\n", 6) == 6)
    var output = ""
    var chunk = [UInt8](repeating: 0, count: 256)
    while output.split(separator: "ready", omittingEmptySubsequences: false).count < 3 {
      var descriptor = pollfd(fd: controller, events: Int16(POLLIN), revents: 0)
      try #require(poll(&descriptor, 1, Int32(HangGuard.seconds * 1_000)) == 1, "the stand-in never read the terminal")
      let count = read(controller, &chunk, chunk.count)
      try #require(count > 0)
      output += String(bytes: chunk[..<count], encoding: .utf8) ?? ""
    }
    try body(root, standIn)
  }

  @Test func findsSSHStartedFromAJobControlShell() throws {
    try Self.withTerminalSession(
      running: #"set -m; cd "$1" && "$0" - "a b" "" -v; true"#
    ) { root, standIn in
      let process = try #require(ForegroundSSHProcess.find(sessionRootPID: root))
      let snapshot = try #require(Snapshot(processID: process.processID))

      #expect(snapshot.groupID == process.processID)
      #expect(process.processID != root)
      #expect(process.arguments == [standIn.path(percentEncoded: false), "-", "a b", "", "-v"])
      #expect(process.workingDirectory == standIn.deletingLastPathComponent())
      #expect(process.startTime == snapshot.startTime)
    }
  }

  @Test func findsSSHInsideANonInteractiveShell() throws {
    try Self.withTerminalSession(running: #""$0" -; true"#) { root, _ in
      let process = try #require(ForegroundSSHProcess.find(sessionRootPID: root))
      let snapshot = try #require(Snapshot(processID: process.processID))

      #expect(snapshot.groupID == root)
      #expect(snapshot.parentID == root)
    }
  }

  @Test func sshThatDoesNotReadTheTerminalIsRefused() throws {
    // The shape of `ssh host &` in a script that then waits on a builtin.
    try Self.withTerminalSession(running: #""$0" /dev/tty </dev/null; true"#) { root, _ in
      #expect(ForegroundSSHProcess.find(sessionRootPID: root) == nil)
    }
  }

  @Test func backgroundSSHBehindAnotherProgramIsRefused() throws {
    try Self.withTerminalSession(
      running: #"set -m; cp "$0" "$1/scp"; "$0" - & "$1/scp" -; true"#
    ) { root, _ in
      let foreground = try #require(Snapshot(processID: root)).foregroundGroupID
      #expect(foreground != root)
      #expect(Snapshot(processID: foreground)?.name == "scp")
      #expect(ForegroundSSHProcess.find(sessionRootPID: root) == nil)
    }
  }
}
