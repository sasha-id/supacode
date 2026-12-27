import ComposableArchitecture
import Sharing
import SupacodeSettingsFeature
import SupacodeSettingsShared
import SwiftUI

/// Offers to set up the agents while none is installed and the user hasn't
/// closed the card; otherwise nothing.
struct CodingAgentsSidebarCardView: View {
  let store: StoreOf<AppFeature>
  let mode: Mode

  /// Bump to release-day each time the prompt's content materially changes;
  /// users who dismissed before this date see the prompt again.
  static let cardRelevantSinceDate = Date(timeIntervalSince1970: 1_784_937_600)  // 2026-07-25.

  static func isDismissed(at dismissedAt: Date, relevantSince: Date = Self.cardRelevantSinceDate) -> Bool {
    dismissedAt >= relevantSince
  }

  /// Resolve the active mode from the current store + the dismissal stamp.
  /// The caller owns the `@Shared` read so SwiftUI re-renders the priority
  /// host when the dismissal date changes; passing it in keeps this resolver
  /// pure and free of hidden global reads.
  static func resolveMode(for store: StoreOf<AppFeature>, dismissedAt: Date) -> Mode {
    Self.mode(
      for: store.settings.agentIntegrationStates,
      dismissed: Self.isDismissed(at: dismissedAt)
    )
  }

  var body: some View {
    switch mode {
    case .promptInstall:
      CodingAgentsCardBody(store: store)
    case .hidden:
      EmptyView()
    }
  }

  // MARK: - Mode resolution.

  enum Mode: Equatable {
    /// No card to show. Named `.hidden` (not `.none`) so an `Optional<Mode>`
    /// caller can't silently match the wrong branch.
    case hidden
    case promptInstall
  }

  /// Pure resolver: chooses whether to show the install prompt given the
  /// current integration states and dismissal flag. Tested separately so the
  /// view stays a thin renderer. Always waits for every agent to resolve
  /// before committing to a card (avoids the avatar group regrowing mid-launch
  /// as per-agent probes return staggered).
  static func mode(
    for states: [SkillAgent: AgentIntegrationRowState],
    dismissed: Bool
  ) -> Mode {
    let stillChecking = SkillAgent.allCases.contains { states[$0]?.isResolved != true }
    if stillChecking { return .hidden }
    // Never upsell an install we can't rule out: an unreadable probe would
    // otherwise read as "nobody has it installed".
    let anyUndetermined = SkillAgent.allCases.contains { states[$0]?.isUndetermined == true }
    if anyUndetermined { return .hidden }
    let anyInstalled = SkillAgent.allCases.contains {
      states[$0]?.integrationState == .installed
    }
    if anyInstalled || dismissed { return .hidden }
    return .promptInstall
  }
}

private struct CodingAgentsCardBody: View {
  let store: StoreOf<AppFeature>
  @Environment(\.openWindow) private var openWindow
  @Shared(.appStorage("codingAgentsSetupCardDismissedAt")) private var dismissedAt: Date = .distantPast

  var body: some View {
    SidebarCard(
      title: "See which agents need you",
      text: "Supacode adds a small hook to your agents. Then each row shows whether its agent waits, works or is done.",
      onClose: close
    ) {
      KitButton("Set Up Agents…", kind: .primary, help: "Open the Agents settings") {
        // Both calls are needed: `setSelection` routes the Settings
        // view, `openWindow` brings it forward when it's already open
        // on Developer (selection no-op wouldn't trigger the bridge).
        store.send(.settings(.setSelection(.developer)))
        openWindow(id: WindowID.settings)
      }
    }
  }

  private func close() {
    $dismissedAt.withLock { $0 = .now }
  }
}

extension AgentIntegrationRowState {
  fileprivate var integrationState: AgentIntegrationState? {
    if case .ready(let state) = self { return state }
    return nil
  }

  fileprivate var isResolved: Bool {
    switch self {
    case .ready, .failed, .failedTransient, .undetermined: true
    case .checking, .installing, .uninstalling: false
    }
  }
}
