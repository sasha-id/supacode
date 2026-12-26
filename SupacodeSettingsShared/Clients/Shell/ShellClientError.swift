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

  /// What the program itself said: its errors, else what it printed.
  public var output: String? {
    [stderr, stdout].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
  }

  public var errorDescription: String? { output ?? "Command failed: \(command)" }
}
