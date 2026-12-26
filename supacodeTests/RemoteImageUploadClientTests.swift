import Clocks
import Foundation
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

@Suite(.timeLimit(.minutes(10)))
nonisolated struct RemoteImageUploadClientTests {
  // MARK: - Invocation.

  @Test func ownOptionsPrecedeTheSessionsOptions() {
    let target = SSHSessionTarget(
      connectionArguments: ["-p", "2222", "-o", "RequestTTY=force"], destination: "me@devbox")

    #expect(
      RemoteImageUploadClient.arguments(target: target, remoteCommand: "exec true") == [
        "-o", "BatchMode=yes",
        "-o", "ConnectTimeout=10",
        "-o", "ControlMaster=no",
        "-o", "ClearAllForwardings=yes",
        "-o", "RequestTTY=no",
        "-o", "RemoteCommand=none",
        "-o", "PermitLocalCommand=no",
        "-o", "SessionType=default",
        "-o", "StdinNull=no",
        "-o", "ForkAfterAuthentication=no",
        "-T", "-a", "-x",
        "-p", "2222", "-o", "RequestTTY=force",
        "--", "me@devbox", "exec true",
      ]
    )
  }

  /// `ssh -G` prints the settings ssh would use and connects nowhere.
  @Test func ownOptionsWinOverTheSessionsOptionsAndConfig() async throws {
    try await LoginShellProbe.withTemporaryDirectory("ssh-config") { root in
      let hostile = [
        "BatchMode no", "ConnectTimeout 99", "ControlMaster yes", "RequestTTY force", "PermitLocalCommand yes",
        "SessionType none", "StdinNull yes", "ForkAfterAuthentication yes", "ForwardAgent yes", "ForwardX11 yes",
        "ClearAllForwardings no", "LocalForward 9999 localhost:1", "RemoteCommand tmux",
      ]
      let config = root.appending(path: "config")
      try hostile.joined(separator: "\n").write(to: config, atomically: true, encoding: .utf8)
      let target = SSHSessionTarget(
        connectionArguments: ["-F", config.path] + hostile.flatMap { ["-o", $0] }, destination: "devbox")
      let output = root.appending(path: "output")

      let status = try await Self.run(
        SSHCommand.sshExecutablePath,
        ["-G"] + RemoteImageUploadClient.arguments(target: target, remoteCommand: "exec true"),
        output: output)

      #expect(status == 0)
      let settings = Set(try String(contentsOf: output, encoding: .utf8).split(separator: "\n").map(String.init))
      let expected: Set = [
        "batchmode yes", "connecttimeout 10", "controlmaster false", "requesttty false", "permitlocalcommand no",
        "sessiontype default", "stdinnull no", "forwardagent no", "forwardx11 no", "clearallforwardings yes",
      ]
      #expect(settings.isSuperset(of: expected), "missing \(expected.subtracting(settings))")
      #expect(!settings.contains { $0.hasPrefix("localforward") || $0.hasPrefix("remotecommand") })
    }
  }

  // MARK: - Remote command.

  @Test(arguments: LoginShellProbe.quotingContractShells, ["/bin/sh", "/bin/dash"])
  func remoteCommandWritesAWorldReadableFile(loginShell: String, posixShell: String) async throws {
    try await LoginShellProbe.withTemporaryDirectory("it's a directory") { root in
      let path = RemoteImageUploadClient.remotePath(directory: root.path)
      let command = RemoteImageUploadClient.remoteCommand(path: path, byteCount: Self.png.count)

      let status = try await Self.run(
        try LoginShellProbe.executable(loginShell).path,
        ["-c", "umask 077; " + command.replacing("/bin/sh", with: posixShell)],
        input: try Self.file(Self.png, in: root))

      #expect(status == 0)
      #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == Self.png)
      let permissions = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions]
      #expect(permissions as? Int == 0o644)
    }
  }

  @Test(arguments: ["/bin/sh", "/bin/dash"], [-1, 1])
  func remoteCommandRemovesATransferOfTheWrongSize(posixShell: String, difference: Int) async throws {
    try await LoginShellProbe.withTemporaryDirectory("size") { root in
      let path = RemoteImageUploadClient.remotePath(directory: root.path)
      let command = RemoteImageUploadClient.remoteCommand(path: path, byteCount: Self.png.count + difference)

      let status = try await Self.run(
        posixShell, ["-c", command.replacing("/bin/sh", with: posixShell)], input: try Self.file(Self.png, in: root))

      #expect(status != 0)
      #expect(!FileManager.default.fileExists(atPath: path))
    }
  }

  @Test(arguments: ["/bin/sh", "/bin/dash"])
  func remoteCommandLeavesAnExistingFileAlone(posixShell: String) async throws {
    try await LoginShellProbe.withTemporaryDirectory("existing") { root in
      let path = RemoteImageUploadClient.remotePath(directory: root.path)
      try Data("mine".utf8).write(to: URL(fileURLWithPath: path))
      let command = RemoteImageUploadClient.remoteCommand(path: path, byteCount: Self.png.count)

      let status = try await Self.run(
        posixShell, ["-c", command.replacing("/bin/sh", with: posixShell)], input: try Self.file(Self.png, in: root))

      #expect(status != 0)
      #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == Data("mine".utf8))
    }
  }

  @Test(arguments: ["/bin/sh", "/bin/dash"])
  func remoteCommandDoesNotFollowADanglingLink(posixShell: String) async throws {
    try await LoginShellProbe.withTemporaryDirectory("link") { root in
      let path = RemoteImageUploadClient.remotePath(directory: root.path)
      let elsewhere = root.appending(path: "elsewhere").path
      try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: elsewhere)
      let command = RemoteImageUploadClient.remoteCommand(path: path, byteCount: Self.png.count)

      let status = try await Self.run(
        posixShell, ["-c", command.replacing("/bin/sh", with: posixShell)], input: try Self.file(Self.png, in: root))

      #expect(status != 0)
      #expect(!FileManager.default.fileExists(atPath: elsewhere))
      #expect(try FileManager.default.destinationOfSymbolicLink(atPath: path) == elsewhere)
    }
  }

  // MARK: - Upload.

  @Test func uploadReturnsThePathOfTheNewRemoteFile() async throws {
    try await LoginShellProbe.withTemporaryDirectory("upload") { root in
      // Plays the remote host: runs the command ssh would send there.
      let standIn = try Self.standIn(
        """
        pwd -P > "$0.directory"
        for command; do :; done
        exec /bin/sh -c "$command"
        """, in: root)
      let png = Data(repeating: 0x89, count: 5_000_000)

      let path = try await RemoteImageUploadClient.live(executableURL: standIn)
        .upload(png, Self.session(workingDirectory: root))
      defer { try? FileManager.default.removeItem(atPath: path) }

      let name = try #require(path.wholeMatch(of: /\/tmp\/supacode-(.+)\.png/)?.output.1)
      #expect(UUID(uuidString: String(name)) != nil)
      #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == png)
      let directory = try String(contentsOf: standIn.appendingPathExtension("directory"), encoding: .utf8)
      #expect(directory == LoginShellProbe.physicalPath(of: root) + "\n")
    }
  }

  @Test func aNonZeroExitFails() async throws {
    try await LoginShellProbe.withTemporaryDirectory("exit") { root in
      let standIn = try Self.standIn("cat > /dev/null; exit 255", in: root)
      await #expect(throws: RemoteImageUploadError.failed) {
        try await RemoteImageUploadClient.live(executableURL: standIn).upload(Self.png, Self.session())
      }
    }
  }

  /// Several megabytes never fit the pipe, so the write is still pending when the
  /// reader goes away. An unhandled SIGPIPE would take the test process down.
  @Test func anExitDuringTheTransferFails() async throws {
    try await LoginShellProbe.withTemporaryDirectory("early-exit") { root in
      let standIn = try Self.standIn("head -c 10 > /dev/null; exit 255", in: root)
      await #expect(throws: RemoteImageUploadError.failed) {
        try await RemoteImageUploadClient.live(executableURL: standIn)
          .upload(Data(repeating: 0, count: 8_000_000), Self.session())
      }
    }
  }

  @Test func aProcessThatCannotStartFails() async throws {
    try await LoginShellProbe.withTemporaryDirectory("spawn") { root in
      let missing = root.appending(path: "missing")
      await #expect(throws: RemoteImageUploadError.failed) {
        try await RemoteImageUploadClient.live(executableURL: missing).upload(Self.png, Self.session())
      }
      let standIn = try Self.standIn("exit 0", in: root)
      await #expect(throws: RemoteImageUploadError.failed) {
        try await RemoteImageUploadClient.live(executableURL: standIn)
          .upload(Self.png, Self.session(workingDirectory: missing))
      }
    }
  }

  @Test func anImageOverTheLimitNeverStartsAProcess() async throws {
    try await LoginShellProbe.withTemporaryDirectory("too-large") { root in
      let standIn = try Self.standIn("cat > /dev/null; echo > \"$0.started\"", in: root)
      let started = standIn.appendingPathExtension("started").path
      let client = RemoteImageUploadClient.live(executableURL: standIn)

      await #expect(throws: RemoteImageUploadError.tooLarge) {
        try await client.upload(Data(count: 33_554_433), Self.session())
      }
      #expect(!FileManager.default.fileExists(atPath: started))

      _ = try await client.upload(Data(count: 33_554_432), Self.session())
      #expect(FileManager.default.fileExists(atPath: started))
    }
  }

  @Test func aStalledTransferTimesOutAfterAMinute() async throws {
    try await LoginShellProbe.withTemporaryDirectory("timeout") { root in
      let standIn = try Self.standIn("echo $$ > \"$0.pid\"; exec sleep 600", in: root)
      let clock = TestClock()
      let upload = Task {
        try await RemoteImageUploadClient.live(executableURL: standIn, clock: clock)
          .upload(Data(repeating: 0, count: 8_000_000), Self.session())
      }
      let processID = try await Self.startedProcessID(of: standIn)
      try await Self.wait { await Self.isSuspended(clock) }

      await clock.advance(by: .seconds(59))
      #expect(kill(processID, 0) == 0)
      #expect(await Self.isSuspended(clock))

      await clock.advance(by: .seconds(1))
      await #expect(throws: RemoteImageUploadError.timedOut) { try await upload.value }
      try await Self.wait { kill(processID, 0) != 0 }
    }
  }

  @Test(arguments: ["", "trap '' TERM; "])
  func cancellingEndsTheProcess(prelude: String) async throws {
    try await LoginShellProbe.withTemporaryDirectory("cancel") { root in
      let standIn = try Self.standIn(prelude + "echo $$ > \"$0.pid\"; exec sleep 600", in: root)
      let upload = Task {
        try await RemoteImageUploadClient.live(executableURL: standIn, clock: TestClock())
          .upload(Data(repeating: 0, count: 8_000_000), Self.session())
      }
      let processID = try await Self.startedProcessID(of: standIn)

      upload.cancel()

      await #expect(throws: CancellationError.self) { try await upload.value }
      try await Self.wait { kill(processID, 0) != 0 }
    }
  }

  // MARK: - Helpers.

  private static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0xFF])

  private static func session(workingDirectory: URL? = nil) -> ForegroundSSHSession {
    ForegroundSSHSession(
      processID: 1,
      startTime: Date(timeIntervalSince1970: 0),
      target: SSHSessionTarget(connectionArguments: ["-p", "22"], destination: "devbox"),
      workingDirectory: workingDirectory
    )
  }

  /// A local script that takes the place of `/usr/bin/ssh`.
  private static func standIn(_ script: String, in root: URL) throws -> URL {
    let url = root.appending(path: "stand-in")
    try "#!/bin/sh\n\(script)\n".write(to: url, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    return url
  }

  private static func file(_ data: Data, in root: URL) throws -> URL {
    let url = root.appending(path: "input")
    try data.write(to: url)
    return url
  }

  private static func run(
    _ executable: String, _ arguments: [String], input: URL? = nil, output: URL? = nil
  ) async throws -> Int32 {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    process.standardInput = try input.map { try FileHandle(forReadingFrom: $0) } ?? .nullDevice
    if let output {
      try Data().write(to: output)
      process.standardOutput = try FileHandle(forWritingTo: output)
    }
    process.standardError = FileHandle.nullDevice
    try await process.runToExit()
    return process.terminationStatus
  }

  private static func startedProcessID(of standIn: URL) async throws -> pid_t {
    let file = standIn.appendingPathExtension("pid")
    var processID: pid_t?
    try await wait {
      processID = (try? String(contentsOf: file, encoding: .utf8)).flatMap { text in
        text.hasSuffix("\n") ? pid_t(text.dropLast()) : nil
      }
      return processID != nil
    }
    return try #require(processID)
  }

  private static func isSuspended(_ clock: TestClock<Duration>) async -> Bool {
    do {
      try await clock.checkSuspension()
      return false
    } catch {
      return true
    }
  }

  /// No deadline of its own: with the other suites in parallel, a step can wait a
  /// minute for its turn. The suite's time limit cancels a wait that never ends.
  private static func wait(until condition: () async -> Bool) async throws {
    while await !condition() {
      try Task.checkCancellation()
      await Task.yield()
    }
  }
}
