import Foundation

public nonisolated struct ShellClientError: LocalizedError, Equatable, Sendable {
  public let command: String
  public let stdout: String
  public let stderr: String
  public let exitCode: Int32

  public init(command: String, stdout: String, stderr: String, exitCode: Int32) {
    self.command = command
    self.stdout = stdout
    self.stderr = stderr
    self.exitCode = exitCode
  }

  /// To tell failures apart: the phrase that does can stand in either.
  public var allOutput: String { "\(stderr)\n\(stdout)" }

  /// What to show of what the program said: its errors, else what it printed.
  public var output: String? {
    [stderr, stdout].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
  }

  public var errorDescription: String? { output ?? "Command failed: \(command)" }
}
