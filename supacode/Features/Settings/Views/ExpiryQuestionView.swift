import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// A shorter period for archived worktrees asks first and names what goes.
struct ExpiryQuestionView: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let store: StoreOf<DeletionQuestionFeature>
  let colors: [String: RepositoryColor]

  var body: some View {
    KitDialog(
      store.expiryTitle, text: store.expiryText,
      actions: [
        .cancel { store.send(.cancelTapped) },
        .destructive(
          store.items.count == 1 ? "Delete Worktree" : "Delete Worktrees", hasKey: false, isDisabled: !store.canDelete
        ) { store.send(.deleteTapped) },
      ]
    ) {
      let height = metrics.scaled(26)
      ScrollView {
        VStack(spacing: 0) {
          ForEach(store.items) { row($0, height: height) }
        }
      }
      .kitScrollLine()
      .frame(height: height * CGFloat(min(store.items.count, 10)))
      .padding(.horizontal, -metrics.space2)
    }
  }

  private func row(_ item: DeletionQuestionFeature.Item, height: CGFloat) -> some View {
    let loss = item.check == .asking ? "checking…" : item.summary ?? "all committed"
    let text = [item.repositoryName, loss].compactMap(\.self).joined(separator: ", ")
    let color = colors[item.target.repositoryID.rawValue]
    return KitRow(.name(item.title), mark: .stripe(color), height: height) {
      Text(text).kitFont(.small).foregroundStyle(theme.text2).lineLimit(1)
    }
    .help("\(item.title)\n\(text)")
  }
}

extension DeletionQuestionFeature.State {
  var expiryTitle: String {
    items.count == 1 ? "Delete 1 archived worktree now?" : "Delete \(items.count) archived worktrees now?"
  }

  var expiryText: String {
    let isOne = items.count == 1
    let days = archivePeriod.map { $0 == .oneDay ? "1 day" : "\($0.rawValue) days" } ?? ""
    let files = "ignored files such as .env"
    let losses =
      items.contains(where: \.target.deletesBranch)
      ? "Uncommitted changes, \(files) and \(isOne ? "its local branch" : "their local branches") are lost."
      : "Uncommitted changes and \(files) are lost."
    return (hasChanged ? "Something changed since you were asked. " : "")
      + "\(isOne ? "It was" : "They were") archived more than \(days) ago. \(losses)"
  }
}
