import Foundation

/// The host an interactive `ssh` process is connected to, reduced to what a second
/// connection to the same place needs.
public nonisolated struct SSHSessionTarget: Equatable, Sendable {
  /// The `-p`, `-l`, `-i`, `-F`, `-J` and `-o` options, in their original order.
  public let connectionArguments: [String]
  /// The destination exactly as typed: an alias, `user@host` or an `ssh://` URL.
  public let destination: String

  public init(connectionArguments: [String], destination: String) {
    self.connectionArguments = connectionArguments
    self.destination = destination
  }

  /// Parses the argv of a running `ssh`, `arguments[0]` included. `nil` unless it
  /// is an interactive session to one certain destination.
  public init?(arguments: [String]) {
    return nil
  }
}
