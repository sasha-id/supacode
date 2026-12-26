import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// What the toolbar says about the agents of one worktree.
struct ToolbarAgentState: Equatable {
  struct Others: Hashable {
    let status: ActivityStatus
    let count: Int
  }

  let activity: ActivityState
  /// The agent the shown state belongs to; nil when a program or the worktree itself is the reason.
  let agent: AgentStatus?
  let question: String?
  /// The remaining agents by state, most urgent first.
  let others: [Others]

  init(row: SidebarItemFeature.State) {
    let shown = Self.shown(in: row)
    activity = row.activity
    agent = shown
    // Only a waiting agent reads the notifications, so they do not redraw any other state.
    if let shown, shown.state.status == .waiting {
      question = AgentQuestion.text(for: shown, in: Array(row.notifications))
    } else {
      question = nil
    }
    others = Self.others(in: row)
  }

  /// All of them as one number, at the most urgent state.
  var othersInOne: [Others] {
    others.first.map { [Others(status: $0.status, count: others.reduce(0) { $0 + $1.count })] } ?? []
  }

  static func others(in row: SidebarItemFeature.State) -> [Others] {
    let shown = Self.shown(in: row)
    return Dictionary(grouping: agents(in: row).filter { $0.id != shown?.id }, by: \.state.status)
      .map { Others(status: $0.key, count: $0.value.count) }
      .sorted { $0.status.urgency < $1.status.urgency }
  }

  private static func agents(in row: SidebarItemFeature.State) -> [AgentStatus] {
    row.lifecycle == .idle && !row.isMissing ? row.agentSnapshot.statuses : []
  }

  private static func shown(in row: SidebarItemFeature.State) -> AgentStatus? {
    let activity = row.activity
    return row.failure == nil ? agents(in: row).first { $0.state == activity } : nil
  }

  func showAction(in worktreeID: Worktree.ID) -> RepositoriesFeature.AgentStatusAction? {
    agent.map { .show(worktreeID: worktreeID, surfaceID: $0.surfaceID) }
  }
}

/// State, age and question of the selected worktree's agents. Reads its row itself, so an agent redraws only this.
struct ToolbarAgentStateView: View {
  let store: StoreOf<AppFeature>
  let repositoriesStore: StoreOf<RepositoriesFeature>
  let worktreeID: Worktree.ID
  let fit: ToolbarFit

  var body: some View {
    if let item = repositoriesStore.scope(
      state: \.sidebarItems[id: worktreeID], action: \.sidebarItems[id: worktreeID])
    {
      ToolbarAgentStateContent(
        store: store, repositoriesStore: repositoriesStore, item: item, fit: fit)
    }
  }
}

private struct ToolbarAgentStateContent: View {
  @Environment(\.kitMetrics) private var metrics
  let store: StoreOf<AppFeature>
  let repositoriesStore: StoreOf<RepositoriesFeature>
  let item: StoreOf<SidebarItemFeature>
  let fit: ToolbarFit
  @State private var showsAgents = false

  var body: some View {
    let worktreeID = item.state.id
    let state = ToolbarAgentState(row: item.state)
    HStack(spacing: metrics.scaled(10)) {
      if let action = state.showAction(in: worktreeID) {
        Button {
          repositoriesStore.send(.agentStatus(action))
        } label: {
          ToolbarAgentStateLabel(state: state, showsQuestion: fit.showsQuestion)
        }
        .buttonStyle(.plain)
        .help(state.question.map { "\($0)\nGo to the agent" } ?? "Go to the agent")
      } else {
        ToolbarAgentStateLabel(state: state, showsQuestion: fit.showsQuestion)
      }
      if !state.others.isEmpty {
        Button {
          showsAgents = true
        } label: {
          ForEach(fit.showsEveryCount ? state.others : state.othersInOne, id: \.self) { others in
            HStack(spacing: metrics.space2) {
              KitStatusMark(others.status)
              Text(others.count, format: .number.grouping(.never)).kitFont(.mono)
            }
            .accessibilityElement(children: .combine)
          }
        }
        .buttonStyle(KitChipButtonStyle(isOn: showsAgents))
        .fixedSize()
        .help("Agents in this worktree")
        .popover(isPresented: $showsAgents, arrowEdge: .bottom) {
          ToolbarAgentList(store: store, item: item) { surfaceID in
            showsAgents = false
            repositoriesStore.send(.agentStatus(.show(worktreeID: worktreeID, surfaceID: surfaceID)))
          }
        }
      }
    }
  }
}

