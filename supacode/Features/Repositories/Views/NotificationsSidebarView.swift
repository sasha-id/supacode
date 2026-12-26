import AppKit
import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// The sidebar's other content: what agents and terminals reported. Reads the
/// notification cache in its own body, so notifications invalidate only this list.
struct NotificationsSidebarView: View {
  let store: StoreOf<RepositoriesFeature>
  let terminalManager: WorktreeTerminalManager

  var body: some View {
    let groups = store.toolbarNotificationGroupsCache
    NotificationsInspectorContent(
      groups: groups,
      onSelectNotification: { show($1.surfaceID, in: $0) },
      onSelectSurface: { show($1, in: $0) },
      onDismissAll: {
        for repositoryGroup in groups {
          for worktreeGroup in repositoryGroup.worktrees {
            terminalManager.hostIfExists(for: worktreeGroup.id)?
              .dismissAllNotifications()
          }
        }
      }
    )
  }

  private func show(_ surfaceID: UUID, in worktreeID: Worktree.ID) {
    store.send(.agentStatus(.show(worktreeID: worktreeID, surfaceID: surfaceID)))
  }
}

private struct NotificationsInspectorContent: View {
  let groups: [ToolbarNotificationRepositoryGroup]
  let onSelectNotification: (Worktree.ID, WorktreeTerminalNotification) -> Void
  let onSelectSurface: (Worktree.ID, UUID) -> Void
  let onDismissAll: () -> Void

  var body: some View {
    let count = groups.reduce(0) { $0 + $1.notificationCount }
    let unseenCount = groups.flatMap(\.worktrees).reduce(0) { $0 + $1.unseenNotificationCount }
    // `List` virtualizes rows (NSTableView), so a large backlog builds only the
    // on-screen rows on open, never the whole log or its markdown bodies.
    List {
      ForEach(groups) { repository in
        ForEach(repository.worktrees) { worktree in
          Section {
            ForEach(worktree.notifications) { notification in
              NotificationRow(
                notification: notification,
                worktreeID: worktree.id,
                onSelect: onSelectNotification
              )
            }
            // A surface whose unread notifications were all pruned by the cap
            // still needs a way back, so synthesize one row per orphaned surface.
            ForEach(worktree.prunedUnseenSurfaces) { surface in
              PrunedNotificationRow(
                surface: surface,
                worktreeID: worktree.id,
                onSelect: onSelectSurface
              )
            }
          } header: {
            NotificationWorktreeHeader(repository: repository, worktree: worktree)
          }
        }
      }
    }
    .listStyle(.inset)
    // Let the window's terminal background (set in WindowChromeApplier) show through.
    .scrollContentBackground(.hidden)
    .scrollEdgeEffectStyle(.soft, for: .all)
    // The header bar sits only over the list, so it scrolls under it for the
    // native top blur; the empty state reserves no bar.
    .safeAreaBar(edge: .top) {
      if !groups.isEmpty {
        HStack {
          Text("Notifications")
            .appFont(.headline)
          Spacer()
          Button("Dismiss All", action: onDismissAll)
            .buttonStyle(.borderless)
            .disabled(count == 0 && unseenCount == 0)
            .help("Dismiss all notifications.")
        }
        .padding(.horizontal)
        .padding(.vertical)
      }
    }
    // Empty state as a background so it fills the whole pane (past the safe area)
    // instead of being offset by the reserved bar.
    .background {
      if groups.isEmpty {
        ContentUnavailableView(
          "No Notifications",
          systemImage: "bell.slash",
          description: Text("Agent and terminal notifications appear here.")
        )
      }
    }
  }
}

/// Section header mirroring the sidebar's row identity: colored repo name,
/// folder glyph for folder repos, and the worktree's sidebar title.
private struct NotificationWorktreeHeader: View {
  let repository: ToolbarNotificationRepositoryGroup
  let worktree: ToolbarNotificationWorktreeGroup

  var body: some View {
    HStack(spacing: 5) {
      if repository.isFolder {
        Image(systemName: "folder")
          .resizable()
          .aspectRatio(contentMode: .fit)
          .frame(width: 14, height: 14)
          .foregroundStyle(.secondary)
          .accessibilityHidden(true)
      } else {
        Image(worktree.pullRequestIcon.assetName)
          .renderingMode(.template)
          .resizable()
          .aspectRatio(contentMode: .fit)
          .frame(width: 14, height: 14)
          .foregroundStyle(worktree.pullRequestIcon.color)
          .help(worktree.pullRequestIcon.statusDescription)
          .accessibilityLabel(worktree.pullRequestIcon.statusDescription)
      }
      // Repo keeps layout priority so the colored tag doesn't truncate first,
      // mirroring the sidebar highlight subtitle.
      Text(repository.name)
        .foregroundStyle(repositoryStyle)
        .layoutPriority(1)
      // A folder's synthetic worktree repeats the repo name; skip the trail.
      if !repository.isFolder {
        Text(verbatim: "·")
          .foregroundStyle(.tertiary)
        Text(worktree.name)
          .foregroundStyle(.secondary)
      }
    }
    .appFont(.subheadline, weight: .medium)
    .lineLimit(1)
    .textCase(nil)
  }

