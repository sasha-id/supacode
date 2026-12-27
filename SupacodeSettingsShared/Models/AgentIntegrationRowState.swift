import Foundation

/// UI-side install state for a per-agent integration row. Distinct from
/// `AgentIntegrationState` (which is the on-disk truth) because the row also
/// has to represent in-flight operations and the most recent failure.
public nonisolated enum AgentIntegrationRowState: Equatable, Sendable {
  case checking
  case ready(AgentIntegrationState)
  case installing
  case uninstalling
  /// A persistent failure (uninstall / update of an already-present
  /// integration): stays as a main-list row so the user can see and retry it.
  case failed(String, uninstalling: Bool = false)
  /// A failure from installing a not-yet-present agent: shown only
  /// inside the modal and cleared when the modal is dismissed.
  case failedTransient(String)
  /// The on-disk state could not be read. Carries the last verdict observed
  /// (nil on a cold launch) so the row keeps showing what it knew while warning
  /// that the check failed. Never sticky: it re-probes and self-heals.
  /// `file` is the one that could not be read, when the error names it.
  case undetermined(lastKnown: AgentIntegrationState?, reason: String, file: URL? = nil)

  /// The state in words, as the row shows it.
  public var words: String {
    switch self {
    case .checking: "Checking…"
    case .ready(.installed): "Ready"
    case .ready(.outdated): "Needs update"
    case .ready(.notInstalled): "Not installed"
    case .installing: "Installing…"
    case .uninstalling: "Uninstalling…"
    case .failed(_, uninstalling: false): "Update failed"
    case .failed(_, uninstalling: true): "Uninstall failed"
    case .failedTransient: "Install failed"
    case .undetermined: "Cannot read file"
    }
  }

  /// Surfaced under the row when present.
  public var errorMessage: String? {
    switch self {
    case .failed(let message, _), .failedTransient(let message), .undetermined(_, let message, _): message
    case .checking, .ready, .installing, .uninstalling: nil
    }
  }

  /// The most recent verdict actually read from disk, across both a resolved row
  /// and one whose latest probe failed. Carried through a write so an
  /// unverifiable read-back doesn't blank the row.
  public var lastKnownState: AgentIntegrationState? {
    switch self {
    case .ready(let state): state
    case .undetermined(let lastKnown, _, _): lastKnown
    case .checking, .installing, .uninstalling, .failed, .failedTransient: nil
    }
  }

  public var unreadableFile: URL? {
    if case .undetermined(_, _, let file) = self { return file }
    return nil
  }

  /// Nothing is running, so the row can offer more than its state.
  public var isSettled: Bool {
    switch self {
    case .checking, .installing, .uninstalling: false
    case .ready, .failed, .failedTransient, .undetermined: true
    }
  }

  /// Cleanly resolved to "not installed": drives the collapsed install prompt.
  /// Exhaustive so a new state forces a placement decision here.
  public var isNotInstalled: Bool {
    switch self {
    case .ready(.notInstalled): true
    case .checking, .installing, .uninstalling, .failed, .failedTransient, .ready(.installed),
      .ready(.outdated), .undetermined:
      false
    }
  }

  /// True when the latest probe could not determine the state. Consumers that
  /// only prompt when they are sure (the sidebar upsell) must stay quiet.
  public var isUndetermined: Bool {
    if case .undetermined = self { return true }
    return false
  }

  /// Belongs in the main "Coding Agents" list: installed, outdated, still
  /// resolving, an operation in flight, a persistent error, or an unreadable
  /// probe. Not-installed and transiently-errored agents live in the collapsed
  /// prompt / modal instead, so a transient install error never leaks outside
  /// the sheet. Exhaustive by design.
  public var isMainListRow: Bool {
    switch self {
    case .checking, .installing, .uninstalling, .failed, .ready(.installed), .ready(.outdated),
      .undetermined:
      true
    case .ready(.notInstalled), .failedTransient: false
    }
  }
}