/// Cuts its text only as long as a readable part is left; below that it takes no room.
struct ReadableOrGone: Layout {
  /// About twelve letters.
  let least: CGFloat

  static func width(of full: CGFloat, in room: CGFloat?, least: CGFloat) -> CGFloat {
    guard let room, room < full else { return full }
    return room >= least ? room : 0
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    guard let full = subviews.first?.sizeThatFits(.unspecified) else { return .zero }
    return CGSize(width: Self.width(of: full.width, in: proposal.width, least: least), height: full.height)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    // Gone is out of the toolbar's clipped part, where VoiceOver still finds it.
    let start = bounds.width > 0 ? bounds.minX : bounds.minX - 10_000
    subviews.first?.place(
      at: CGPoint(x: start, y: bounds.minY), proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
  }
}

private struct ToolbarAgentStateLabel: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let state: ToolbarAgentState
  let showsQuestion: Bool

  var body: some View {
    let status = state.activity.status
    HStack(spacing: metrics.scaled(7)) {
      KitStatusMark(status).accessibilityHidden(true)
      Text(status.title).foregroundStyle(color(for: status)).fixedSize()
      if let since = state.activity.since { ToolbarAge(since: since) }
      if showsQuestion, let question = state.question {
        ReadableOrGone(least: metrics.scaled(80)) {
          Text(question).foregroundStyle(theme.text2).lineLimit(1)
        }
      }
    }
    .kitFont(.body)
    .frame(height: metrics.control)
    .contentShape(.rect)
    .accessibilityElement(children: .combine)
  }

  private func color(for status: ActivityStatus) -> Color {
    switch status {
    case .idle: theme.text2
    case .missing: theme.yellowText
    default: theme.color(for: status)
    }
  }
}

/// How long a state lasts. Ticks once a minute by itself, so nothing around it is drawn again.
struct ToolbarAge: View {
  @Environment(\.kitTheme) private var theme
  let since: Date

  var body: some View {
    TimelineView(.periodic(from: since, by: 60)) { context in
      Text(Self.text(since: since, now: context.date))
        .kitFont(.mono)
        .foregroundStyle(theme.text2)
        .fixedSize()
    }
  }

  static func text(since: Date, now: Date) -> String {
    let minutes = Int(now.timeIntervalSince(since) / 60)
    return switch minutes {
    case ..<1: "now"
    case ..<60: "\(minutes)m"
    case ..<1_440: "\(minutes / 60)h"
    default: "\(minutes / 1_440)d"
    }
  }
}

/// Every agent of the worktree. The tab titles are read only while the list is open.
private struct ToolbarAgentList: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let store: StoreOf<AppFeature>
  let item: StoreOf<SidebarItemFeature>
  let onShow: (UUID) -> Void

  var body: some View {
    let layout = store.terminals.layouts[id: item.state.id]?.layout
    VStack(alignment: .leading, spacing: 0) {
      KitMenuHeading("Agents in this worktree")
      ForEach(item.agentSnapshot.statuses) { agent in
        let tab = layout?.tab(containingContent: ContentID(rawValue: agent.surfaceID))?.tab
        let title = tab.map { "\(TabTitle.resolved(for: $0, runtime: .liveValue)), " } ?? ""
        KitMenuRow(title + agent.agent.displayName, mark: .status(agent.state.status)) {
          onShow(agent.surfaceID)
        } end: {
          if let since = agent.state.since { ToolbarAge(since: since) }
        }
      }
    }
    .padding(metrics.space1)
    .frame(width: metrics.scaled(310))
    .background(theme.raised)
  }
}
