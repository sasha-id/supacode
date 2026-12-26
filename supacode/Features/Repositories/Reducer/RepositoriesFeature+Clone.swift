import ComposableArchitecture
import Foundation
import Sharing
import SupacodeSettingsShared

extension RepositoriesFeature.CancelID {
  static func clone(_ id: RepositoryClone.ID) -> String { "repositories.clone.\(id)" }
}

extension RepositoriesFeature {
  /// Dedicated reducer for the clone form, split out so its `ifLet` child reducer
  /// runs before the delegate handler nils the presented state.
  var cloneRepositoryFormReducer: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .requestCloneRepository:
        @Shared(.appStorage("lastCloneLocationPath")) var lastCloneLocationPath = ""
        // Seed with the last-used parent so a burst of clones doesn't re-pick the
        // folder each time; fall back to home on first run.
        let seededLocation =
          lastCloneLocationPath.isEmpty
          ? FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)
          : lastCloneLocationPath
        state.cloneRepositoryForm = CloneRepositoryFormFeature.State(cloneLocationPath: seededLocation)
        return .none

      case .cloneRepositoryForm(.presented(.delegate(.clone(let request)))):
        // Two at once would each take the other's folder for a leftover of its own.
        let path = Self.comparablePath(request.destination)
        let same = state.clones.first { Self.comparablePath($0.request.destination) == path }
        guard same?.isRunning != true else {
          state.cloneRepositoryForm?.cloneFailureMessage = "Supacode is already cloning into this folder."
          return .none
        }
        if let same { state.clones.remove(id: same.id) }
        let clone = RepositoryClone(id: uuid(), request: request)
        state.clones.append(clone)
        state.cloneRepositoryForm?.cloneID = clone.id
        return cloning(clone)

      case .cloneRepositoryForm(.presented(.delegate(.cancel))), .cloneRepositoryForm(.dismiss):
        let cloneID = state.cloneRepositoryForm?.cloneID
        state.cloneRepositoryForm = nil
        return cloneID.map { .send(.clone($0, .cancelTapped)) } ?? .none

      case .clone(let id, let event):
        return reduceClone(id, event, state: &state)

      default:
        return .none
      }
    }
  }

  private func reduceClone(
    _ id: RepositoryClone.ID, _ event: RepositoryClone.Event, state: inout State
  ) -> Effect<Action> {
    guard var clone = state.clones[id: id] else { return .none }
    let isInSheet = state.cloneRepositoryForm?.cloneID == id
    switch event {
    case .progress(let text):
      state.clones[id: id]?.progress = text
      // The server has answered: the sheet has nothing left to ask.
      if isInSheet { state.cloneRepositoryForm = nil }
      return .none

    case .finished(let root):
      state.clones.remove(id: id)
      if isInSheet { state.cloneRepositoryForm = nil }
      @Shared(.appStorage("lastCloneLocationPath")) var lastCloneLocationPath = ""
      // Drop the directory URL's trailing slash so the remembered parent matches
      // the slash-free format the folder picker writes.
      var parent = clone.request.destination.deletingLastPathComponent().path(percentEncoded: false)
      if parent.count > 1, parent.hasSuffix("/") {
        parent.removeLast()
      }
      $lastCloneLocationPath.withLock { $0 = parent }
      // A refresh that starts while it opens loads these, and it ends the opening.
      if !state.repositoryRoots.contains(where: { Self.comparablePath($0) == Self.comparablePath(root) }) {
        state.repositoryRoots.append(root)
      }
      return .send(.openRepositories([root]))

    case .failed(let message):
      if isInSheet {
        state.clones.remove(id: id)
        state.cloneRepositoryForm?.cloneID = nil
        state.cloneRepositoryForm?.cloneFailureMessage = message
      } else {
        state.clones[id: id]?.failure = message
      }
      return .none

    case .cancelTapped:
      state.clones.remove(id: id)
      // Git ends, and then what it left is deleted.
      return .cancel(id: CancelID.clone(id))

    case .retryTapped:
      guard !clone.isRunning else { return .none }
      clone.failure = nil
      clone.progress = "Connecting…"
      state.clones[id: id] = clone
      return cloning(clone)
    }
  }

  private func cloning(_ clone: RepositoryClone) -> Effect<Action> {
    let id = clone.id
    let request = clone.request
    let cloneStream = gitClient.cloneStream
    let repoRoot = gitClient.repoRoot
    return .run { [repositoryPersistence] send in
      var throttle = WorktreeCreationProgressUpdateThrottle(stride: 4)
      var progress: String?
      do {
        for try await event in cloneStream(request.url, request.destination, request.branch, request.depth) {
          switch event {
          case .outputLine(let line):
            guard let text = RepositoryClone.progressText(line.text), text != progress else { continue }
            progress = text
            if throttle.recordLine() { await send(.clone(id, .progress(text))) }
          case .finished(let directory):
            let root = (try? await repoRoot(directory)) ?? directory
            // Kept before it is opened, which a refresh can end.
            let known = await repositoryPersistence.loadRoots()
            await repositoryPersistence.saveRoots(
              RepositoryPathNormalizer.normalize(known + [root.path(percentEncoded: false)]))
            await send(.clone(id, .finished(root)))
            return
          }
        }
        await send(.clone(id, .failed("Git could not clone it.")))
      } catch is CancellationError {
        // Cancelled by hand, and its row is gone.
      } catch {
        let message = await RepositoryClone.failureText(error, progress: progress)
        await send(.clone(id, .failed(message)))
      }
    }
    .cancellable(id: CancelID.clone(id))
  }

  /// The file system takes "Repo" and "repo" for the same folder.
  private static func comparablePath(_ url: URL) -> String {
    url.standardizedFileURL.pathComponents.joined(separator: "/").lowercased()
  }
}
