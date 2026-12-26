import ComposableArchitecture
import Foundation
import SupacodeSettingsShared

/// The question before deleting worktrees: it names them, what is lost with them, and the way out that loses nothing.
@Reducer
struct DeletionQuestionFeature {
  nonisolated enum Check: Equatable, Sendable {
    case asking
    case known(DeletionDetails)
    /// Git gave no answer. Never the same as "nothing is lost".
    case unknown
  }

  struct Item: Equatable, Identifiable {
    let target: RepositoriesFeature.DeleteWorktreeTarget
    let worktree: Worktree
    let title: String
    /// Only where two worktrees have the same title, or the question comes from outside the app.
    var repositoryName: String?
    let status: ActivityStatus
    /// The agents that deleting interrupts.
    let agents: [AgentStatus]
    let surfaces: Set<UUID>
    /// "#318", when it is open.
    let openPullRequest: String?
    let isArchived: Bool
    var check = Check.asking
    /// Runs before the worktree is deleted.
    var deleteScript: String?
    var hasArchiveScript = false

    var id: Worktree.ID { target.worktreeID }
    var otherTerminals: Int { surfaces.subtracting(agents.map(\.surfaceID)).count }
  }

  /// The main worktree cannot be deleted, which is all there is to say.
  struct MainWorktree: Equatable {
    let name: String
    let repositoryName: String
  }

  @ObservableState
  struct State: Equatable {
    var items: [Item] = []
    var mainWorktree: MainWorktree?
    var isConfirming = false
    var origin: DeletionOrigin?
    /// More would be lost than the question said when he answered it.
    var hasChanged = false
    /// How long the archive keeps a worktree, `nil` for always.
    var archiveKeepsFor: AutoDeletePeriod?

    var isChecking: Bool { items.contains { $0.check == .asking } }
    var canDelete: Bool { !items.isEmpty && !isChecking && !isConfirming }
  }

  enum Action: Equatable {
    case checkLosses
    /// A worktree that is missing here could not be checked.
    case lossesChecked([Worktree.ID: DeletionDetails])
    case deleteTapped
    case archiveTapped
    case cancelTapped
    case delegate(Delegate)
  }

  @CasePathable
  enum Delegate: Equatable {
    case delete
    case archive([RepositoriesFeature.ArchiveWorktreeTarget])
  }

  private nonisolated enum CancelID: Hashable, Sendable { case check }

  private nonisolated static let checkTimeout: Duration = .seconds(2)
  private nonisolated static let checksAtOnce = 4

  @Dependency(\.dismiss) private var dismiss
  @Dependency(\.continuousClock) private var clock
  @Dependency(GitClientDependency.self) private var gitClient

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .checkLosses:
        return check(state.items, of: state.items)

      case .lossesChecked(let losses):
        guard state.isConfirming else {
          for index in state.items.indices {
            state.items[index].check = losses[state.items[index].id].map(Check.known) ?? .unknown
          }
          return .none
        }
        state.isConfirming = false
        state.hasChanged = false
        for index in state.items.indices {
          // An unknown loss was accepted as unknown.
          guard case .known(let shown) = state.items[index].check else { continue }
          let now = losses[state.items[index].id]
          if let now, shown.covers(now), shown.checkedOutBranch == now.checkedOutBranch { continue }
          state.items[index].check = now.map(Check.known) ?? .unknown
          state.hasChanged = true
        }
        return state.hasChanged ? .none : .send(.delegate(.delete))

      case .deleteTapped:
        guard state.canDelete else { return .none }
        state.isConfirming = true
        // Work can appear while the question is open, so what it said has to hold now.
        return check(state.items.filter { $0.check != .unknown }, of: state.items)

      case .archiveTapped:
        guard state.offersArchive, !state.isConfirming else { return .none }
        return .send(
          .delegate(
            .archive(
              state.items.filter { !$0.isArchived }.map {
                RepositoriesFeature.ArchiveWorktreeTarget(
                  worktreeID: $0.target.worktreeID, repositoryID: $0.target.repositoryID)
              })))

      case .cancelTapped:
        return .run { _ in await dismiss() }

