import AppKit
import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// What is shown while a worktree is made or deleted, and when making it failed.
struct WorktreeLoadingView: View {
  let info: WorktreeLoadingInfo
  let store: StoreOf<RepositoriesFeature>

  var body: some View {
    switch info.kind {
    case .creating:
      // A new view for each, so that the keyboard and the clock belong to this one.
      WorktreeCreationView(info: info, store: store).id(info.worktreeID)
    case .removing(let isFolder):
      WorktreeJobView(
        title: "\(isFolder ? "Removing" : "Deleting") \(info.name)",
        text: isFolder ? nil : info.repositoryName.map { "Removing the folder in \($0)" }
      ) {
        EmptyView()
      } content: {
        EmptyView()
      } footer: {
        WorktreeJobNote(text: "You can go on working in other worktrees.")
      }
    }
  }
}

/// Reads the progress in its own body: its lines arrive while the detail around it stays as it is.
private struct WorktreeCreationView: View {
  let info: WorktreeLoadingInfo
  let store: StoreOf<RepositoriesFeature>
  @FocusState private var isFocused: Bool

  var body: some View {
    let pending = store.state.pendingWorktree(for: info.worktreeID)
    let steps = WorktreeCreationSteps(pending)
    let failure = pending?.failure
    let output = pending?.progress.liveOutputLines ?? []
    WorktreeJobView(
      title: pending?.progress.titleText ?? "Creating \(info.name)",
      text: "\(steps.position), \(detail(steps, progress: pending?.progress))",
      output: output
    ) {
      WorktreeElapsed(start: steps.start, end: steps.end, format: WorktreeCreationSteps.clock)
    } content: {
      if failure == nil {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(steps.items) { WorktreeCreationStepRow(item: $0) }
        }
      }
    } footer: {
      if failure != nil {
        FailedCreationActions(worktreeID: info.worktreeID, store: store)
          .buttonStyle(KitButtonStyle())
        if !output.isEmpty {
          KitButton("Copy Output", icon: .copy) { copy(output) }
        }
      } else if let pending {
        // Esc only works here, so only then it is shown.
        KitButton("Cancel", key: isFocused ? "Esc" : nil, help: "Stop and remove what was created", action: cancel)
        WorktreeJobNote(
          text: pending.reusesExistingBranch
            ? "Removes the folder again and leaves the branch." : "Removes the folder and the branch again.")
      }
    }
    .focusable(pending != nil && failure == nil)
    .focused($isFocused)
    .focusEffectDisabled()
    .onKeyPress(.escape, phases: .down) { _ in
      cancel()
      return .handled
    }
    .task {
      // Asked for in the sheet a moment ago. Another creation must not take Esc from what the person is typing in.
      if pending?.draft != nil { isFocused = true }
    }
  }

  private func detail(_ steps: WorktreeCreationSteps, progress: WorktreeCreationProgress?) -> String {
    if let failure = progress?.failure { return failure }
    // The output below says what git does; until there is any, the progress does.
    if let progress, progress.liveOutputLines.isEmpty { return Self.lowercasedStart(progress.detailText) }
    let title = Self.lowercasedStart(steps.currentTitle)
    return info.repositoryName.map { "\(title) in \($0)" } ?? title
  }

  private static func lowercasedStart(_ text: String) -> String {
    text.prefix(1).lowercased() + text.dropFirst()
  }

  private func cancel() {
    guard store.state.pendingWorktree(for: info.worktreeID)?.failure == nil else { return }
    store.send(.cancelPendingWorktree(info.worktreeID))
  }

  private func copy(_ output: [String]) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(output.joined(separator: "\n"), forType: .string)
  }
}

private struct WorktreeCreationStepRow: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let item: WorktreeCreationSteps.Item

  var body: some View {
    HStack(spacing: metrics.scaled(9)) {
      switch item.state {
      case .done: KitIcon(.check)
      case .current: KitStatusMark(.working)
      case .next: KitStatusMark(.idle)
      }
      Text(item.title).lineLimit(1)
      if item.state != .next {
        WorktreeElapsed(start: item.start, end: item.end, format: WorktreeCreationSteps.duration)
      }
    }
    .foregroundStyle(item.state == .current ? theme.text : theme.text2)
    .frame(height: metrics.control)
    .accessibilityElement(children: .combine)
  }
}

/// The only view that follows the clock, and only while something lasts.
private struct WorktreeElapsed: View {
  @Environment(\.kitTheme) private var theme
  let start: Date?
  let end: Date?
  let format: (TimeInterval) -> String

  var body: some View {
    if let start {
      Group {
        if let end {
          Text(format(end.timeIntervalSince(start)))
        } else {
          TimelineView(.periodic(from: start, by: 1)) { context in
            Text(format(context.date.timeIntervalSince(start)))
          }
        }
      }
      .kitFont(.mono)
      .foregroundStyle(theme.text2)
      .fixedSize()
    }
  }
}

private struct WorktreeJobNote: View {
  @Environment(\.kitTheme) private var theme
  let text: String

  var body: some View { Text(text).foregroundStyle(theme.text2) }
}

/// Title, how long it takes, what is done, the last output, and what one can do.
private struct WorktreeJobView<Time: View, Content: View, Footer: View>: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let title: String
  let text: String?
  let output: [String]
  let time: Time
  let content: Content
  let footer: Footer

  init(
    title: String, text: String?, output: [String] = [],
    @ViewBuilder time: () -> Time,
    @ViewBuilder content: () -> Content,
    @ViewBuilder footer: () -> Footer
  ) {
    self.title = title
    self.text = text
    self.output = output
    self.time = time()
    self.content = content()
    self.footer = footer()
  }

  var body: some View {
    VStack(alignment: .leading, spacing: metrics.space4) {
      HStack(alignment: .top, spacing: metrics.space3) {
        VStack(alignment: .leading, spacing: metrics.scaled(3)) {
          Text(title).kitFont(.title).lineLimit(2).truncationMode(.middle).accessibilityAddTraits(.isHeader)
          if let text { Text(text).foregroundStyle(theme.text2).lineLimit(5).textSelection(.enabled) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        time.padding(.top, metrics.scaled(3))
      }
      content
      if !output.isEmpty { WorktreeJobOutput(lines: output) }
      HStack(spacing: metrics.scaled(10)) { footer }
    }
    .kitFont(.body)
    .foregroundStyle(theme.text)
    .frame(maxWidth: metrics.scaled(600))
    .padding(metrics.space5)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

/// The last lines a program wrote, one line each.
private struct WorktreeJobOutput: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let lines: [String]

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: KitMetrics.panelRadius)
    // Bounded: a program can write a line of any length.
    let text = lines.suffix(8).map { String($0.prefix(300)) }
    VStack(alignment: .leading, spacing: metrics.scaled(3)) {
      ForEach(Array(text.enumerated()), id: \.offset) { _, line in
        Text(verbatim: line).lineLimit(1).truncationMode(.middle)
      }
    }
    .kitFont(.mono)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, metrics.space3)
    .padding(.vertical, metrics.scaled(10))
    .background(theme.frame, in: shape)
    .overlay { shape.strokeBorder(theme.line).allowsHitTesting(false) }
    .textSelection(.enabled)
  }
}
