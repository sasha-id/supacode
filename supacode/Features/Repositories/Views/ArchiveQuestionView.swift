import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

struct ArchiveQuestionView: View {
  @Environment(\.kitMetrics) private var metrics
  @State private var read: [ArchiveQuestionFeature.Item]?
  let store: StoreOf<ArchiveQuestionFeature>

  var body: some View {
    let question = store.state
    let isSingle = question.items.count == 1
    let actions = Self.actions(question, isRead: read == question.items) { store.send($0) }
    KitDialog(question.title, text: question.text, width: isSingle ? 420 : 460, actions: actions) {
      if isSingle {
        if let script = question.items[0].question?.command { CommandBox(script) }
      } else {
        ShortList { rows(question) }.padding(.horizontal, -metrics.space2)
      }
    }
    .pausesAnswer(to: question.items, read: $read)
  }

  private func rows(_ question: ArchiveQuestionFeature.State) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      group("Would be stopped", question.busy)
      group("Nothing running", question.idle)
      let facts = question.scriptFacts
      if !facts.isEmpty { KitFactList(facts).padding([.horizontal, .top], metrics.space2) }
    }
  }

  @ViewBuilder
  private func group(_ title: String, _ items: [ArchiveQuestionFeature.Item]) -> some View {
    if !items.isEmpty {
      KitHeading(title, count: items.count, isOpaque: false)
      ForEach(items) { item in
        KitRow(
          .name(item.subject.worktree), mark: .status(item.status), subtitle: item.summary,
          repository: item.repositoryName
        )
        .help([item.subject.worktree, item.summary].compactMap(\.self).joined(separator: "\n"))
      }
    }
  }

  static func actions(
    _ question: ArchiveQuestionFeature.State, isRead: Bool = true,
    send: @escaping (ArchiveQuestionFeature.Action) -> Void
  ) -> [KitDialogAction] {
    let cancel = KitDialogAction.cancel { send(.cancelTapped) }
    // Once it changed, nothing may be running any more.
    let several = question.busy.isEmpty ? "Archive All" : "Stop and Archive All"
    let all = question.items.count == 1 ? question.items[0].question?.button ?? "" : several
    let idle = question.idle.count
    guard idle > 0, question.items.count > 1, !question.busy.isEmpty else {
      return [
        cancel,
        .confirm(all, key: .commandReturn, isDisabled: !isRead) { send(.archiveTapped(idleOnly: false)) },
      ]
    }
    return [
      .other(all, isDisabled: !isRead) { send(.archiveTapped(idleOnly: false)) },
      cancel,
      .confirm("Archive the \(idle) Idle", key: .commandReturn, isDisabled: !isRead) {
        send(.archiveTapped(idleOnly: true))
      },
    ]
  }
}
