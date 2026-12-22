import Dependencies
import Foundation
import SupacodeSettingsShared

/// Copies an image to the host of a running `ssh` session.
nonisolated struct RemoteImageUploadClient: Sendable {
  /// Uploads PNG bytes and returns the absolute path of the new remote file.
  /// Cancelling the task ends the transfer.
  var upload: @Sendable (_ png: Data, _ session: ForegroundSSHSession) async throws -> String
}

nonisolated enum RemoteImageUploadError: Error, Equatable {
  case tooLarge
  case timedOut
  case failed
}

nonisolated extension RemoteImageUploadClient: DependencyKey {
  static let liveValue = live()
  static let testValue = RemoteImageUploadClient { _, _ in throw RemoteImageUploadError.failed }
}

nonisolated extension RemoteImageUploadClient {
  private static let logger = SupaLogger("RemoteImageUpload")
  private static let sizeLimit = 32 * 1024 * 1024
  private static let timeLimit: Duration = .seconds(60)
  private static let terminationGraceSeconds = 2.0

  static func live(
    executableURL: URL = URL(fileURLWithPath: SSHCommand.sshExecutablePath),
    clock: any Clock<Duration> = ContinuousClock()
  ) -> RemoteImageUploadClient {
    RemoteImageUploadClient { png, session in
      guard png.count <= sizeLimit else { throw RemoteImageUploadError.tooLarge }
      let path = remotePath()
      let process = Process()
      process.executableURL = executableURL
      process.arguments = arguments(
        target: session.target,
        remoteCommand: remoteCommand(path: path, byteCount: png.count)
      )
      process.currentDirectoryURL = session.workingDirectory
      try await run(process, input: png, clock: clock)
      return path
    }
  }

  static func remotePath(directory: String = "/tmp") -> String {
    "\(directory)/supacode-\(UUID().uuidString).png"
  }

  /// Copies stdin to `path`. The file stays only when it is new and complete.
  /// World-readable, because the program that opens it may run as another user.
  static func remoteCommand(path: String, byteCount: Int) -> String {
    SSHCommand.posixShellWrapped(
      "file=\(SSHCommand.shellQuote(path)); umask 022; "
        // Under noclobber this fails on any existing file, before anything can delete it.
        + #"set -C; exec 3>"$file" || exit 1; "#
        + #"cat >&3 && [ $(wc -c <"$file") -eq \#(byteCount) ] && exit 0; "#
        + #"rm -f "$file"; exit 1"#
    )
  }

  /// The `ssh` arguments that run `remoteCommand` on the session's host. ssh keeps
  /// the first value it reads for a setting, so these options come first to beat the
  /// session's own and the user's config. A shared master is reused through the
  /// user's `ControlPath` but never created; if it refuses another session, ssh
  /// connects on its own.
  static func arguments(target: SSHSessionTarget, remoteCommand: String) -> [String] {
    SSHCommand.backgroundProbeOptions
      + [
        "-o", "ControlMaster=no",
        "-o", "ClearAllForwardings=yes",
        "-o", "RequestTTY=no",
        "-o", "RemoteCommand=none",
        "-o", "PermitLocalCommand=no",
        "-o", "SessionType=default",
        "-o", "StdinNull=no",
        "-o", "ForkAfterAuthentication=no",
        "-T", "-a", "-x",
      ]
      + target.connectionArguments
      + ["--", target.destination, remoteCommand]
  }

  /// Runs `process` with `input` on its stdin. `@concurrent` because the caller is
  /// the main actor and the image can be large.
  @concurrent
  private static func run(_ process: Process, input: Data, clock: any Clock<Duration>) async throws {
    try Task.checkCancellation()
    let pipe = Pipe()
    process.standardInput = pipe
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    let (exits, continuation) = AsyncStream<Int32>.makeStream()
    process.terminationHandler = { process in
      continuation.yield(process.terminationStatus)
      continuation.finish()
    }
    do {
      try process.run()
    } catch {
      logger.warning("Image upload could not start ssh.")
      throw RemoteImageUploadError.failed
    }
    let channel = write(input, to: pipe.fileHandleForWriting)
    // Drops what is still unwritten once ssh is gone.
    defer { channel.close(flags: .stop) }

    let status: Int32
    do {
      status = try await exitStatus(from: exits, clock: clock)
      try Task.checkCancellation()
    } catch {
      terminate(process)
      throw error
    }
    guard status == 0 else {
      logger.warning("Image upload failed: ssh exited with status \(status).")
      throw RemoteImageUploadError.failed
    }
  }

  /// Writes in the background and closes `handle` at the end. `DispatchIO` never
  /// blocks a thread on a full pipe, so a stalled ssh cannot hold up a cancellation.
  private static func write(_ input: Data, to handle: FileHandle) -> DispatchIO {
    // An ssh that exits early must fail the write, not kill the app.
    _ = fcntl(handle.fileDescriptor, F_SETNOSIGPIPE, 1)
    // A terminal spawned meanwhile must not hold the pipe open, or ssh sees no EOF.
    _ = fcntl(handle.fileDescriptor, F_SETFD, FD_CLOEXEC)
    let queue = DispatchQueue.global(qos: .userInitiated)
    let channel = DispatchIO(type: .stream, fileDescriptor: handle.fileDescriptor, queue: queue) { _ in
      try? handle.close()
    }
    channel.write(offset: 0, data: input.withUnsafeBytes { DispatchData(bytes: $0) }, queue: queue) { done, _, _ in
      if done { channel.close() }
    }
    return channel
  }

  private static func exitStatus(from exits: AsyncStream<Int32>, clock: any Clock<Duration>) async throws -> Int32 {
    try await withThrowingTaskGroup(of: Int32.self) { group in
      group.addTask {
        for await status in exits { return status }
        throw CancellationError()
      }
      group.addTask {
        try await clock.sleep(for: timeLimit)
        throw RemoteImageUploadError.timedOut
      }
      defer { group.cancelAll() }
      guard let status = try await group.next() else { throw CancellationError() }
      return status
    }
  }

  private static func terminate(_ process: Process) {
    process.terminate()
    DispatchQueue.global().asyncAfter(deadline: .now() + terminationGraceSeconds) {
      if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }
  }
}

extension DependencyValues {
  nonisolated var remoteImageUploadClient: RemoteImageUploadClient {
    get { self[RemoteImageUploadClient.self] }
    set { self[RemoteImageUploadClient.self] = newValue }
  }
}
