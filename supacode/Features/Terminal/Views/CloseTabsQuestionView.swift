import ComposableArchitecture
import Foundation
import SupacodeSettingsShared
import SwiftUI

/// A tab a question wants to close, and what would end with it.
struct ClosingTab: Equatable, Identifiable {
  enum Work: Equatable {
    case none
    case agent(AgentStatus)
    case script
    case program
    /// Nothing can tell what still runs in these two.
    case asleep
    case connectionLost(host: String)
  }

  let id: TabID
  let title: String
  let work: Work

  init(id: TabID, title: String, work: Work) {
    self.id = id
    self.title = title
    self.work = work
  }

  @MainActor
  init(_ tab: TabItem, runtime: ContentRuntime, host: RemoteHost?) {
    id = tab.id
    title = TabTitle.resolved(for: tab, runtime: runtime)
    let content = runtime.content(for: tab.content.id)
    let agent = content?.chrome?.agent
    if case .connectionLost = content?.chrome?.ending, content?.isBusy == true {
      work = .connectionLost(host: host?.alias ?? "its host")
    } else if let agent, [.working, .waiting].contains(agent.state.status) {
      work = .agent(agent)
    } else if content?.renderer == nil {
      work = tab.content.kind == .terminal ? .asleep : .none
    } else if content?.isBusy != true {
      work = .none
    } else if let agent {
      work = .agent(agent)
    } else {
      work = tab.isLocked ? .script : .program
    }
  }

  var isUnknown: Bool {
    switch work {
    case .asleep, .connectionLost: true
    case .none, .agent, .script, .program: false
    }
  }

  var status: ActivityStatus {
    switch work {
    case .none, .asleep: .idle
    case .agent(let agent): agent.state.status
    case .script, .program: .working
    case .connectionLost: .failed
    }
  }

  /// "Codex is working"
  var summary: String {
    switch work {
    case .none: "Nothing to stop"
    case .agent(let agent): Self.text(of: agent)
    case .script: "The script is running"
    case .program: "A program is running"
    case .asleep: "Asleep"
    case .connectionLost(let host): "May still be running on \(host)"
    }
  }

  /// What closing this tab alone does.
  var consequence: String {
    switch work {
    case .none: "Closing it ends its session."
    case .agent(let agent) where agent.state.status == .working: "\(summary) in it and will be stopped."
    case .agent: "\(summary) and will be stopped."
    case .script: "The script is still running and will be stopped."
    case .program: "A program is running in it and will be stopped."
    case .asleep: "It is asleep, so Supacode cannot tell whether something is still running in it."
    case .connectionLost(let host):
      "Its connection was lost. Its work may still be running on \(host), and closing the tab tries to stop it."
    }
  }

  private static func text(of agent: AgentStatus) -> String {
    switch agent.state.status {
    case .waiting, .working, .failed: DeletionLossesView.agentLines([agent])[0].text
    default: "\(agent.agent.displayName) is open"
    }
  }
}

/// The words and buttons of the question.
struct CloseTabsQuestion: Equatable {
  let tabs: [ClosingTab]

  var idle: [ClosingTab] { tabs.filter { $0.work == .none } }
  /// What would be stopped first, then what cannot be known.
  var affected: [ClosingTab] { tabs.filter { $0.work != .none && !$0.isUnknown } + tabs.filter(\.isUnknown) }

  /// `name` is the title from when the question appeared: agents rewrite theirs while you read.
  func title(name: String?) -> String {
    guard tabs.count == 1 else { return "Close \(tabs.count) tabs?" }
    return "Close the tab “\(DeeplinkQuestion.oneLine(name ?? tabs[0].title, limit: 60))”?"
  }

  var text: String {
    if tabs.count == 1 { return tabs[0].consequence }
    let unknown = tabs.count(where: \.isUnknown)
    let busy = affected.count - unknown
    var sentences: [String] = []
    if busy == tabs.count {
      sentences.append("All of them are busy and will be stopped.")
    } else if busy > 0 {
      sentences.append("\(Self.word(busy).capitalized) of them \(busy == 1 ? "is" : "are") busy and will be stopped.")
    }
    if unknown > 0 {
      sentences.append(
        "Supacode cannot tell whether something is still running in \(Self.word(unknown)) of them.")
    }
    return sentences.isEmpty ? "Closing them ends their sessions." : sentences.joined(separator: " ")
  }

  private static func word(_ count: Int) -> String {
    let words = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]
    return words.indices.contains(count - 1) ? words[count - 1] : String(count)
  }

  /// Return never closes anything.
  func actions(
    isRead: Bool = true, close: @escaping (_ tabs: [TabID], _ onlyIdle: Bool) -> Void, cancel: @escaping () -> Void
  ) -> [KitDialogAction] {
    let all = tabs.map(\.id)
    let idle = idle.map(\.id)
    var actions = [
      KitDialogAction.cancel(action: cancel),
      .destructive(all.count == 1 ? "Close Tab" : "Close All \(all.count)", isDisabled: !isRead) { close(all, false) },
    ]
    if !idle.isEmpty, idle.count < all.count {
      actions.append(.other("Close the \(idle.count) Idle", isDisabled: !isRead) { close(idle, true) })
    }
    return actions
  }
}

/// Reads what runs in the tabs while it asks, so its words are never older than the answer.
private struct CloseTabsQuestionView: View {
  @Environment(\.kitMetrics) private var metrics
  @State private var named: ClosingTab?
  @State private var read: [ClosingTab.Work]?
  let question: LayoutFeature.CloseQuestion
  let store: StoreOf<LayoutFeature>
  let runtime: ContentRuntime
  let host: RemoteHost?

  var body: some View {
    let tabs = question.tabs.compactMap { id in
      store.layout.pane(containingTab: id)?.tabs[id: id].map { ClosingTab($0, runtime: runtime, host: host) }
    }
    if !tabs.isEmpty {
      let asked = CloseTabsQuestion(tabs: tabs)
      let work = tabs.map(\.work)
      let actions = asked.actions(isRead: read == work) { tabs, onlyIdle in
        store.send(.closeConfirmed(tabs: tabs, onlyIdle: onlyIdle))
      } cancel: {
        store.send(.closeCancelled)
      }
      KitDialog(asked.title(name: named?.id == tabs[0].id ? named?.title : nil), text: asked.text, actions: actions) {
        if tabs.count > 1, !asked.affected.isEmpty {
          ShortList { rows(asked.affected) }.padding(.horizontal, -metrics.space2)
        }
      }
      .pausesAnswer(to: work, read: $read)
      .onAppear { named = tabs[0] }
    }
  }

  private func rows(_ tabs: [ClosingTab]) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(tabs) { tab in
        KitRow(.text(DeeplinkQuestion.oneLine(tab.title)), mark: .status(tab.status)) {
          Text(tab.summary).lineLimit(1).fixedSize()
        }
      }
    }
  }
}

extension View {
  /// Asks the pending question of `store` in this window while `isHere`.
  func closeTabsQuestion(
    store: StoreOf<LayoutFeature>, isHere: Bool, runtime: ContentRuntime, host: RemoteHost?
  ) -> some View {
    let question = Binding {
      isHere ? store.closeQuestion : nil
    } set: { question in
      if question == nil, store.closeQuestion != nil { store.send(.closeCancelled) }
    }
    return sheet(item: question) {
      CloseTabsQuestionView(question: $0, store: store, runtime: runtime, host: host)
    }
  }
}
