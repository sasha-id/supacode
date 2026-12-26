import ComposableArchitecture
import Foundation
import IdentifiedCollections
import OrderedCollections
import SupacodeSettingsShared

/// Extracted removal pipeline — the types that model the
/// request/confirm/drain/terminal flow for folder + git-section
/// removals, plus the helper functions the reducer body calls on
/// that flow. Pure move from `RepositoriesFeature.swift`; the
/// reducer body (which must live in one place because Swift
/// reducers don't support split bodies) still drives this from the
/// main file.
///
/// Keeps `RepositoriesFeature.swift` below the scroll-threshold
/// where "find the handler for action X" becomes a file-wide search.

extension RepositoriesFeature {
  /// What actually happens on disk when a delete request resolves.
  /// One closed sum for the four real outcomes — this replaces the
  /// former 2×2 split between the user-facing `DeleteAction` choice
  /// and the recorded `RemovalIntent`, which could encode
  /// impossible combinations like `(git worktree, .unlink)` and
  /// gave `.delete` two different meanings depending on target
  /// kind.
  ///
  /// `.gitWorktreeDelete` removes the worktree directory (and
  /// optionally its branch) and is per-worktree; the other three
  /// are repo-level and drop the whole section from Supacode, with
  /// `.folderTrash` additionally moving the folder to the Trash.
  enum DeleteDisposition: Hashable, Sendable {
    case gitWorktreeDelete
    case gitRepositoryUnlink
    case folderUnlink
    case folderTrash

    /// Whether the disposition targets a folder repository. Used
    /// by the delete-script pipeline to decide whether a
    /// completion should drain the repo-level batch aggregator.
    var isFolder: Bool {
      switch self {
      case .gitWorktreeDelete, .gitRepositoryUnlink: false
      case .folderUnlink, .folderTrash: true
      }
    }

    /// Whether the disposition removes an entire repo from state
    /// (true for every case except the per-worktree git delete).
    /// Only repo-level dispositions are ever stored in
    /// `removingRepositoryIDs`.
    var isRepositoryLevel: Bool {
      switch self {
      case .gitWorktreeDelete: false
      case .gitRepositoryUnlink, .folderUnlink, .folderTrash: true
      }
    }
  }

  /// Opaque identifier for a batch of repo-level removals. Minted
  /// by the confirm handler so each concurrent flow owns its own
  /// aggregator and they can't clobber one another.
  typealias BatchID = UUID

  /// Per-repo bookkeeping for an in-flight repo-level removal.
  /// Couples the user-confirmed disposition with the owning batch
  /// id so the aggregator can drain the right batch when each
  /// target's `.repositoryRemovalCompleted` lands.
  struct RepositoryRemovalRecord: Equatable, Sendable {
    let disposition: DeleteDisposition
    let batchID: BatchID
  }

  /// Accumulates per-target completion signals for a bulk
  /// repo-level deletion so the reducer can fire a single terminal
  /// `.repositoriesRemoved([ids], ...)` after the whole batch
  /// drains. `pending` starts populated with every target the
  /// confirm handler accepted; each `.repositoryRemovalCompleted`
  /// removes its ID and (on `.success`) appends to `succeeded`.
  /// `selectionWasRemoved` is OR'ed across targets so the sidebar
  /// selection resets exactly once at the terminal.
  struct ActiveRemovalBatch: Equatable, Sendable {
    let id: BatchID
    var pending: Set<Repository.ID>
    var succeeded: [Repository.ID] = []
    var selectionWasRemoved: Bool = false
    /// Per-target failure messages collected as completions drain.
    /// Surfaced in a single consolidated alert when the batch
    /// finishes so bulk trash failures don't clobber each other
    /// via per-target `.presentAlert` races.
    var failureMessagesByRepositoryID: [Repository.ID: String] = [:]
    /// Set to `true` when any target in the batch reported a
    /// `.failureSilent` outcome — i.e. a failure whose caller
    /// already set `state.alert` directly (blocking-script
    /// failure, user cancel, kind-flip). At drain time the
    /// aggregator uses this to avoid overwriting the caller's
    /// alert with the consolidated trash alert; any accumulated
    /// trash-failure messages are logged instead so they stay
    /// visible in telemetry without clobbering the UI.
    var hasSilentFailure: Bool = false
  }

