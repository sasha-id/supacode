import AppKit
import ComposableArchitecture
import Foundation
import SupacodeSettingsFeature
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
  /// More would be stopped than the question said when he answered it.
  var hasChanged = false
  private let terminals: Set<ContentID>
  /// The worktrees that have terminals.
  private let places: Int
  /// Worktrees being made, archived or deleted, and running clones.
  private let unfinished: [String]
  /// Any script, with the setup, archive and delete scripts no row names.
  private let hasScripts: Bool
  /// The setting. Without zmx they end too, as children of the app.
  private let stopsOnQuit: Bool
  let endsTerminals: Bool
  /// Script tabs do not run in zmx, so an agent in one ends with the app.
  private let agentsInScriptTabs: Int
  private let agentsElsewhere: Int
  /// Whether it goes on there, zmx on that computer decides, and the setting at the time it was started.
  private let hasRemoteTerminals: Bool

  init(_ kind: Kind, in state: AppFeature.State, hasScripts: Bool, hasZmx: Bool) {
    self.kind = kind
    self.hasScripts = hasScripts
    stopsOnQuit = state.settings.terminateSessionsOnQuit
    endsTerminals = stopsOnQuit || !hasZmx
    let busy = state.repositories.busyWorktrees()
    self.busy = busy
    let layouts = state.terminals.layouts.filter { !$0.layout.allContentIDs.isEmpty }
    terminals = Set(layouts.flatMap(\.layout.allContentIDs))
    places = layouts.count
    let tabs = layouts.flatMap { $0.layout.panes.flatMap(\.tabs) }
    let scriptTabs = Set(tabs.filter(\.isLocked).map(\.content.id.rawValue))
    agentsInScriptTabs = busy.reduce(0) { $0 + $1.subject.agents.count { scriptTabs.contains($0.surfaceID) } }
    agentsElsewhere = busy.reduce(0) { count, item in
      guard item.worktree.host != nil else { return count }
      return count + item.subject.agents.count { !scriptTabs.contains($0.surfaceID) }
    }
    hasRemoteTerminals = layouts.contains { RepositoriesFeature.parseRemoteRoot($0.id.rawValue) != nil }
    let clones = state.repositories.clones.filter(\.isRunning).map(\.name)
    let rows = state.repositories.sidebarItems.filter(\.isUnfinished).map(\.name)
    unfinished = clones + rows
  }

  func goesBeyond(_ shown: Self) -> Bool {
    !terminals.isSubset(of: shown.terminals) || !busy.stopped.isSubset(of: shown.busy.stopped)
      || (hasScripts && !shown.hasScripts) || !Set(unfinished).isSubset(of: shown.unfinished)
  }

  // MARK: - What the question says

  var title: String {
    switch kind {
    case .quit: "Quit Supacode?"
    case .stopAll: terminals.count == 1 ? "Stop the only terminal?" : "Stop all \(terminals.count) terminals?"
    }
  }

  var text: String {
    let changed = hasChanged ? ["Something changed since you were asked."] : []
    return (changed + (kind == .quit ? quitSentences : stopSentences)).joined(separator: " ")
  }

  /// Those with an agent, for the list. The scripts are in the text.
  var agentRows: [ArchiveQuestionFeature.Item] { busy.filter { !$0.subject.agents.isEmpty } }

  private var stopSentences: [String] {
    let isSingle = terminals.count == 1
    let place = "\(isSingle ? "It runs" : "They run") in \(places.counted("worktree"))"
    let scripts = hasScripts ? "Running scripts are stopped too. " : ""
    let end = "\(scripts)\(isSingle ? "Its tab closes" : "Their tabs close"). Files stay as they are."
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
    if agentsInScriptTabs > 0 {
      let some = agentsInScriptTabs == agentCount ? "" : "\(agentsInScriptTabs) of them "
      let runs = agentsInScriptTabs == 1 ? "runs" : "run"
      let start = some.isEmpty ? (agentCount == 1 ? "It " : "They ") : some
      sentences.append("\(start)\(runs) in a script tab and will be stopped.")
    }
    if hasRemoteTerminals || agentsElsewhere > 0 { sentences.append("What runs on another computer may stop.") }
    sentences.append(survival)
    return sentences
  }

  /// Said only of what runs in zmx on this Mac.
  private var survival: String {
    let ends = agentsInScriptTabs + agentsElsewhere
    if ends == 0, agentCount == 1 {
      return "It keeps running after you quit, and is here again when you open Supacode."
    }
    let subject =
      if ends > 0 || hasRemoteTerminals {
        "All other terminals keep"
      } else {
        agentCount == 0 ? "Agents and terminals keep" : "They keep"
      }
    return "\(subject) running after you quit, and are here again when you open Supacode."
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

  /// The title of the button that stops everything, and what it answers.
  private var stopping: (title: String, answer: Answer) {
    guard kind == .quit else { return ("Stop All", .stopAll) }
    let title = agentCount == 0 || endsTerminals ? "Quit and Stop All" : "Quit and Stop All Agents"
    return (title, endsTerminals && !stopsOnQuit ? .quit : .quitAndStopAll)
  }

  /// Return never quits and never stops anything.
  func actions(
    isRead: Bool = true, cancel: @escaping () -> Void, send: @escaping (Answer) -> Void
  ) -> [KitDialogAction] {
    let stopping = self.stopping
    let canStay = kind == .quit && !endsTerminals
    let stop = KitDialogAction.destructive(
      stopping.title, hasKey: kind == .stopAll, side: canStay ? .leading : .trailing, isDisabled: !isRead
    ) { send(stopping.answer) }
    let stay = KitDialogAction.cancel(isDefault: kind == .quit, action: cancel)
    guard canStay else { return [stay, stop] }
    return [stop, stay, .other("Quit", side: .trailing, isDisabled: !isRead) { send(.quit) }]
  }

  /// The same words where another dialog is open, behind which the sheet would wait unseen.
  func askInAlert() async -> Answer? {
    var answers: [(title: String, answer: Answer)] = [stopping]
    if kind == .quit, !endsTerminals { answers.insert(("Quit", .quit), at: 0) }
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = text
    // First, so that Return never quits, and Esc finds it by its title.
    alert.addButton(withTitle: "Cancel")
    for answer in answers {
      alert.addButton(withTitle: answer.title).hasDestructiveAction = answer.title != "Quit"
    }
    // An unanswered question must not hold up a logout or shutdown.
    alert.window.preventsApplicationTerminationWhenModal = false
    let response = await withCheckedContinuation {
      (continuation: CheckedContinuation<NSApplication.ModalResponse, Never>) in
      // From the run loop: inside a task the main queue, and with it every terminal, would stand still meanwhile.
      RunLoop.main.perform {
        MainActor.assumeIsolated { continuation.resume(returning: alert.runModal()) }
      }
    }
    let index = response.rawValue - NSApplication.ModalResponse.alertSecondButtonReturn.rawValue
    return answers.indices.contains(index) ? answers[index].answer : nil
  }
}

struct QuitQuestionView: View {
  private static let shownWorking = 5
  @Environment(\.dismiss) private var dismiss
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  @State private var read: QuitQuestion?
  let store: Store<QuitQuestion, QuitQuestion.Answer>

  var body: some View {
    let question = store.state
    KitDialog(
      question.title, text: question.text, width: 460,
      actions: question.actions(
        isRead: !question.hasChanged || read == question, cancel: { dismiss() }, send: { store.send($0) })
    ) {
      if question.kind == .quit, !question.agentRows.isEmpty {
        ShortList { rows(question.agentRows) }.padding(.horizontal, -metrics.space2)
      }
    }
    .pausesAnswer(to: question, read: $read)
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
