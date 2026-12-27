import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

struct DeletionQuestionView: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  @State private var read: [DeletionQuestionFeature.Item]?
  let store: StoreOf<DeletionQuestionFeature>

  var body: some View {
    let facts = facts
    let isRead = read == store.items
    KitDialog(
      store.title, text: store.text, width: facts.isEmpty ? 420 : 460,
      actions: Self.actions(store.state, isRead: isRead) { store.send($0) }
    ) {
      if store.isChecking {
        HStack(spacing: metrics.space2) {
          KitStatusMark(.working)
          Text("Looking for work that would be lost…")
        }
        .foregroundStyle(theme.text2)
        .accessibilityElement(children: .combine)
      } else if !facts.isEmpty {
        ShortList { KitFactList(facts) }
      } else if store.items.count > 1 {
        let scriptFacts = store.state.scriptFacts
        ShortList {
          VStack(alignment: .leading, spacing: metrics.space2) {
            rows
            if !scriptFacts.isEmpty { KitFactList(scriptFacts).padding(.horizontal, metrics.space2) }
          }
        }
        .padding(.horizontal, -metrics.space2)
      }
      ForEach([store.note, store.archiveNote].compactMap(\.self), id: \.self) { note in
        Text(note).foregroundStyle(theme.text2).fixedSize(horizontal: false, vertical: true)
      }
    }
    .pausesAnswer(to: store.items, read: $read)
  }

  /// What one worktree loses; several get a row each.
  private var facts: [KitFact] {
    guard store.items.count == 1, !store.isChecking else { return [] }
    let item = store.items[0]
    // The text of a missing folder already names its commits.
    return DeletionLossesView.facts(
      details: item.worktree.isMissing ? nil : item.details, agents: item.agents, otherTerminals: item.otherTerminals)
      + store.state.scriptFacts
  }

  private var hasHeadings: Bool { store.harmless.count < store.items.count }

  private var rows: some View {
    VStack(alignment: .leading, spacing: 0) {
      group("Will be lost", store.losing, hasHeading: hasHeadings)
      group("Could not be checked", store.unchecked, hasHeading: hasHeadings)
      group("Nothing to lose", store.harmless, hasHeading: hasHeadings)
    }
  }

  @ViewBuilder
  private func group(_ title: String, _ items: [DeletionQuestionFeature.Item], hasHeading: Bool) -> some View {
    if !items.isEmpty {
      if hasHeading { KitHeading(title, count: items.count, isOpaque: false) }
      ForEach(items) { item in
        let summary = item.summary
        KitRow(.name(item.title), mark: .status(item.status), subtitle: summary, repository: item.repositoryName)
          .help([item.title, summary].compactMap(\.self).joined(separator: "\n"))
      }
    }
  }

  static func actions(
    _ question: DeletionQuestionFeature.State, isRead: Bool = true,
    send: @escaping (DeletionQuestionFeature.Action) -> Void
  ) -> [KitDialogAction] {
    guard question.mainWorktree == nil else {
      return [.cancel("OK", isDefault: true) { send(.cancelTapped) }]
    }
    let archive = KitDialogAction.other("Archive Instead", isDisabled: question.isConfirming || !isRead) {
      send(.archiveTapped)
    }
    return (question.offersArchive ? [archive] : []) + [
      .cancel { send(.cancelTapped) },
      // Nothing that a link opened answers to a key.
      .destructive(
        question.deleteTitle, hasKey: question.origin == nil, isDisabled: !question.canDelete || !isRead
      ) { send(.deleteTapped) },
    ]
  }
}

/// As high as its content, which scrolls once the buttons would leave the screen.
struct ShortList<Content: View>: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  @State private var height: CGFloat = 0
  @ViewBuilder let content: Content

  var body: some View {
    let maxHeight = metrics.scaled(380)
    ScrollView {
      content.onGeometryChange(for: CGFloat.self) {
        $0.size.height
      } action: {
        height = $0
      }
    }
    .kitScrollLine()
    .frame(height: min(height, maxHeight))
    if height > maxHeight {
      Text("There is more. Scroll to the end to see all of it.")
        .foregroundStyle(theme.text2)
        .padding([.horizontal, .bottom], metrics.space2)
    }
  }
}

extension View {
  /// Sets `read` to `question` half a second after it appeared or changed. Until the two are equal its confirming
  /// button stays off, so that a click or key meant for what was there before cannot answer it.
  func pausesAnswer<Question: Equatable>(to question: Question?, read: Binding<Question?>) -> some View {
    task(id: question) {
      if question != nil {
        do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
      }
      read.wrappedValue = question
    }
  }
}
