import AppKit
import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

struct FailedRepositoryDetailView: View {
  let repositoryID: Repository.ID
  let failureMessage: String?
  let requestRemove: () -> Void

  var body: some View {
    let path = URL(fileURLWithPath: repositoryID.rawValue).standardizedFileURL.path(percentEncoded: false)
    ContentUnavailableView {
      Label("Repository unavailable", systemImage: "exclamationmark.triangle.fill")
        .foregroundStyle(.pink)
    } description: {
      VStack(spacing: 6) {
        Text("Restore the repository to keep working here, or remove it from Supacode.")
        // Diagnostic surface for the underlying load failure (permission denied,
        // missing dir, etc) without disrupting the uniform layout.
        Text(path)
          .monospaced()
          .textSelection(.enabled)
          .help(failureMessage ?? "")
      }
    } actions: {
      Button(
        "Remove Repository…",
        systemImage: "folder.badge.minus",
        role: .destructive,
        action: requestRemove
      )
      .help("Remove this repository from Supacode. Files on disk are untouched.")
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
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
          KitEmptyState("Loading repositories", text: seconds < 3 ? nil : "Still reading, \(seconds) seconds.")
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
