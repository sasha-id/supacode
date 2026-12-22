import Darwin
import Foundation
import SupacodeSettingsShared

/// The `ssh` process a terminal surface is currently showing.
nonisolated struct ForegroundSSHSession: Equatable, Sendable {
  let processID: pid_t
  /// Tells a reused pid apart from the original process.
  let startTime: Date
  let target: SSHSessionTarget
  /// Relative `-i` and `-F` paths resolve against it.
  let workingDirectory: URL?

  /// `nil` when the surface's foreground program is not an `ssh` with a certain
  /// destination. Blocks for at most about 100 ms.
  static func resolve(surfaceID: UUID) -> ForegroundSSHSession? {
    nil
  }
}
