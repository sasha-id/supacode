import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

struct PullRequestQuestionView: View {
  let store: StoreOf<PullRequestQuestionFeature>
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics

  var body: some View {
    KitDialog(store.state.title, text: store.state.text, actions: actions) {
      if store.kind == .merge { facts }
    }
  }

  private var actions: [KitDialogAction] {
    let confirm = { _ = store.send(.confirmTapped) }
    return [
      .cancel { store.send(.cancelTapped) },
      store.kind == .merge
        ? .confirm(store.state.confirmTitle, key: store.state.isUnfinished ? .none : .returnKey, action: confirm)
        : .destructive(store.state.confirmTitle, hasKey: false, action: confirm),
    ]
  }

  private var facts: some View {
    Grid(
      alignment: .leadingFirstTextBaseline, horizontalSpacing: metrics.space3, verticalSpacing: metrics.scaled(6)
    ) {
      row("Title") { Text(store.pullRequest.title) }
      row("Repository") { Text(store.state.projectName) }
      if let branch = store.pullRequest.headRefName { row("Branch") { Text(branch) } }
      row("Method") { Text(store.state.methodTitle) }
      if let checks = store.state.checks {
        row("Checks") {
          HStack(spacing: metrics.space2) {
            if let status = store.state.checksStatus { KitStatusMark(status) }
            Text(checks)
          }
        }
      }
    }
    .kitFont(.large)
  }

  private func row(_ label: String, @ViewBuilder value: () -> some View) -> some View {
    GridRow {
      Text(label).foregroundStyle(theme.text2).gridColumnAlignment(.leading)
      value().fixedSize(horizontal: false, vertical: true)
    }
    .accessibilityElement(children: .combine)
  }
}
