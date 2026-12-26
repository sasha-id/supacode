import AppKit
import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// Shown while the `git` binary itself is blocked, for example by an unaccepted Xcode license. It explains why the
/// repositories cannot be read, and has the command that helps and Retry.
struct GitEnvironmentErrorCardView: View {
  let error: GitEnvironmentError
  let store: StoreOf<RepositoriesFeature>

  var body: some View {
    if let retriedAt = store.gitRetriedAt, !store.isRefreshingWorktrees {
      TimelineView(.minute(after: retriedAt)) { context in
        card(isJustChecked: context.date.timeIntervalSince(retriedAt) < 60)
      }
    } else {
      card(isJustChecked: false)
    }
  }

  private func card(isJustChecked: Bool) -> some View {
    SidebarCard(
      title: error.title,
      text: "\(isJustChecked ? error.stillText : error.reason) Run this in Terminal, then retry.",
      isProblem: true,
      command: error.remedyCommand
    ) {
      KitButton("Retry", kind: .primary, help: "Check git again") { store.send(.retryGitEnvironment) }
    }
  }
}

extension TimelineSchedule where Self == ExplicitTimelineSchedule<[Date]> {
  /// Draws now and once more when the minute after `date` is over. `date` itself has to be in it: a `TimelineView`
  /// starts with the first date it is given, also when that is still to come.
  static func minute(after date: Date) -> Self { .explicit([date, date.addingTimeInterval(60)]) }
}

/// The look of a card at the foot of the sidebar.
struct SidebarCard<Actions: View>: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let title: String
  let text: String
  var isProblem = false
  var command: String?
  var onClose: (() -> Void)?
  @ViewBuilder let actions: Actions

  var body: some View {
    VStack(alignment: .leading, spacing: metrics.space2) {
      HStack(spacing: metrics.space2) {
        if isProblem { KitIcon(.warning).foregroundStyle(theme.color(for: .missing)) }
        Text(title).kitFont(.body, weight: .semibold).accessibilityAddTraits(.isHeader)
        Spacer(minLength: 0)
        if let onClose { KitToolButton(.close, label: "Do not show again", action: onClose) }
      }
      // Not `fixedSize`: the smallest window would be as high as the text in one column of letters.
      Text(text).foregroundStyle(theme.text2)
      if let command {
        HStack(spacing: metrics.scaled(7)) {
          Text(command)
            .kitFont(.mono)
            .lineLimit(1)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
          KitToolButton(.copy, label: "Copy command") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(command, forType: .string)
          }
        }
        .kitField()
      }
      actions
    }
    .kitFont(.body)
    .foregroundStyle(theme.text)
    .padding(EdgeInsets(top: 10, leading: metrics.space2, bottom: 12, trailing: metrics.space2))
    .frame(maxWidth: .infinity, alignment: .leading)
    .overlay(alignment: .top) { theme.line.frame(height: 1) }
    .padding(.horizontal, metrics.space2)
    .background(theme.frame)
  }
}