  /// What a per-target `.repositoryRemovalCompleted` signal reports
  /// back to the batch aggregator. Split into three cases so the
  /// type system distinguishes "caller owns the alert" (silent
  /// failure) from "aggregator owns the alert" (failure with a
  /// user-facing message) — previously folded into a single
  /// `.failure(message: String?)` case where `nil` meant the
  /// former. With the silent variant separated, the aggregator can
  /// never accidentally overwrite a script-failure alert that
  /// shares a batch with a trash failure.
  enum RemovalOutcome: Equatable, Sendable {
    /// Target completed cleanly. Aggregator appends to
    /// `batch.succeeded` and the terminal `.repositoriesRemoved`
    /// prunes it from state.
    case success
    /// Target failed AND the caller has already set `state.alert`
    /// (e.g. blocking-script failure, user-cancelled confirm,
    /// kind-flip after `git init`). Aggregator drains the target
    /// without touching `state.alert` and without contributing to
    /// the consolidated trash-failure alert.
    case failureSilent
    /// Target failed with a user-facing explanation the aggregator
    /// should include in the consolidated alert (primarily
    /// `FileManager.trashItem` errors). The aggregator coalesces
    /// parallel `.failureWithMessage` outcomes into a single alert
    /// so each failure doesn't overwrite the last via per-target
    /// `.presentAlert` races.
    case failureWithMessage(String)
  }

  /// Git-only sidebar actions that can be dispatched against a
  /// folder row (hotkey, deeplink). Drives
  /// `folderIncompatibleAlert` so every entry point presents the
  /// same precise copy ("Archive only applies to git repositories.")
  /// instead of a generic "Action not available." Shared between
  /// this feature's hotkey handlers and the `AppFeature` deeplink
  /// layer so the copy can't drift.
  enum FolderIncompatibleAction: Equatable, Sendable {
    case archive
    case unarchive

    var displayName: String {
      switch self {
      case .archive: "Archive"
      case .unarchive: "Unarchive"
      }
    }

    /// Single source of truth for the "git-only action dispatched
    /// against a folder" alert copy. Both the reducer's
    /// `folderIncompatibleAlert` helper and `AppFeature`'s
    /// deeplink folder-rejection handler consume this — the
    /// `AlertState<Alert>` shape diverges between the two features
    /// (different `Alert` action types), but the title / message
    /// strings must stay identical so users see the same wording
    /// regardless of entry point.
    var alertCopy: (title: String, message: String) {
      ("\(displayName) not available", "\(displayName) only applies to git repositories.")
    }
  }
}

extension RepositoriesFeature {
  /// Shared failure tail for `.deleteScriptCompleted` cancel /
  /// non-zero-exit branches. Folder removals drain the batch so
  /// bulk aggregations don't hang; the aggregator is responsible
  /// for clearing `removingRepositoryIDs` on failure (lookup needs
  /// the record to find the batch). Git worktree deletes have no
  /// repo-level record so this is a no-op for them.
  ///
  /// Resolves the owning repo id from stored state
  /// (`removingRepositoryIDs`) rather than `state.repositories`,
  /// so a concurrent reload / `.removeFailedRepository` race that
  /// pruned the live repo mid-script can't orphan the batch.
  /// A folder repo's synthetic worktree id is its repo root path,
  /// which equals the repo id, so the recovery is a direct rewrap;
  /// the `disposition.isFolder` gate confirms this is a folder removal.
  func signalFolderRemovalFailure(
    worktreeID: Worktree.ID,
    state: inout State
  ) -> Effect<Action> {
    let repositoryID = RepositoryID(worktreeID.rawValue)
    guard state.removingRepositoryIDs[repositoryID]?.disposition.isFolder == true
    else { return .none }
    return .send(
      .repositoryRemovalCompleted(
        repositoryID, outcome: .failureSilent, selectionWasRemoved: false))
  }

