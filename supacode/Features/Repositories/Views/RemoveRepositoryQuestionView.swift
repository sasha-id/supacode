import ComposableArchitecture
import Foundation
import SupacodeSettingsShared
import SwiftUI

/// The question before a repository or folders leave Supacode. The parent acts on the answer.
@ObservableState
struct RemoveRepositoryQuestion: Equatable {
  enum Subject: Equatable {
    case repository(Repository.ID)
    /// One that failed to load or is blocked, so only its path is known.
    case unloaded(Repository.ID)
    case folders([RepositoriesFeature.DeleteWorktreeTarget])
  }

  enum Answer: Equatable {
    case remove
    /// Moves the folders on this Mac to the Trash as well.
    case trash
  }

  let subject: Subject
  let origin: DeletionOrigin?
  /// Where an agent or a script would be stopped.
  let busy: [ArchiveQuestionFeature.Item]
  /// The delete scripts, which run before a folder is removed.
  let scriptFacts: [KitFact]
  /// More would be stopped or run than the question said when he answered it.
  var hasChanged = false
  private let names: [String]
  private let isFolder: Bool
  private let localCount: Int
  /// The computers it is on, other than this Mac.
  private let hosts: [String]
  private let surfaces: Set<UUID>
  /// Nothing is known about what still runs there.
  private let isUnchecked: Bool

  /// `nil` when there is nothing to remove any more, or it is something else now.
  init?(_ subject: Subject, origin: DeletionOrigin? = nil, in state: RepositoriesFeature.State) {
    self.subject = subject
    self.origin = origin
    let ids: [Repository.ID]
    switch subject {
    case .repository(let id): ids = [id]
    case .unloaded(let id):
      let path = URL(fileURLWithPath: id.rawValue).standardizedFileURL
      names = [
        DeeplinkQuestion.oneLine(
          Repository.sidebarDisplayName(
            custom: state.sidebar.customTitleForUnloadedRepository(id), fallback: Repository.name(for: path)))
      ]
      busy = []
      scriptFacts = []
      isFolder = false
      hosts = RepositoriesFeature.parseRemoteRoot(id.rawValue).map { [DeeplinkQuestion.oneLine($0.host.alias)] } ?? []
      localCount = hosts.isEmpty ? 1 : 0
      surfaces = []
      isUnchecked = true
      return
    case .folders(let targets): ids = targets.map(\.repositoryID)
    }
    let repositories = ids.compactMap { state.repositories[id: $0] }
    isFolder = !repositories.contains(where: \.isGitRepository)
    guard repositories.count == ids.count, !ids.isEmpty else { return nil }
    if case .folders = subject, !isFolder { return nil }
    names = ids.compactMap { id in
      guard origin == nil else { return state.distinctRepositoryName(for: id) }
      return state.repositoryName(for: id).map { DeeplinkQuestion.oneLine($0) }
    }
    localCount = repositories.count { $0.host == nil }
    hosts = Set(repositories.compactMap { $0.host.map { DeeplinkQuestion.oneLine($0.alias) } }).sorted()
    busy = state.busyWorktrees(in: Set(ids))
    let worktrees = repositories.flatMap(\.worktrees)
    surfaces = Set(worktrees.flatMap { state.sidebarItems[id: $0.id]?.surfaceIDs ?? [] })
    isUnchecked = ids.contains { state.loadFailuresByID[$0] != nil }
    if case .folders = subject {
      scriptFacts = DeeplinkQuestion.scriptFacts("delete", worktrees.map { ($0, $0.currentScript(\.deleteScript)) })
    } else {
      scriptFacts = []
    }
  }

  func goesBeyond(_ shown: Self) -> Bool {
    scriptFacts != shown.scriptFacts || !surfaces.isSubset(of: shown.surfaces)
      || !busy.stopped.isSubset(of: shown.busy.stopped)
  }

  // MARK: - What the question says

  var title: String {
    if names.count > 1 { return "Remove \(names.count) folders?" }
    let name = names.first ?? ""
    return isFolder ? "Remove the folder \(name)?" : "Remove \(name) from Supacode?"
  }

  var text: String {
    var sentences: [String] = []
    if hasChanged { sentences.append("Something changed since you were asked.") }
    if let origin {
      let asker = origin.ackToken == nil ? "A link opened outside Supacode" : "A supacode command"
      sentences.append("\(asker) asks for this.")
    }
    if case .unloaded = subject, let host = hosts.first {
      sentences.append("It leaves the sidebar, with its color, name and pins.")
      sentences.append("Nothing on \(host) is deleted, and programs there keep running.")
      return sentences.joined(separator: " ")
    }
    if names.count > 1 { sentences.append("They are \(names.joined(separator: ", ")).") }
    sentences.append(offersTrash ? "“Remove from Supacode” leaves the files on disk." : filesStay)
    if offersTrash, localCount < names.count {
      sentences.append("Only what is on this Mac can be moved to the Trash.")
    }
    if !hosts.isEmpty {
      let owner = names.count == 1 ? "its" : "their"
      sentences.append("What runs in \(owner) terminals on \(hosts.joined(separator: " and ")) will be stopped.")
    }
    sentences.append(stopped)
    return sentences.joined(separator: " ")
  }

