import ComposableArchitecture
import Foundation
import SupacodeSettingsShared

/// The question before archiving worktrees, asked only when an agent, a script or a busy program would be stopped.
@Reducer
struct ArchiveQuestionFeature {
  struct Item: Equatable, Identifiable {
    let target: RepositoriesFeature.ArchiveWorktreeTarget
    let worktree: Worktree
    /// What ends and what runs first.
    let subject: DeeplinkQuestion.Subject
    let status: ActivityStatus
    /// Only where two worktrees have the same title.
    var repositoryName: String?

    var id: Worktree.ID { target.worktreeID }
    var isBusy: Bool { !subject.agents.isEmpty || !subject.stoppedScripts.isEmpty || subject.showsProgress }
    var question: DeeplinkQuestion? { DeeplinkQuestion.text(for: .archive, subject: subject) }

    /// "Claude Code needs you, “npm run dev” is running".
    var summary: String? {
      let agents = DeletionLossesView.agentLines(subject.agents).map(\.title)
      let scripts = subject.stoppedScripts.map { "“\(DeeplinkQuestion.oneLine($0.displayName))” is running" }
      let program = subject.showsProgress ? ["A program is running"] : []
      return isBusy ? (agents + scripts + program).joined(separator: ", ") : nil
    }
  }

  @ObservableState
  struct State: Equatable {
    var items: [Item] = []
    /// More would be stopped than the question said when he answered it.
    var hasChanged = false
  }

  enum Action: Equatable {
    case archiveTapped(idleOnly: Bool)
    case cancelTapped
    case delegate(Delegate)
  }

  @CasePathable
  enum Delegate: Equatable {
    case archive(idleOnly: Bool)
  }

  @Dependency(\.dismiss) private var dismiss

  var body: some Reducer<State, Action> {
    Reduce { _, action in
      switch action {
      case .archiveTapped(let idleOnly):
        return .send(.delegate(.archive(idleOnly: idleOnly)))
      case .cancelTapped:
        return .run { _ in await dismiss() }
      case .delegate:
        return .none
      }
    }
  }
}

extension ArchiveQuestionFeature.State {
  /// About those of `targets` that can be archived now.
  init(targets: [RepositoriesFeature.ArchiveWorktreeTarget], in state: RepositoriesFeature.State) {
    var seen: Set<Worktree.ID> = []
    items = targets.compactMap { target in
      guard seen.insert(target.worktreeID).inserted, let worktree = state.archivableWorktree(target) else {
        return nil
      }
      let subject = state.archiveSubject(of: worktree)
      return ArchiveQuestionFeature.Item(
        target: target, worktree: worktree, subject: subject,
        status: subject.agents.first?.state.status ?? state.sidebarItems[id: worktree.id]?.activity.status ?? .idle)
    }
    let titles = items.map(\.subject.worktree)
    for index in items.indices where titles.count(where: { $0 == titles[index] }) > 1 {
      items[index].repositoryName = state.distinctRepositoryName(for: items[index].target.repositoryID)
    }
  }

  var busy: [ArchiveQuestionFeature.Item] { items.filter(\.isBusy) }
  var idle: [ArchiveQuestionFeature.Item] { items.filter { !$0.isBusy } }

  /// Whether archiving `ids` stops or starts something now that `shown` did not name.
  func goesBeyond(_ shown: Self, for ids: Set<Worktree.ID>) -> Bool {
    items.contains { item in
      guard ids.contains(item.id), let now = item.question else { return false }
      let same = shown.items.first { $0.id == item.id && $0.worktree.name == item.worktree.name }
      guard let before = same?.question else { return true }
      return now.goesBeyond(before)
    }
  }

  // MARK: - What the question says

  var title: String {
    items.count == 1 ? items[0].question?.title ?? "" : "Archive \(items.count) worktrees?"
  }

  var text: String {
    let changed = hasChanged ? "Something changed since you were asked. " : ""
    guard items.count != 1 else { return changed + (items[0].question?.detail ?? "") }
    let agents = items.reduce(0) { $0 + $1.subject.agents.count }
    let scripts = items.reduce(0) { $0 + $1.subject.stoppedScripts.count }
    var stopped: [String] = []
    if agents > 0 { stopped.append("\(agents.word) agent\(agents == 1 ? "" : "s")") }
    if scripts > 0 { stopped.append("\(scripts.word) script\(scripts == 1 ? "" : "s")") }
    // Their number is not known.
    if items.contains(where: \.subject.showsProgress) { stopped.append("running programs") }
    var sentence = stopped.isEmpty ? "" : stopped.joined(separator: " and ") + " would be stopped. "
    if let first = sentence.first { sentence.replaceSubrange(...sentence.startIndex, with: first.uppercased()) }
    let stays = DeeplinkQuestion.filesStay(items.first?.subject.keptFor, count: items.count)
    return "\(changed)\(sentence)\(stays)"
  }

  /// The archive scripts, one of each repository. A single worktree shows its own as a command.
  var scriptFacts: [KitFact] {
    guard items.count > 1 else { return [] }
    return DeeplinkQuestion.scriptFacts("archive", items.map { ($0.worktree, $0.subject.archiveScript) })
  }
}
