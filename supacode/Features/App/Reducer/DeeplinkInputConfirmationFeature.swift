import ComposableArchitecture
import Foundation
import SupacodeSettingsShared

/// What a link or a command wants to do, in the words the person reads before allowing it.
nonisolated struct DeeplinkQuestion: Equatable, Sendable {
  /// What the words are about, as it is when the question is asked.
  struct Subject: Equatable, Sendable {
    var worktree: String
    /// The tabs that close, or the one typed into.
    var tabs: [String] = []
    var agents: [AgentStatus] = []
    /// The terminals that close.
    var surfaces: Set<UUID> = []
    var isScriptRunning = false
    /// The script that starts.
    var script: ScriptDefinition?
  }

  let title: String
  let detail: String
  let button: String
  /// What runs, whole and with nothing hidden in it.
  var command: String?
  var isDestructive = false
  /// What stops, to notice when more would by the time of the answer.
  var agents: Set<AgentPresenceFeature.PresenceKey> = []
  var surfaces: Set<UUID> = []

  /// Whether someone who agreed to `shown` did not agree to this.
  func goesBeyond(_ shown: Self) -> Bool {
    command != shown.command || !agents.isSubset(of: shown.agents) || !surfaces.isSubset(of: shown.surfaces)
  }
}

extension DeeplinkQuestion {
  /// `nil` for an action that never asks here. Deleting has a question of its own.
  static func text(for action: Deeplink.WorktreeAction, subject: Subject) -> Self? {
    let worktree = oneLine(subject.worktree)
    switch action {
    case .runScript:
      guard let script = subject.script else { return nil }
      return starting(
        script.command, title: "Run the script \(oneLine(script.displayName))?", detail: "It runs in \(worktree)",
        button: "Run Script")
    case .tabNew(let input?, _, _, _):
      return starting(
        input, title: "Open a tab in \(worktree)?", detail: "The new tab starts with this command",
        button: "Open Tab and Run")
    case .surfaceSplit(_, _, _, let input?, _), .paneSplit(_, _, let input?, _):
      return starting(
        input, title: "Open a pane in \(worktree)?", detail: "The new pane starts with this command",
        button: "Open Pane and Run")
    case .tabSend(_, let input), .surface(_, _, let input?):
      let tab = subject.tabs.first.map { "the tab “\(oneLine($0))”" } ?? "an open tab"
      return starting(
        input, title: "Run a command in \(worktree)?", detail: "It is typed into \(tab)", button: "Run Command")
    case .archive:
      let stopped = stopping(subject)
      return DeeplinkQuestion(
        title: "Archive \(worktree)?",
        detail: [stopped ?? (subject.surfaces.isEmpty ? nil : "Its terminals close."), "Files and the branch stay."]
          .compactMap(\.self).joined(separator: " "),
        button: stopped == nil ? "Archive" : "Stop and Archive", subject: subject)
    case .tabDestroy, .surfaceDestroy:
      let place = subject.tabs.isEmpty ? "" : "It is in \(worktree). "
      return DeeplinkQuestion(
        title: subject.tabs.first.map { "Close the tab “\(oneLine($0))”?" } ?? "Close a tab in \(worktree)?",
        detail: place + (stopping(subject) ?? "What runs in it is stopped."),
        button: "Close Tab", isDestructive: true, subject: subject)
    case .paneDestroy:
      let names = subject.tabs.prefix(3).map { "“\(oneLine($0))”" }.joined(separator: ", ")
      let more = subject.tabs.count > 3 ? " and \(subject.tabs.count - 3) more" : ""
      let tabs = subject.tabs.count == 1 ? "Its tab \(names) closes. " : "Its tabs \(names)\(more) close. "
      return DeeplinkQuestion(
        title: "Close a pane in \(worktree)?",
        detail: (subject.tabs.isEmpty ? "" : tabs) + (stopping(subject) ?? "What runs in it is stopped."),
        button: "Close Pane", isDestructive: true, subject: subject)
    case .select, .run, .stop, .stopScript, .unarchive, .delete, .pin, .unpin, .appearance, .tab, .tabNew, .tabRename,
      .tabMove, .paneFocus, .paneFocusDirection, .paneSplit, .paneZoom, .paneWindow, .paneEqualize, .surface,
      .surfaceSplit:
      return nil
    }
  }

