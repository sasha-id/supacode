import ComposableArchitecture
import Foundation
import SupacodeSettingsShared
import SwiftUI

/// The question before quitting, or before every terminal is stopped. The parent acts on the answer.
@ObservableState
struct QuitQuestion: Equatable {
  enum Kind: Equatable {
    case quit, stopAll
  }

  enum Answer: Equatable {
    case quit, quitAndStopAll, stopAll
  }

  let kind: Kind
  let busy: [ArchiveQuestionFeature.Item]
  private let terminals: Int
  /// The worktrees that have terminals.
  private let places: Int
  /// Worktrees being made, archived or deleted, and running clones.
  private let unfinished: [String]
  /// Any script, with the setup, archive and delete scripts no row names.
  private let hasScripts: Bool
  private let endsTerminals: Bool
  private let keepsRemoteTerminals: Bool

  init(_ kind: Kind, in state: AppFeature.State, hasScripts: Bool, endsTerminals: Bool) {
    self.kind = kind
    self.hasScripts = hasScripts
    self.endsTerminals = endsTerminals
    busy = state.repositories.busyWorktrees()
    let counts = state.terminals.layouts.map(\.layout.allContentIDs.count).filter { $0 > 0 }
    terminals = counts.reduce(0, +)
    places = counts.count
    let clones = state.repositories.clones.filter(\.isRunning).map(\.name)
    let rows = state.repositories.sidebarItems.filter(\.isUnfinished).map(\.name)
    unfinished = clones + rows
    keepsRemoteTerminals = state.settings.remoteSessionPersistenceEnabled
  }

  // MARK: - What the question says

  var title: String {
    switch kind {
    case .quit: "Quit Supacode?"
    case .stopAll: terminals == 1 ? "Stop the only terminal?" : "Stop all \(terminals) terminals?"
    }
  }

  var text: String { (kind == .quit ? quitSentences : stopSentences).joined(separator: " ") }

  /// Those with an agent, for the list. The scripts are in the text.
  var agentRows: [ArchiveQuestionFeature.Item] { busy.filter { !$0.subject.agents.isEmpty } }

  private var stopSentences: [String] {
    let place = "\(terminals == 1 ? "It runs" : "They run") in \(places.counted("worktree"))"
    let scripts = hasScripts ? "Running scripts are stopped too. " : ""
    let end = "\(scripts)\(terminals == 1 ? "Its tab closes" : "Their tabs close"). Files stay as they are."
    guard let agents else { return ["\(place).", end] }
    return ["\(place).", "\(agents); \(agentCount == 1 ? "it" : "all of them") will be stopped.", end]
  }

  private var quitSentences: [String] {
    var sentences: [String] = []
    if let agents { sentences.append("\(agents).") }
    if let scripts { sentences.append(scripts) }
    if !unfinished.isEmpty {
      sentences.append("\(Self.list(unfinished.map { "“\(DeeplinkQuestion.oneLine($0))”" })) will be left unfinished.")
    }
    guard !endsTerminals else { return sentences + ["All terminals will be stopped."] }
    let subject = agents == nil ? "Agents and terminals keep" : agentCount == 1 ? "It keeps" : "They keep"
    let isBack = agents != nil && agentCount == 1 ? "is" : "are"
    sentences.append("\(subject) running after you quit, and \(isBack) here again when you open Supacode.")
    if busy.contains(where: { $0.worktree.host != nil }) {
      sentences.append(
        keepsRemoteTerminals
          ? "On another computer that needs zmx to be installed there."
          : "What runs on another computer will be stopped.")
    }
    return sentences
  }

  private var agentCount: Int { busy.reduce(0) { $0 + $1.subject.agents.count } }

  /// "12 agents are working and 3 need you".
  private var agents: String? {
    let statuses = busy.flatMap { $0.subject.agents.map(\.state.status) }
    var parts: [String] = []
    func add(_ status: ActivityStatus, one: String, many: String) {
      let count = statuses.count { $0 == status }
      guard count > 0 else { return }
      parts.append("\(parts.isEmpty ? count.counted("agent") : "\(count)") \(count == 1 ? one : many)")
    }
    add(.working, one: "is working", many: "are working")
    add(.waiting, one: "needs you", many: "need you")
    add(.failed, one: "failed", many: "failed")
    return parts.isEmpty ? nil : Self.list(parts)
  }

  private var scripts: String? {
    let names = busy.flatMap { item in
      item.subject.stoppedScripts.map {
        "“\(DeeplinkQuestion.oneLine($0.displayName))” in \(DeeplinkQuestion.oneLine(item.subject.worktree))"
      }
    }
    guard !names.isEmpty else { return hasScripts ? "A script is running and will be stopped." : nil }
    return "The script\(names.count == 1 ? "" : "s") \(Self.list(names)) will be stopped."
  }

  /// "a, b and 4 more".
  private static func list(_ names: [String]) -> String {
    let shown: ArraySlice<String> =
      names.count > 4 ? names.prefix(3) + ["\(names.count - 3) more"] : names[...]
    guard shown.count > 1, let last = shown.last else { return shown.first ?? "" }
    return shown.dropLast().joined(separator: ", ") + " and " + last
  }

  /// Return never quits and never stops anything.
  func actions(cancel: @escaping () -> Void, send: @escaping (Answer) -> Void) -> [KitDialogAction] {
    guard kind == .quit else {
      return [.cancel(action: cancel), .destructive("Stop All") { send(.stopAll) }]
    }
    let stay = KitDialogAction.cancel(isDefault: true, action: cancel)
    guard !endsTerminals else {
      return [stay, .destructive("Quit and Stop All", hasKey: false) { send(.quit) }]
    }
    let stops = agentCount == 0 ? "Quit and Stop All" : "Quit and Stop All Agents"
    return [
      .destructive(stops, hasKey: false, side: .leading) { send(.quitAndStopAll) },
      stay,
      .other("Quit", side: .trailing) { send(.quit) },
    ]
  }
}

struct QuitQuestionView: View {
  private static let shownWorking = 5
  @Environment(\.dismiss) private var dismiss
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let store: Store<QuitQuestion, QuitQuestion.Answer>

  var body: some View {
    let question = store.state
    KitDialog(
      question.title, text: question.text, width: 460,
      actions: question.actions(cancel: { dismiss() }, send: { store.send($0) })
    ) {
      if question.kind == .quit, !question.agentRows.isEmpty {
        ShortList { rows(question.agentRows) }.padding(.horizontal, -metrics.space2)
      }
    }
    // An unanswered question must not hold up a logout or shutdown.
    .presentationPreventsAppTermination(false)
  }

  private func rows(_ items: [ArchiveQuestionFeature.Item]) -> some View {
    let waiting = items.filter(\.status.needsAttention)
    let working = items.filter { !$0.status.needsAttention }
    let hidden = working.count - Self.shownWorking
    return VStack(alignment: .leading, spacing: 0) {
      if !waiting.isEmpty {
        KitHeading("Needs you", count: waiting.count, isOpaque: false)
        BusyWorktreeRows(items: waiting)
      }
      if !working.isEmpty {
        KitHeading("Working", count: working.count, isOpaque: false)
        BusyWorktreeRows(items: Array(working.prefix(Self.shownWorking)))
        if hidden > 0 {
          KitRow(.text("and \(hidden) more"), mark: .blank, isDimmed: true)
        }
      }
    }
  }
}
