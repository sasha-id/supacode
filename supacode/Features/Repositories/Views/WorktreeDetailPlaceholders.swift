import AppKit
import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

struct FailedRepositoryDetailView: View {
  let repositoryID: Repository.ID
  let store: StoreOf<RepositoriesFeature>

  var body: some View {
    let problem = store.state.problem(of: repositoryID)
    let isRemote = RepositoriesFeature.parseRemoteRoot(repositoryID.rawValue) != nil
    KitEmptyState(problem.reason, text: problem.detail, icon: isRemote ? .offline : .folder) {
      if !problem.isRetrying {
        KitButton("Retry", kind: .primary, icon: .refresh, help: "Try to open this repository again") {
          store.send(.retryRepository(repositoryID))
        }
      }
      if isRemote {
        KitButton("Edit Connection…", help: "Edit the SSH server, port, user, or path") {
          store.send(.requestEditRemoteRepository(repositoryID))
        }
      }
      KitButton("Remove Repository…", kind: .destructive, help: "Remove this repository from Supacode") {
        store.send(.requestRemoveFailedRepository(repositoryID))
      }
    }
    .textSelection(.enabled)
  }
}

struct MissingWorktreeDetailView: View {
  let worktree: Worktree
  let checkAgain: () -> Void
  let requestDelete: () -> Void

  var body: some View {
    let path = worktree.location.workingDirectoryPath
    KitEmptyState(
      "The folder of \(worktree.name) is gone",
      text: "It was moved or deleted outside Supacode. It used to be at\n"
        + (worktree.host == nil ? (path as NSString).abbreviatingWithTildeInPath : path),
      icon: .folder
    ) {
      KitButton("Check Again", kind: .primary, icon: .refresh, help: "Look for the folder again", action: checkAgain)
      KitButton("Delete Worktree…", help: "Delete this worktree from Supacode", action: requestDelete)
    }
  }
}

/// How far the first load of the local repositories is. Only the page below reads it, and no load waits for it.
@MainActor
@Observable
final class RepositoryLoadProgress {
  static let shared = RepositoryLoadProgress()

  private(set) var count = 0
  private(set) var unread: Set<URL> = []

  func begin(_ roots: [URL]) {
    count = roots.count
    unread = Set(roots)
  }

  func didRead(_ root: URL) {
    if unread.contains(root) { unread.remove(root) }
  }

  var title: String {
    count == 0 ? "Loading repositories" : "Loading \(count) \(count == 1 ? "repository" : "repositories")"
  }

  /// First how many are ready, and after three seconds what takes so long.
  func text(after seconds: Int) -> String? {
    if seconds >= 3 {
      let name = unread.first.map { ($0.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath }
      return "Still reading\(name.map { " \($0)" } ?? ""), \(seconds) seconds."
    }
    let ready = count - unread.count
    return ready == 0 ? nil : "\(ready) \(ready == 1 ? "is" : "are") ready."
  }
}

/// While the repositories are read after a start. Says nothing for the first half second, as that is mostly enough.
struct DetailPlaceholderView: View {
  private static let clock = ContinuousClock()
  @State private var start = Date.now
  @State private var isShown = false

  var body: some View {
    Group {
      if isShown {
        TimelineView(.periodic(from: start, by: 1)) { context in
          let seconds = Int(context.date.timeIntervalSince(start))
          let progress = RepositoryLoadProgress.shared
          KitEmptyState(progress.title, text: progress.text(after: seconds))
        }
      } else {
        Color.clear
      }
    }
    .task {
      try? await Self.clock.sleep(for: .milliseconds(500))
      isShown = true
    }
  }
}
