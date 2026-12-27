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
    /// The script that starts.
    var script: ScriptDefinition?
    /// The scripts that are running and end.
    var stoppedScripts: [ScriptDefinition] = []
    /// A terminal shows progress that no agent or script above accounts for.
    var showsProgress = false
    /// Runs before the worktree is archived.
    var archiveScript: String?
    /// How long the archive keeps it, `nil` for always.
    var keptFor: AutoDeletePeriod?
  }

  struct NewWorktree: Equatable, Sendable {
    /// `nil` for a name Supacode makes up.
    var branch: String?
    var reusesBranch = false
    var base: String?
    var upstream: String?
    var fetches = false
    var folder: String?
    var script = ""
  }

  let title: String
  let detail: String
  let button: String
  /// What runs, whole and with nothing hidden in it.
  var command: String?
  var isDestructive = false
  /// What stops, to notice when more would by the time of the answer. A running script counts as a terminal.
  var agents: Set<AgentPresenceFeature.PresenceKey> = []
  var surfaces: Set<UUID> = []
  var showsProgress = false

  /// Whether someone who agreed to `shown` did not agree to this.
  func goesBeyond(_ shown: Self) -> Bool {
    command != shown.command || !agents.isSubset(of: shown.agents) || !surfaces.isSubset(of: shown.surfaces)
      || (showsProgress && !shown.showsProgress)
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
    case .stop, .stopScript:
      let names = subject.stoppedScripts.map { oneLine($0.displayName) }
      let several = names.count > 1 ? "\(names.joined(separator: ", ")) are running. " : ""
      var question = DeeplinkQuestion(
        title: names.count == 1 ? "Stop the script \(names[0])?" : "Stop the run scripts in \(worktree)?",
        detail: "\(names.count == 1 ? "It is in \(worktree). " : several)What they started, such as a server or a "
          + "deploy, is stopped too.",
        button: names.count == 1 ? "Stop Script" : "Stop Scripts", isDestructive: true)
      question.surfaces = Set(subject.stoppedScripts.map(\.id))
      return question
    case .archive:
      var sentences = [stopping(subject), stoppingScripts(subject)].compactMap(\.self)
      if subject.showsProgress {
        sentences.append("A program that shows its progress is running in it and will be stopped.")
      }
      let stops = !sentences.isEmpty
      // The terminal of a script goes without saying.
      if !subject.agents.isEmpty || subject.surfaces.count > subject.stoppedScripts.count {
        sentences.append("All its terminals close.")
      }
      sentences.append(filesStay(subject.keptFor))
      if subject.archiveScript != nil { sentences.append("But first this archive script runs:") }
      return DeeplinkQuestion(
        title: "Archive \(worktree)?", detail: sentences.joined(separator: " "),
        button: stops ? "Stop and Archive" : "Archive", command: subject.archiveScript.map { visible($0) },
        subject: subject)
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
    case .select, .run, .unarchive, .delete, .pin, .unpin, .appearance, .tab, .tabNew, .tabRename,
      .tabMove, .paneFocus, .paneFocusDirection, .paneSplit, .paneZoom, .paneWindow, .paneEqualize, .surface,
      .surfaceSplit:
      return nil
    }
  }

  /// Nothing has looked into the folder yet, so there is only its path to show.
  static func opening(_ folder: URL) -> Self {
    DeeplinkQuestion(
      title: "Open a folder in Supacode?",
      detail: "Supacode adds this folder, or the repository it is in, to the sidebar and runs Git in it:",
      button: "Open Folder", command: visible(folder.path(percentEncoded: false)))
  }

  static func creating(_ worktree: NewWorktree) -> Self {
    let start = worktree.base.map { "“\(whole($0))”" } ?? "the default branch"
    var sentences: [String] = []
    if let branch = worktree.branch.map({ "“\(whole($0))”" }) {
      sentences.append(
        worktree.reusesBranch ? "It checks out the branch \(branch)." : "It makes the branch \(branch) from \(start).")
    } else {
      sentences.append("It makes a branch with a new name from \(start).")
    }
    if let upstream = worktree.upstream, !upstream.isEmpty { sentences.append("It tracks “\(whole(upstream))”.") }
    if worktree.fetches, !worktree.reusesBranch { sentences.append("The newest commits are fetched first.") }
    if let path = worktree.folder {
      let folder = path.hasSuffix("/") ? String(path.dropLast()) : path
      sentences.append("\(worktree.branch == nil ? "It goes into" : "Its folder is") \(whole(folder)).")
    }
    let hasScript = !worktree.script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    if hasScript { sentences.append("This setup script runs in it:") }
    return DeeplinkQuestion(
      title: "Create a worktree?", detail: sentences.joined(separator: " "), button: "Create Worktree",
      command: hasScript ? visible(worktree.script) : nil)
  }

  private init(
    title: String, detail: String, button: String, command: String? = nil, isDestructive: Bool = false,
    subject: Subject
  ) {
    self.init(
      title: title, detail: detail, button: button, command: command, isDestructive: isDestructive,
      agents: Set(subject.agents.map(\.id)),
      surfaces: subject.surfaces.union(subject.stoppedScripts.map(\.id)), showsProgress: subject.showsProgress)
  }

  /// `count` is the number of worktrees.
  static func filesStay(_ period: AutoDeletePeriod?, count: Int = 1) -> String {
    let deleted = count == 1 ? "the worktree is deleted" : "the worktrees are deleted"
    return "Files and the branch stay" + (period.map { "\($0.stay), then \(deleted)." } ?? ".")
  }

  /// The scripts that run first, one of each repository. `kind` is "archive" or "delete".
  static func scriptFacts(_ kind: String, _ scripts: [(worktree: Worktree, command: String?)]) -> [KitFact] {
    let scripts = scripts.filter { $0.command != nil }
    let owners = scripts.map { script in
      let host = script.worktree.host.map { "\($0.displayAuthority):" } ?? ""
      return host + oneLine(script.worktree.repositoryRootURL.path(percentEncoded: false), limit: 1024)
    }
    let isOnlyOne = Set(owners).count == 1
    var seen: Set<String> = []
    var facts: [KitFact] = []
    for (owner, script) in zip(owners, scripts) where seen.insert(owner).inserted {
      facts.append(
        KitFact(
          "The \(kind) script\(isOnlyOne ? "" : " of \(owner)") runs first", mark: .icon(.terminal),
          detail: visible(script.command ?? ""), isMonospaced: true))
    }
    return facts
  }

  private static func stoppingScripts(_ subject: Subject) -> String? {
    let names = subject.stoppedScripts.map { "“\(oneLine($0.displayName))”" }
    guard !names.isEmpty else { return nil }
    return names.count == 1
      ? "The script \(names[0]) is running in it and will be stopped."
      : "The scripts \(names.joined(separator: ", ")) are running in it and will be stopped."
  }

  private static func starting(_ command: String, title: String, detail: String, button: String) -> Self {
    let command = visible(command.trimmingCharacters(in: .newlines))
    let lines = command.split(separator: "\n", omittingEmptySubsequences: false).count
    return DeeplinkQuestion(
      title: title, detail: detail + (lines > 5 ? ". The command has \(lines) lines:" : ":"), button: button,
      command: command)
  }

  private static func stopping(_ subject: Subject) -> String? {
    let lines = DeletionLossesView.agentLines(subject.agents)
    guard let line = lines.first else { return nil }
    guard lines.count == 1, line.tabs == 1 else {
      return "\(lines.map(\.title).joined(separator: ", ")). They will be stopped."
    }
    return line.status == .working ? "\(line.text) in it and will be stopped." : "\(line.text) and will be stopped."
  }

  /// A name from outside, as one short line.
  static func oneLine(_ name: String, limit: Int = 120) -> String {
    let line = visible(name).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    return line.count > limit ? String(line.prefix(limit - 1)) + "…" : line
  }

  /// A name inside a sentence, uncut. A line break in it is written out, so that it cannot look like more of the text.
  private static func whole(_ name: String) -> String {
    visible(name).replacing("\n", with: "\\u{A}").replacing("\t", with: "\\u{9}")
  }

  /// Writes out what would not be seen, such as a carriage return or a change of the writing direction.
  static func visible(_ text: String) -> String {
    var result = String.UnicodeScalarView()
    for scalar in text.unicodeScalars {
      switch scalar.properties.generalCategory {
      case .control where scalar != "\n" && scalar != "\t", .format, .lineSeparator, .paragraphSeparator:
        result.append(contentsOf: escaped(scalar))
      case _ where scalar.properties.isDefaultIgnorableCodePoint:
        result.append(contentsOf: escaped(scalar))
      default:
        result.append(scalar)
      }
    }
    return String(result)
  }

  private static func escaped(_ scalar: Unicode.Scalar) -> String.UnicodeScalarView {
    "\\u{\(String(scalar.value, radix: 16, uppercase: true))}".unicodeScalars
  }
}