  private init(title: String, detail: String, button: String, isDestructive: Bool = false, subject: Subject) {
    self.init(
      title: title, detail: detail, button: button, isDestructive: isDestructive,
      agents: Set(subject.agents.map(\.id)), surfaces: subject.surfaces)
  }

  private static func starting(_ command: String, title: String, detail: String, button: String) -> Self {
    let command = visible(command.trimmingCharacters(in: .newlines))
    let lines = command.split(separator: "\n", omittingEmptySubsequences: false).count
    // Said in words, because the end is out of sight until it is scrolled to.
    let size =
      lines > 5
      ? ". The command has \(lines) lines:"
      : command.count > 300 ? ". The command has \(command.count) characters:" : ":"
    return DeeplinkQuestion(title: title, detail: detail + size, button: button, command: command)
  }

  private static func stopping(_ subject: Subject) -> String? {
    let lines = DeletionLossesView.agentLines(subject.agents)
    guard let line = lines.first else {
      return subject.isScriptRunning ? "A script is running in it and will be stopped." : nil
    }
    guard lines.count == 1, line.tabs == 1 else {
      return "\(subject.agents.count) agents are in it and will be stopped."
    }
    return line.status == .working ? "\(line.text) in it and will be stopped." : "\(line.text) and will be stopped."
  }

  /// A name from outside, as one short line.
  private static func oneLine(_ name: String) -> String {
    let line = visible(name).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    return line.count > 120 ? String(line.prefix(119)) + "…" : line
  }

  /// Writes out what would not be seen, such as a carriage return or a change of the writing direction.
  private static func visible(_ text: String) -> String {
    var result = String.UnicodeScalarView()
    for scalar in text.unicodeScalars {
      switch scalar.properties.generalCategory {
      case .control where scalar != "\n" && scalar != "\t", .format, .lineSeparator, .paragraphSeparator:
        result.append(contentsOf: "\\u{\(String(scalar.value, radix: 16, uppercase: true))}".unicodeScalars)
      default:
        result.append(scalar)
      }
    }
    return String(result)
  }
}

/// The question before a link or a command does something. The parent acts on the answer.
@Reducer
struct DeeplinkInputConfirmationFeature {
  @ObservableState
  struct State: Equatable {
    let worktreeID: Worktree.ID
    /// Where it happens: the repository, and its host when that is another computer.
    var place: String?
    var question: DeeplinkQuestion
    let action: Deeplink.WorktreeAction
    /// Socket client FD for CLI response, if this was triggered by a socket command.
    var responseFD: Int32?
    /// Seconds the deferred completion ack may wait once confirmed (carried from
    /// the CLI's `timeout` so the re-run registers with the right budget).
    var timeoutSeconds: Int = 180
    /// Carried from the caller's `background` so confirming re-runs the action
    /// without focusing, matching what the unconfirmed dispatch would have done.
    var background: Bool = false
    /// Generation stamp so a stale timeout action can't fire against a later
    /// dialog that recycled the same `responseFD`.
    var timeoutToken: Int = 0
    /// Links that ask after this one.
    var waitingLinks = 0
    /// More would happen than the question said when it was answered.
    var hasChanged = false

    var text: String {
      let asker = responseFD == nil ? "A link opened outside Supacode" : "A supacode command"
      let place = place.map { ", in \($0)" } ?? ""
      let changed = hasChanged ? "Something changed since you were asked. " : ""
      return "\(changed)\(asker) asks for this\(place). \(question.detail)"
    }

    var waitingText: String? {
      switch waitingLinks {
      case 0: nil
      case 1: "Another link is waiting. It is shown after this one."
      default: "\(waitingLinks) other links are waiting. They are shown after this one."
      }
    }
  }

  enum Action: Equatable {
    case runTapped
    case cancelTapped
    case linkSettingsTapped
    case delegate(Delegate)
  }

  @CasePathable
  enum Delegate: Equatable {
    case confirm(worktreeID: Worktree.ID, action: Deeplink.WorktreeAction)
    case cancel
    case openLinkSettings
  }

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .runTapped:
        return .send(.delegate(.confirm(worktreeID: state.worktreeID, action: state.action)))
      case .cancelTapped:
        return .send(.delegate(.cancel))
      case .linkSettingsTapped:
        return .send(.delegate(.openLinkSettings))
      case .delegate:
        return .none
      }
    }
  }
}
