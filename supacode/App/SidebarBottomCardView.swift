import ComposableArchitecture
import Sharing
import SupacodeSettingsShared
import SwiftUI

/// The one card above the details at the foot of the sidebar: a blocked git, else the offer to set up the agents.
struct SidebarBottomCardView: View {
  let store: StoreOf<AppFeature>
  /// Read here, so that closing the card draws this again.
  @Shared(.appStorage("codingAgentsSetupCardDismissedAt"))
  private var agentDismissedAt: Date = .distantPast

  var body: some View {
    if let error = store.repositories.gitEnvironmentError {
      GitEnvironmentErrorCardView(
        error: error, store: store.scope(state: \.repositories, action: \.repositories))
    } else if !store.repositories.repositories.isEmpty {
      CodingAgentsSidebarCardView(
        store: store, mode: CodingAgentsSidebarCardView.resolveMode(for: store, dismissedAt: agentDismissedAt))
    }
  }
}