      case .delegate:
        return .none
      }
    }
  }

  /// Asks Git about every worktree and answers once, after two seconds at the latest.
  private func check(_ items: [Item], of all: [Item]) -> Effect<Action> {
    // Branches deleted together do not keep each other's commits.
    let deletedBranches = Dictionary(grouping: all.filter(\.target.deletesBranch), by: \.target.repositoryID)
      .mapValues { $0.map(\.worktree.name) }
    let checks = items.map { item in
      (
        id: item.id, worktree: item.worktree, branches: deletedBranches[item.target.repositoryID] ?? [],
        client: item.worktree.host.map { GitClientDependency.ssh(host: $0) } ?? gitClient
      )
    }
    return .run { [clock] send in
      let losses = await withTaskGroup(of: (Worktree.ID, DeletionDetails?)?.self) { group in
        var waiting = checks[...]
        func startNext() {
          guard let check = waiting.popFirst() else { return }
          group.addTask { (check.id, try? await check.client.deletionDetails(check.worktree, check.branches)) }
        }
        for _ in 0..<Self.checksAtOnce { startNext() }
        group.addTask {
          try? await clock.sleep(for: Self.checkTimeout)
          return nil
        }
        var losses: [Worktree.ID: DeletionDetails] = [:]
        var open = checks.count
        while open > 0, case .some(.some((let id, let details))) = await group.next() {
          losses[id] = details
          open -= 1
          startNext()
        }
        group.cancelAll()
        return losses
      }
      await send(.lossesChecked(losses))
    }
    .cancellable(id: CancelID.check, cancelInFlight: true)
  }
}

extension DeletionQuestionFeature.State {
  /// The question about `targets`, all of them checked by `checkedForDeletion`.
  init(
    targets: [RepositoriesFeature.DeleteWorktreeTarget], in state: RepositoriesFeature.State,
    origin: DeletionOrigin? = nil
  ) {
    self.origin = origin
    archiveKeepsFor = state.autoDeleteArchivedWorktreesAfterDays
    items = targets.compactMap { target in
      guard let worktree = target.worktree else { return nil }
      let row = state.sidebarItems[id: worktree.id]
      let agents = (row?.agentSnapshot.statuses ?? [])
        .filter { $0.state.status.needsAttention || $0.state.status == .working }
      let pullRequest = row?.pullRequest.flatMap { $0.state == .open ? $0 : nil }
      return DeletionQuestionFeature.Item(
        target: target,
        worktree: worktree,
        // A HEAD detached while the app runs renames the row to "HEAD".
        title: worktree.name == "HEAD" ? worktree.workingDirectory.lastPathComponent : worktree.name,
        status: worktree.isMissing ? .missing : row?.activity.status ?? .idle,
        agents: agents,
        surfaces: Set(row?.surfaceIDs ?? []),
        openPullRequest: pullRequest.map { "\($0.numberSigil)\($0.number)" },
        isArchived: state.isWorktreeArchived(worktree.id),
        deleteScript: worktree.currentScript(\.deleteScript),
        hasArchiveScript: worktree.currentScript(\.archiveScript) != nil)
    }
    let titles = items.map(\.title)
    for index in items.indices where origin != nil || titles.count(where: { $0 == titles[index] }) > 1 {
      items[index].repositoryName = state.distinctRepositoryName(for: items[index].target.repositoryID)
    }
  }

  /// Whether agents, terminals or a script run now that `shown` did not name.
  func doesMore(than shown: Self) -> Bool {
    zip(items, shown.items).contains { now, before in
      !now.surfaces.isSubset(of: before.surfaces)
        || !Set(now.agents.map(\.id)).isSubset(of: before.agents.map(\.id))
        || now.deleteScript != before.deleteScript
    }
  }
}

// MARK: - What the question says

extension DeletionQuestionFeature.Item {
  var details: DeletionDetails? {
    if case .known(let details) = check { return details }
    return nil
  }

  var losesWork: Bool { details.map { !$0.isEmpty } ?? false }

  var isUnchecked: Bool { check == .unknown || (details?.hasUncheckedSubmodules == true && !losesWork) }

  /// Unknown details still say yes: only the branch that is checked out goes, but it may be this one.
  var deletesBranch: Bool {
    target.deletesBranch && (details.map { $0.checkedOutBranch == worktree.name } ?? true)
  }