nonisolated extension AutoDeletePeriod {
  /// " for 7 days".
  var stay: String { " for \(rawValue) day\(rawValue == 1 ? "" : "s")" }
}

extension Worktree {
  /// The script as its settings file has it now, or `nil` where none runs. The question and the run both read it
  /// here, so that what was shown is what runs.
  func currentScript(_ script: KeyPath<RepositorySettings, String>) -> String? {
    // An orphan row has no folder to run a script in.
    guard !isMissing else { return nil }
    let settings = RepositorySettingsKey(rootURL: repositoryRootURL, host: host).currentSettings()
    let command = settings[keyPath: script]
    return command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : command
  }
}

extension SidebarItemFeature.State {
  /// Its running scripts, with the names they were started with.
  var startedScripts: [ScriptDefinition] {
    runningScripts.map { ScriptDefinition(id: $0.id, kind: .custom, name: $0.name ?? "unnamed") }
  }
}

extension RepositoriesFeature.State {
  /// What archiving `worktree` ends and starts now.
  func archiveSubject(of worktree: Worktree) -> DeeplinkQuestion.Subject {
    var subject = stoppedSubject(of: worktree)
    // Agents and scripts show progress too, and the row does not say whose it is.
    subject.showsProgress =
      sidebarItems[id: worktree.id]?.isProgressBusy == true && subject.agents.isEmpty && subject.stoppedScripts.isEmpty
    subject.archiveScript = worktree.currentScript(\.archiveScript)
    subject.keptFor = autoDeleteArchivedWorktreesAfterDays
    return subject
  }

