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
        let same = state.clones.first { $0.request.destination == request.destination }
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
      guard !clone.isCancelling else { return .none }
      state.clones[id: id]?.progress = text
      // The server has answered: the sheet has nothing left to ask.
      if isInSheet { state.cloneRepositoryForm = nil }
      return .none

    case .finished(let directory):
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
      return .send(.openRepositories([directory]))

    case .cancelled:
      state.clones.remove(id: id)
      return .none

    case .failed(let message):
      if clone.isCancelling {
        state.clones.remove(id: id)
      } else if isInSheet {
        state.clones.remove(id: id)
        state.cloneRepositoryForm?.cloneID = nil
        state.cloneRepositoryForm?.cloneFailureMessage = message
      } else {
        state.clones[id: id]?.failure = message
      }
      return .none

    case .cancelTapped:
      guard clone.isRunning else {
        state.clones.remove(id: id)
        return .none
      }
      state.clones[id: id]?.isCancelling = true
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
    let cancelID = CancelID.clone(id)
    let start = gitClient.clone
    return .run { send in
      let running = start(request.url, request.destination, request.branch, request.depth)
      await withTaskGroup(of: Void.self) { group in
        // Only this part is cancelled: the other one still has to hear that git has ended.
        group.addTask {
          try? await withTaskCancellation(id: cancelID) { try await Task.never() }
          running.terminate()
        }
        await send(.clone(id, Self.follow(running.events) { await send(.clone(id, .progress($0))) }))
        group.cancelAll()
      }
    }
  }

  /// Hands on the progress, and returns how it ended.
  private nonisolated static func follow(
    _ events: AsyncThrowingStream<GitCloneEvent, Error>, report: (String) async -> Void
  ) async -> RepositoryClone.Event {
    var throttle = WorktreeCreationProgressUpdateThrottle(stride: 4)
    var progress: String?
    do {
      for try await event in events {
        switch event {
        case .outputLine(let line):
          guard let text = RepositoryClone.progressText(line.text), text != progress else { continue }
          progress = text
          if throttle.recordLine() { await report(text) }
        case .finished(let directory):
          return .finished(directory)
        }
      }
      return .failed("Git could not clone it.")
    } catch is CancellationError {
      return .cancelled
    } catch {
      return .failed(await RepositoryClone.failureText(error, progress: progress))
    }
  }
}
