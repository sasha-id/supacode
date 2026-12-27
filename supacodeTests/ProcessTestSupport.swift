import Foundation

/// How long a test waits for a process, a socket or a terminal that is sure to answer. It only
/// ends a hang: a crowded runner can stand still for minutes. It is shorter than the 15 minutes
/// of the time limits, which end the whole test host with every test still waiting there.
nonisolated enum HangGuard {
  static let seconds = 600
  static let duration: Duration = .seconds(seconds)
}

extension Process {
  /// Runs and awaits exit without blocking the calling thread; under the test
  /// main serial executor a blocking waitUntilExit() would monopolize main and
  /// stall every concurrently running test.
  func runToExit() async throws {
    let (exited, continuation) = AsyncStream<Void>.makeStream()
    terminationHandler = { _ in continuation.finish() }
    try run()
    for await _ in exited {}
    // Cancellation ends the iteration with the child still alive; reading
    // terminationStatus then would crash the whole test process.
    guard !Task.isCancelled else {
      if isRunning { terminate() }
      throw CancellationError()
    }
  }
}