  /// Shared "Action not available" alert shown when archive /
  /// unarchive is dispatched against a folder repository. Multiple
  /// call sites produced the same `AlertState` inline before this
  /// helper existed; now they share one construction so the copy
  /// can't drift.
  func folderIncompatibleAlert(action: FolderIncompatibleAction) -> AlertState<Alert> {
    let copy = action.alertCopy
    return messageAlert(title: copy.title, message: copy.message)
  }

  /// Consolidated alert shown when one or more folder trashes
  /// fail within the same batch. Single-target: plain "Delete
  /// from disk failed" with the one error message (same UX as
  /// before). Multi-target: titled with the count, body lists
  /// each failing folder's name + error so users can see which
  /// folders stayed on disk and why.
  ///
  /// `namesByRepositoryID` is resolved by the aggregator at drain
  /// time (BEFORE `.repositoriesRemoved` prunes state) so the
  /// alert shows stable, user-recognizable folder names even if a
  /// concurrent reload removes the repo from `state.repositories`
  /// between the failure signal and the alert construction. Both
  /// fallback paths use the last path component of the repo id so
  /// single-target and multi-target copy stay visually consistent.
  func consolidatedTrashFailureAlert(
    failureMessagesByRepositoryID: [Repository.ID: String],
    namesByRepositoryID: [Repository.ID: String]
  ) -> AlertState<Alert> {
    func displayName(for id: Repository.ID) -> String {
      if let resolved = namesByRepositoryID[id], !resolved.isEmpty {
        return resolved
      }
      let fallback = URL(fileURLWithPath: id.rawValue).lastPathComponent
      return fallback.isEmpty ? id.rawValue : fallback
    }
    let count = failureMessagesByRepositoryID.count
    if count == 1, let (id, message) = failureMessagesByRepositoryID.first {
      return messageAlert(
        title: "Delete from disk failed",
        message: "Couldn't move \(displayName(for: id)) to the Trash: \(message)"
      )
    }
    let lines =
      failureMessagesByRepositoryID
      .map { id, message -> String in "• \(displayName(for: id)): \(message)" }
      .sorted()
      .joined(separator: "\n")
    return messageAlert(
      title: "Delete from disk failed for \(count) folders",
      message: "These folders stayed on disk:\n\n\(lines)"
    )
  }

  func folderRemovalEffect(
    repositoryID: Repository.ID,
    selectionWasRemoved: Bool,
    diskDeletionURL: URL?
  ) -> Effect<Action> {
    // Completion always routes through `.repositoryRemovalCompleted`
    // so the batch aggregator can decide whether to fire the bulk
    // terminal. For the trash path, the effect awaits the trash
    // operation before reporting completion — on failure we pass
    // the localized error message via
    // `RemovalOutcome.failureWithMessage` so the aggregator can
    // coalesce parallel failures into a single alert instead of
    // each overwriting `state.alert`.
    guard let diskDeletionURL else {
      return .send(
        .repositoryRemovalCompleted(
          repositoryID, outcome: .success, selectionWasRemoved: selectionWasRemoved))
    }
    return .run { send in
      do {
        try await Task.detached {
          try FileManager.default.trashItem(at: diskDeletionURL, resultingItemURL: nil)
        }.value
        await send(
          .repositoryRemovalCompleted(
            repositoryID, outcome: .success, selectionWasRemoved: selectionWasRemoved))
      } catch {
        repositoriesLogger.warning(
          "Failed to trash folder at \(diskDeletionURL.path(percentEncoded: false)): "
            + error.localizedDescription
        )
        await send(
          .repositoryRemovalCompleted(
            repositoryID,
            outcome: .failureWithMessage(error.localizedDescription),
            selectionWasRemoved: false
          ))
      }
    }
  }

