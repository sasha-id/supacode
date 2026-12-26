import Foundation
import SupacodeSettingsShared

/// An environment-level git failure: the `git` binary itself is blocked or
/// unavailable, independent of any repository's health. Detected so repo status
/// checks can surface one actionable banner instead of marking every repo broken.
nonisolated enum GitEnvironmentError: Equatable, Sendable {
  /// `git` is gated behind an unaccepted Xcode license (`sudo xcodebuild -license`).
  case xcodeLicenseNotAccepted
  /// The active developer directory is missing or invalid (Xcode / command line
  /// tools not installed or not selected).
  case developerToolsUnavailable

  /// Classify a thrown git error as an environment-level failure, or `nil` if it's
  /// repository-specific. Keys on the diagnostic text (stdout + stderr), not the
  /// exit code, which the `wt` shim masks (it forwards git's stderr but exits 1
  /// via `die`).
  init?(classifying error: Error) {
    let text = Self.diagnosticText(from: error).lowercased()
    // Match the `xcodebuild -license` remedy git prints for the license gate,
    // plus the "agreed to the Xcode license" phrasing variants that omit it.
    if text.contains("xcodebuild -license") || text.contains("agreed to the xcode") {
      self = .xcodeLicenseNotAccepted
      return
    }
    if text.contains("invalid active developer path")
      || text.contains("xcode-select: error")
      || text.contains("requires xcode")
      || text.contains("no developer tools were found")
    {
      self = .developerToolsUnavailable
      return
    }
    return nil
  }

  private static func diagnosticText(from error: Error) -> String {
    if let shellError = error as? ShellClientError {
      return shellError.stdout + "\n" + shellError.stderr
    }
    if let gitError = error as? GitClientError, case .commandFailed(_, let message) = gitError {
      return message
    }
    return error.localizedDescription
  }
}

extension GitEnvironmentError {
  var title: String {
    switch self {
    case .xcodeLicenseNotAccepted: "Git needs the Xcode license"
    case .developerToolsUnavailable: "Git is not installed"
    }
  }

  var reason: String {
    switch self {
    case .xcodeLicenseNotAccepted: "macOS blocks git until you accept it."
    case .developerToolsUnavailable: "It comes with Apple’s command line tools."
    }
  }

  /// Instead of the reason, after a retry that did not help.
  var stillText: String {
    switch self {
    case .xcodeLicenseNotAccepted: "Still blocked, checked just now."
    case .developerToolsUnavailable: "Still missing, checked just now."
    }
  }

  /// Command the user runs in Terminal to clear the gate.
  var remedyCommand: String {
    switch self {
    case .xcodeLicenseNotAccepted:
      "sudo xcodebuild -license accept"
    case .developerToolsUnavailable:
      "xcode-select --install"
    }
  }
}