  private var filesStay: String {
    let isRemote = localCount == 0
    let kept = isRemote ? "name, color and pins" : "name, color, pins and settings"
    let owner = names.count == 1 ? "Its" : "Their"
    return "All files stay on \(isRemote ? "the server" : "disk"). \(owner) \(kept) in Supacode do not."
  }

  private var stopped: String {
    if isUnchecked { return "Whatever still runs in its terminals will be stopped." }
    if let counts = busy.stoppedCounts { return "\(counts) will be stopped:" }
    let place = names.count > 1 ? "them" : "it"
    return "No agent is running in \(place).\(surfaces.isEmpty ? "" : " All terminals in \(place) close.")"
  }

  private var offersTrash: Bool {
    guard case .folders = subject else { return false }
    return localCount > 0
  }

  func actions(
    isRead: Bool = true, cancel: @escaping () -> Void, send: @escaping (Answer) -> Void
  ) -> [KitDialogAction] {
    let stay = KitDialogAction.cancel(action: cancel)
    guard offersTrash else {
      return [
        stay,
        // Nothing that a link opened answers to a key.
        .destructive(isFolder ? "Remove Folder" : "Remove Repository", hasKey: origin == nil, isDisabled: !isRead) {
          send(.remove)
        },
      ]
    }
    return [
      .destructive("Move to Trash", hasKey: false, side: .leading, isDisabled: !isRead) { send(.trash) },
      stay,
      .other("Remove from Supacode", side: .trailing, isDisabled: !isRead) { send(.remove) },
    ]
  }
}

extension [ArchiveQuestionFeature.Item] {
  /// "4 agents and 1 script".
  var stoppedCounts: String? {
    let agents = reduce(0) { $0 + $1.subject.agents.count }
    let scripts = reduce(0) { $0 + $1.subject.stoppedScripts.count }
    var counts: [String] = []
    if agents > 0 { counts.append(agents.counted("agent")) }
    if scripts > 0 { counts.append(scripts.counted("script")) }
    return counts.isEmpty ? nil : counts.joined(separator: " and ")
  }

  /// The agents and scripts, to notice when more would be stopped by the time of the answer.
  var stopped: Set<AnyHashable> {
    Set(
      flatMap { item in
        let scripts = item.subject.stoppedScripts.map { AnyHashable([item.id.rawValue, $0.id.uuidString]) }
        return item.subject.agents.map { AnyHashable($0.id) } + scripts
      })
  }
}

extension RepositoriesFeature.State {
  /// The worktrees where an agent works, waits or failed, or a script runs, the most urgent first. Without `ids` in
  /// every repository, and with its name.
  func busyWorktrees(in ids: Set<Repository.ID>? = nil) -> [ArchiveQuestionFeature.Item] {
    var items: [ArchiveQuestionFeature.Item] = []
    for repository in repositories where ids?.contains(repository.id) ?? true {
      let name = ids?.count == 1 ? nil : repositoryName(for: repository.id).map { DeeplinkQuestion.oneLine($0) }
      for worktree in repository.worktrees {
        guard let row = sidebarItems[id: worktree.id],
          !row.runningScripts.isEmpty || row.agentSnapshot.statuses.contains(where: { $0.interrupted != nil })
        else { continue }
        let subject = stoppedSubject(of: worktree)
        let agents = subject.agents.map(\.state)
        items.append(
          ArchiveQuestionFeature.Item(
            target: .init(worktreeID: worktree.id, repositoryID: repository.id), worktree: worktree, subject: subject,
            status: agents.isEmpty ? .working : ActivityState.mostUrgent(agents).status, repositoryName: name))
      }
    }
    return items.sorted { $0.status.urgency < $1.status.urgency }
  }
}

struct RemoveRepositoryQuestionView: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.kitMetrics) private var metrics
  @State private var read: RemoveRepositoryQuestion?
  let store: Store<RemoveRepositoryQuestion, RemoveRepositoryQuestion.Answer>

  var body: some View {
    let question = store.state
    KitDialog(
      question.title, text: question.text,
      actions: question.actions(isRead: read == question, cancel: { dismiss() }, send: { store.send($0) })
    ) {
      if !question.busy.isEmpty || !question.scriptFacts.isEmpty {
        ShortList {
          VStack(alignment: .leading, spacing: 0) {
            BusyWorktreeRows(items: question.busy)
            if !question.scriptFacts.isEmpty {
              KitFactList(question.scriptFacts).padding([.horizontal, .top], metrics.space2)
            }
          }
        }
        .padding(.horizontal, -metrics.space2)
      }
    }
    .pausesAnswer(to: question, read: $read)
  }
}

/// The worktrees a question is about, and what runs in each.
struct BusyWorktreeRows: View {
  let items: [ArchiveQuestionFeature.Item]

  var body: some View {
    ForEach(items) { item in
      KitRow(
        .name(item.subject.worktree), mark: .status(item.status), subtitle: item.summary,
        repository: item.repositoryName
      )
      .help([item.subject.worktree, item.summary].compactMap(\.self).joined(separator: "\n"))
    }
  }
}