  /// Every way to take a repository or folder out of Supacode asks here, and is checked again on the answer.
  var removalQuestionReducer: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .requestDeleteRepository(let repositoryID):
        ask(.repository(repositoryID), state: &state)
        return .none

      case .requestRemoveFailedRepository(let repositoryID):
        ask(.unloaded(repositoryID), state: &state)
        return .none

      case .removalQuestion(.presented(let answer)):
        guard let question = state.removalQuestion else { return .none }
        state.removalQuestion = nil
        var subject = question.subject
        switch subject {
        // It has loaded meanwhile, so now it is known what runs there.
        case .unloaded(let id) where state.repositories[id: id] != nil && !state.isUnavailable(id):
          subject = .repository(id)
        // The other way round: on a host that does not answer nothing ends.
        case .repository(let id) where state.isUnavailable(id):
          subject = .unloaded(id)
        default: break
        }
        guard var now = RemoveRepositoryQuestion(subject, origin: question.origin, in: state) else {
          return question.origin.map { .send(.deletionRefused($0)) } ?? .none
        }
        guard subject == question.subject, !now.goesBeyond(question) else {
          now.hasChanged = true
          state.removalQuestion = now
          return .none
        }
        switch question.subject {
        case .repository(let id): return .send(.confirmDeleteRepository(id))
        case .unloaded(let id): return .send(.removeFailedRepository(id))
        case .folders(let targets):
          let disposition: DeleteDisposition = answer == .trash ? .folderTrash : .folderUnlink
          return .send(.confirmDeleteSidebarItems(targets, disposition: disposition))
        }

      default:
        return .none
      }
    }
  }

  private func ask(_ subject: RemoveRepositoryQuestion.Subject, state: inout State) {
    // A second question would wait unseen behind the first.
    guard !state.isShowingDialog else { return }
    state.removalQuestion = RemoveRepositoryQuestion(subject, in: state)
  }

  /// Narrow generic message alert used by every dispatched alert
  /// path in this reducer (presentAlert, folder-incompatible,
  /// trash-failure fallback, delete-not-found). Lives here instead
  /// of on the main reducer so helpers in this extension can use
  /// it without exposing more private surface.
  func messageAlert(title: String, message: String) -> AlertState<Alert> {
    AlertState {
      TextState(title)
    } actions: {
      ButtonState(role: .cancel) {
        TextState("OK")
      }
    } message: {
      TextState(message)
    }
  }
}

extension RepositoriesFeature.State {
  /// A remote one that failed or is still being connected keeps an entry in `repositories`, without worktrees.
  func isUnavailable(_ id: Repository.ID) -> Bool {
    loadFailuresByID[id] != nil
      || (repositories[id: id]?.worktrees.isEmpty == true && resolvingRemoteRepositoryIDs.contains(id))
  }

  /// The window shows one at a time, so a question would wait unseen behind it.
  var isShowingDialog: Bool {
    alert != nil || deletionQuestion != nil || archiveQuestion != nil || removalQuestion != nil
      || pullRequestQuestion != nil
      || worktreeCreationPrompt != nil || renameBranchPrompt != nil || remoteConnectionForm != nil
      || cloneRepositoryForm != nil
  }

  /// `target` with what deleting it covers now, or `nil` once it is gone or busy.
  func checkedForDeletion(
    _ target: RepositoriesFeature.DeleteWorktreeTarget
  ) -> RepositoriesFeature.DeleteWorktreeTarget? {
    guard removingRepositoryIDs[target.repositoryID] == nil,
      let worktree = repositories[id: target.repositoryID]?.worktrees[id: target.worktreeID],
      (sidebarItems[id: worktree.id]?.lifecycle ?? .idle) == .idle
    else { return nil }
    @Shared(.settingsFile) var settingsFile
    var checked = target
    checked.worktree = worktree
    checked.deletesBranch =
      settingsFile.global.deleteBranchOnDeleteWorktree && worktree.isAttached && worktree.name != "HEAD"
    return checked
  }
}