  /// The second line of a row: "Claude Code needs you, 3 changed files, 2 commits, .env". Its end is cut where it is
  /// too long, so the agents come first.
  var summary: String? {
    var parts = DeletionLossesView.agentLines(agents).map(\.title)
    if worktree.isMissing { parts.append("folder missing") }
    if check == .unknown { parts.append("could not be checked") }
    if let details {
      if details.changedFiles.count > 0 { parts.append(details.changedFiles.count.counted("changed file")) }
      if details.unpushedCommits.count > 0 { parts.append(details.unpushedCommits.count.counted("commit")) }
      if details.ignored.count > 0 {
        let others = details.ignored.count - 1
        parts.append(
          details.ignored.names.first == ".env"
            ? ".env" + (others > 0 ? " and \(others) more" : "")
            : details.ignored.count.counted("ignored file"))
      }
      if details.hasUncheckedSubmodules { parts.append("submodules not checked") }
    }
    return parts.isEmpty ? nil : parts.joined(separator: ", ")
  }
}

extension DeletionQuestionFeature.State {
  private static let nothingChanged = "Nothing is lost: no changed files and no ignored files."

  /// "Pushed" only where a remote has every commit.
  private var nothingLost: String {
    let keepers = Set(items.compactMap { $0.details?.commitsKeptOn })
    let commits =
      switch keepers.count {
      case 0: "is pushed"
      case 1 where items.count == 1: "is also on \(keepers.first ?? "")"
      default: "is pushed or on another local branch or tag"
      }
    return "Nothing is lost: no changed files, no ignored files, and every commit \(commits)."
  }

  var losing: [DeletionQuestionFeature.Item] { items.filter(\.losesWork) }
  var unchecked: [DeletionQuestionFeature.Item] { items.filter(\.isUnchecked) }
  var harmless: [DeletionQuestionFeature.Item] { items.filter { !$0.isUnchecked && !$0.losesWork } }

  var title: String {
    if let mainWorktree { return "\(mainWorktree.name) cannot be deleted" }
    return items.count == 1 ? "Delete \(items[0].title)?" : "Delete \(items.count) worktrees?"
  }

  var text: String? {
    if let mainWorktree {
      return "It is the folder of the repository itself. "
        + "You can remove \(mainWorktree.repositoryName) from Supacode; its files stay on disk."
    }
    var sentences: [String] = []
    if origin != nil, let item = items.first {
      let host = item.worktree.host.map { " on \($0.displayAuthority)" } ?? ""
      sentences.append("A link or a command asks for this, in \(item.repositoryName ?? "")\(host).")
    }
    if hasChanged { sentences.append("Something changed since you were asked.") }
    if !isChecking { sentences.append(items.count == 1 ? text(for: items[0]) : textForSeveral) }
    return sentences.isEmpty ? nil : sentences.joined(separator: " ")
  }

  private func text(for item: DeletionQuestionFeature.Item) -> String {
    if item.worktree.isMissing {
      let left = item.deletesBranch ? "the entry in the list and the local branch are" : "the entry in the list is"
      let start = "Its folder is missing, so only \(left) left."
      guard let details = item.details else {
        return start + " Its commits could not be checked and may be lost."
      }
      let commits = details.unpushedCommits.count
      guard commits > 0 else { return start }
      return start + " \(commits.counted("commit")) \(commits == 1 ? "is" : "are") not pushed and will be lost."
    }
    guard item.details != nil else {
      return "Supacode could not check this worktree. Changed files, commits and ignored files in it may be lost."
    }
    if item.losesWork {
      return "This cannot be undone. These exist only in this worktree and will be lost:"
    }
    if item.isUnchecked {
      return "This cannot be undone. The contents of its submodules were not checked and may be lost."
    }
    return item.deletesBranch ? nothingLost : Self.nothingChanged
  }

  private var textForSeveral: String {
    let losing = losing.count
    let unchecked = unchecked.count
    var sentences: [String] = []
    if losing > 0 {
      let subject =
        switch losing {
        case items.count: "Each of them holds"
        case 1: "One of them holds"
        default: "\(losing.word.capitalized) of them hold"
        }
      sentences.append("This cannot be undone. \(subject) something that exists nowhere else.")
    }
    if unchecked > 0 {
      sentences.append(
        "Supacode could not check \(unchecked == items.count ? "them" : "\(unchecked.word) of them"). "
          + "Changed files, commits and ignored files in them may be lost.")
    }
    if sentences.isEmpty {
      return items.allSatisfy(\.deletesBranch) ? nothingLost : Self.nothingChanged
    }
    return sentences.joined(separator: " ")
  }

  /// What happens to the branch, the pull request and the open terminals.
  var note: String? {
    guard !items.isEmpty, !isChecking else { return nil }
    let sentences = items.count == 1 ? notes(for: items[0]) : notesForSeveral
    return sentences.isEmpty ? nil : sentences.joined(separator: " ")
  }