  /// What runs in `worktree` now. Reads no settings file.
  func stoppedSubject(of worktree: Worktree) -> DeeplinkQuestion.Subject {
    let row = sidebarItems[id: worktree.id]
    var subject = DeeplinkQuestion.Subject(
      // A HEAD detached while the app runs renames the row to "HEAD".
      worktree: worktree.name == "HEAD" ? worktree.workingDirectory.lastPathComponent : worktree.name)
    subject.surfaces = Set(row?.surfaceIDs ?? [])
    subject.agents = (row?.agentSnapshot.statuses ?? []).compactMap(\.interrupted)
    subject.stoppedScripts = row?.startedScripts ?? []
    return subject
  }

  /// The name for a question from outside: with the path where another repository has the same name.
  func distinctRepositoryName(for id: Repository.ID) -> String? {
    guard let repository = repositories[id: id], let name = repositoryName(for: id) else { return nil }
    let line = DeeplinkQuestion.oneLine(name)
    guard repositories.contains(where: { $0.id != id && repositoryName(for: $0.id) == name }) else { return line }
    let path = repository.rootURL.path(percentEncoded: false)
    return "\(line) (\(DeeplinkQuestion.oneLine(path, limit: 1024)))"
  }
}

/// The question before a link or a command does something. The parent acts on the answer.
@Reducer
struct DeeplinkInputConfirmationFeature {
  @ObservableState
  struct State: Equatable {
    let link: Deeplink
    /// Where it happens: the repository, and its host when that is another computer.
    var place: String?
    var question: DeeplinkQuestion
    /// Socket client FD for CLI response, if this was triggered by a socket command.
    var responseFD: Int32?
    /// Seconds the deferred completion ack may wait once confirmed (carried from
    /// the CLI's `timeout` so the re-run registers with the right budget).
    var timeoutSeconds: Int = 180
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
    case confirm
    case cancel
    case openLinkSettings
  }

  var body: some Reducer<State, Action> {
    Reduce { _, action in
      switch action {
      case .runTapped:
        return .send(.delegate(.confirm))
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
