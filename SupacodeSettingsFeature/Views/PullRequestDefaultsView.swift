import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// What the Git Hosting page sets for every service.
public struct PullRequestDefaultsView: View {
  @Bindable var store: StoreOf<SettingsFeature>

  public init(store: StoreOf<SettingsFeature>) {
    self.store = store
  }

  public var body: some View {
    KitSettingsSection("Pull requests") {
      SettingsRow("Merge method", id: "pullRequestMergeStrategy", note: "Rebase is not available on GitLab.") {
        RepositoriesDifferView(label: "Merge method", rows: Self.repositories(in: store.state)) {
          store.send(.setSelection($0))
        }
        KitSegmented(
          "Merge method", selection: $store.pullRequestMergeStrategy, options: PullRequestMergeStrategy.allCases,
          title: \.title)
      }
    }
    KitSettingsSection("Updates") {
      SettingsSwitchRow(
        label: "Check for changes in the background", id: "automaticRepositoryRefreshEnabled",
        note: "Branches, pull requests and remote hosts.", isOn: $store.automaticRepositoryRefreshEnabled)
    }
  }

  static func repositories(in state: SettingsFeature.State) -> [RepositoriesDifferView.Row] {
    RepositoriesDifferView.rows(
      state.repositorySummaries, settings: state.repositorySettingsByID, global: state.pullRequestMergeStrategy,
      title: \.title, own: \.pullRequestMergeStrategy)
  }
}