  private func notes(for item: DeletionQuestionFeature.Item) -> [String] {
    var sentences: [String] = []
    if let details = item.details {
      if item.worktree.isMissing {
        if !item.deletesBranch, item.worktree.isAttached { sentences.append("The local branch stays.") }
      } else if item.deletesBranch {
        sentences.append(
          item.losesWork
            ? "The local branch is deleted too, because it is checked out here."
            : "The folder and its local branch are deleted.")
      } else if !item.worktree.isAttached {
        sentences.append("No branch is checked out here, so no branch is deleted.")
      } else if details.checkedOutBranch == item.worktree.name {
        sentences.append("The local branch stays.")
      } else if let other = details.checkedOutBranch {
        sentences.append("The local branch stays, because this folder has another one checked out: \(other).")
      } else {
        sentences.append("The local branch stays, because it is not checked out here.")
      }
    }
    if let pullRequest = item.openPullRequest { sentences.append("Pull request \(pullRequest) stays open.") }
    if item.agents.isEmpty, item.otherTerminals > 0 {
      sentences.append(
        "\(item.otherTerminals.counted("open terminal")) \(item.otherTerminals == 1 ? "is" : "are") closed.")
    }
    return sentences
  }

  /// What the safe way out does, which is not nothing.
  var archiveNote: String? {
    guard offersArchive, !isChecking else { return nil }
    return "Archive Instead keeps the folder and the branch\(archiveKeepsFor?.stay ?? "")"
      + (items.allSatisfy(\.surfaces.isEmpty) ? "." : ", but closes the terminals and stops their agents.")
      + (items.contains { $0.hasArchiveScript && !$0.isArchived } ? " It runs the archive script first." : "")
  }

  /// The delete scripts, one of each repository.
  var scriptFacts: [KitFact] {
    let withScript = Dictionary(grouping: items.filter { $0.deleteScript != nil }, by: \.target.repositoryID)
    return items.compactMap { item in
      guard let script = item.deleteScript, withScript[item.target.repositoryID]?.first?.id == item.id else {
        return nil
      }
      let path = item.worktree.repositoryRootURL.path(percentEncoded: false)
      let owner = withScript.count == 1 ? "" : " of \(DeeplinkQuestion.oneLine(path, limit: 1024))"
      return KitFact(
        "The delete script\(owner) runs first", mark: .icon(.terminal), detail: DeeplinkQuestion.visible(script),
        isMonospaced: true)
    }
  }

  private var notesForSeveral: [String] {
    var sentences: [String] = []
    let agents = items.reduce(0) { $0 + $1.agents.count }
    switch agents {
    case 0: break
    case 1: sentences.append("One agent will be stopped.")
    case 2: sentences.append("Both agents will be stopped.")
    default: sentences.append("All \(agents.word) agents will be stopped.")
    }
    let branches = items.count(where: \.deletesBranch)
    if branches == 0 {
      sentences.append("The local branches stay.")
    } else if !unchecked.isEmpty {
      sentences.append("A local branch is deleted too where it is checked out in its worktree.")
    } else if branches < items.count {
      sentences.append(
        "\(branches.word.capitalized) local \(branches == 1 ? "branch is" : "branches are") deleted too; "
          + "the others stay.")
    } else if !losing.isEmpty || agents > 0 {
      sentences.append(
        "The \(branches.word) local branches are deleted too, because each is checked out in its worktree.")
    }
    let terminals = items.reduce(0) { $0 + $1.otherTerminals }
    if terminals > 0 {
      let counted = terminals.counted(agents > 0 ? "other terminal" : "open terminal")
      sentences.append("\(counted) \(terminals == 1 ? "is" : "are") closed.")
    }
    return sentences
  }

  var deleteTitle: String {
    if !unchecked.isEmpty { return "Delete Anyway" }
    return items.count == 1 ? "Delete Worktree" : "Delete \(items.count) Worktrees"
  }

  /// Archiving keeps a folder, so there has to be one that is not archived yet.
  var offersArchive: Bool { items.contains { !$0.isArchived && !$0.worktree.isMissing } }
}

nonisolated extension Int {
  /// "1 changed file", "3 changed files".
  fileprivate func counted(_ noun: String) -> String { "\(self) \(noun)\(self == 1 ? "" : "s")" }

  /// "three" up to twelve, then figures.
  fileprivate var word: String {
    let words = [
      "no", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
    ]
    return words.indices.contains(self) ? words[self] : "\(self)"
  }
}
