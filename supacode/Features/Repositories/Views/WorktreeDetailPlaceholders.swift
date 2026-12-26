import AppKit
import ComposableArchitecture
import OrderedCollections
import Sharing
import SupacodeSettingsFeature
import SupacodeSettingsShared
import SwiftUI

private struct FailedRepositoryDetailView: View {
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

private struct MissingWorktreeDetailView: View {
  let worktree: Worktree
  let requestDelete: () -> Void

  var body: some View {
    ContentUnavailableView {
      Label("Working directory missing", systemImage: "exclamationmark.triangle.fill")
        .foregroundStyle(.orange)
    } description: {
      VStack(spacing: 6) {
        Text("Restore the directory to keep working here, or delete this worktree to clean up.")
        Text(worktree.workingDirectory.path(percentEncoded: false))
          .monospaced()
          .textSelection(.enabled)
      }
    } actions: {
      Button("Delete Worktree…", systemImage: "trash", role: .destructive, action: requestDelete)
        .help("Delete this worktree from Supacode.")
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

private struct DetailPlaceholderView: View {
  @State private var messageIndex = Int.random(in: 0..<Self.messages.count)

  private static let messages = [
    "Preparing your worktree…",
    "Getting your agents ready…",
    "Syncing git state…",
    "Indexing branches…",
    "Staging your workspace…",
    "Orchestrating terminals…",
    "Spinning up runners…",
    "Warming up shells…",
    "Aligning refs…",
    "Assembling task graph…",
    "Tuning buffers…",
    "Hydrating caches…",
    "Resolving merge conflicts telepathically…",
    "Teaching agents to say less…",
    "Removing \"you're absolutely right!\"…",
    "Evicting polite overcommit…",
    "Reducing agent flattery…",
    "Sharpening code opinions…",
    "Making the bots decisive…",
    "Debouncing Claude Code pleasantries…",
    "Calibrating Codex confidence…",
    "Pruning Claude Code hedges…",
    "Clearing Codex verbosity…",
    "Convincing Copilot to stop guessing…",
    "Telling Cursor to read the error message…",
    "Revoking Gemini's thesaurus access…",
  ]

  var body: some View {
    VStack(spacing: 12) {
      ProgressView()
        .controlSize(.large)
      Text(Self.messages[messageIndex])
        .appFont(.title3)
        .foregroundStyle(.secondary)
        .contentTransition(.numericText())
        .shimmer(isActive: true)
    }
    .multilineTextAlignment(.center)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .task {
      let clock = ContinuousClock()
      while !Task.isCancelled {
        try? await clock.sleep(for: .seconds(1.8))
        withAnimation(.easeInOut(duration: 0.25)) {
          // Pick a random index that differs from the current one.
          var next = Int.random(in: 0..<Self.messages.count - 1)
          if next >= messageIndex { next += 1 }
          messageIndex = next
        }
      }
    }
  }
}