  private var repositoryStyle: AnyShapeStyle {
    repository.color.map { AnyShapeStyle($0.color) } ?? AnyShapeStyle(.secondary)
  }
}

private struct NotificationRow: View {
  let notification: WorktreeTerminalNotification
  let worktreeID: Worktree.ID
  let onSelect: (Worktree.ID, WorktreeTerminalNotification) -> Void

  var body: some View {
    // Notification titles are the agent slug ("claude", "codex", …) when the
    // notification came from an agent; show its mark and display name instead.
    let agent = SkillAgent(rawValue: notification.title.lowercased())
    let title = agent?.displayName ?? (notification.title.isEmpty ? "Terminal" : notification.title)
    Button {
      onSelect(worktreeID, notification)
    } label: {
      HStack(alignment: .top, spacing: 10) {
        NotificationSourceIcon(agent: agent)
          .padding(.top, 1)
        VStack(alignment: .leading, spacing: 2) {
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title)
              .appFont(.subheadline, weight: .semibold)
              .foregroundStyle(notification.isRead ? Color.secondary : Color.primary)
              .lineLimit(1)
            Spacer(minLength: 6)
            // Self-updating relative time; no shared clock needed, so a row's
            // markdown body is never re-parsed just to advance the timestamp.
            Text(notification.createdAt, style: .relative)
              .appFont(.caption)
              .foregroundStyle(.tertiary)
              .lineLimit(1)
              .fixedSize()
            // Unread indicator, matching the sidebar; reserves space when read so rows align.
            Circle()
              .fill(notification.isRead ? AnyShapeStyle(.clear) : AnyShapeStyle(.orange))
              .frame(width: 6, height: 6)
              .accessibilityHidden(true)
          }
          if !notification.body.isEmpty {
            Text(Self.markdown(notification.body))
              .appFont(.callout)
              .foregroundStyle(notification.isRead ? Color.secondary : Color.primary)
              .fixedSize(horizontal: false, vertical: true)
              .frame(maxWidth: .infinity, alignment: .leading)
          }
        }
      }
      .padding(.vertical, 4)
      .contentShape(.rect)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .buttonStyle(.plain)
  }

  private static func markdown(_ string: String) -> AttributedString {
    (try? AttributedString(
      markdown: string,
      options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    )) ?? AttributedString(string)
  }
}

/// Synthesized row for a surface whose unread notifications the cap already
/// pruned from the log. Keeps the unread reachable: tapping focuses the surface.
private struct PrunedNotificationRow: View {
  let surface: WorktreeUnseenSurface
  let worktreeID: Worktree.ID
  let onSelect: (Worktree.ID, UUID) -> Void

  var body: some View {
    Button {
      onSelect(worktreeID, surface.id)
    } label: {
      HStack(alignment: .top, spacing: 10) {
        NotificationSourceIcon(agent: nil)
          .padding(.top, 1)
        VStack(alignment: .leading, spacing: 2) {
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title)
              .appFont(.subheadline, weight: .semibold)
              .foregroundStyle(.primary)
              .lineLimit(1)
            Spacer(minLength: 6)
            Circle()
              .fill(.orange)
              .frame(width: 6, height: 6)
              .accessibilityHidden(true)
          }
          Text("Cleared per your Notification settings.")
            .appFont(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
      .padding(.vertical, 4)
      .contentShape(.rect)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .buttonStyle(.plain)
  }

  private var title: String {
    surface.count == 1 ? "1 unread notification" : "\(surface.count) unread notifications"
  }
}

/// Leading source glyph: the agent's mark when the notification came from an
/// agent, otherwise a neutral bell in the same circular chrome so rows align.
private struct NotificationSourceIcon: View {
  let agent: SkillAgent?
  @Environment(\.pixelLength) private var pixelLength

  var body: some View {
    if let agent {
      AgentBadgeView(agent: agent, size: 22)
    } else {
      Image(systemName: "bell.fill")
        .appFont(.caption2)
        .foregroundStyle(.secondary)
        .frame(width: 22, height: 22)
        .background(.bar, in: .circle)
        .overlay(Circle().strokeBorder(.separator, lineWidth: pixelLength))
        .accessibilityHidden(true)
    }
  }
}
