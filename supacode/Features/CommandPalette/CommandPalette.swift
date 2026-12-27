import Foundation
import IdentifiedCollections
import SupacodeSettingsFeature
import SupacodeSettingsShared

/// The rows of the command palette (⇧⌘P). Made once, when it opens: they act on the worktree named above them, and
/// typing only compares strings.
struct CommandPalette: Equatable {
  enum Group: CaseIterable {
    case recent, worktree, app, terminal

    var title: String {
      switch self {
      case .recent: "Recent"
      case .worktree: "This worktree"
      case .app: "App"
      case .terminal: "Terminal"
      }
    }
  }

  struct Row: Equatable, Identifiable {
    let item: CommandPaletteItem
    let group: Group
    /// The shortcut as set in the settings.
    let key: String?
    fileprivate let name: String

    var id: CommandPaletteItem.ID { item.id }
  }

  private static let recentCount = 3

  /// The worktree the commands of `.worktree` and `.terminal` are for.
  private(set) var worktreeID: Worktree.ID?
  /// Its repository and branch, above its commands.
  private(set) var place: String?
  /// Its folder is gone: open tabs can be used, but no shell starts in it.
  private var isMissing = false
  /// Every command, in the order of the groups.
  private var all: [Row] = []
  private var opening: [Row] = []
  /// What is typed, as it is compared; empty while the opening list shows.
  private(set) var words: [String] = []
  private(set) var rows: [Row] = []

  init() {}

  init(_ state: AppFeature.State) {
    let overrides = state.settings.shortcutOverrides
    func makeRows(_ items: [CommandPaletteItem], in group: Group) -> [Row] {
      items.map { item in
        let key = item.shortcut?.effective(from: overrides)?.keyboardShortcut.kitHint
        return Row(item: item, group: group, key: key, name: WorktreeSwitcher.folded(item.title))
      }
    }
    if let title = WorktreeToolbarTitle.selected(in: state.repositories) {
      worktreeID = title.worktreeID
      isMissing = state.repositories.worktree(for: title.worktreeID)?.isMissing == true
      place = [title.repositoryName, title.branchName ?? title.name].compactMap(\.self).joined(separator: " / ")
      all = makeRows(Self.worktreeItems(state, title: title, isMissing: isMissing), in: .worktree)
    }
    let repositoryID = state.repositories.repositoryID(for: worktreeID)?.rawValue
    let repository = state.settings.repositorySummaries.first { $0.id == repositoryID }
    all += makeRows(
      Self.appItems(hasAgents: !state.repositories.agentOverview.items.isEmpty, repository: repository), in: .app)
    open(recency: [:])
  }

  // MARK: - Rows

  /// Moves the commands used last to the top.
  mutating func open(recency: [CommandPaletteItem.ID: TimeInterval]) {
    let recent =
      all
      .filter { recency[$0.id] != nil && $0.item.care <= .remembered }
      .sorted { recency[$0.id, default: 0] > recency[$1.id, default: 0] }
      .prefix(Self.recentCount)
    let recentIDs = Set(recent.map(\.id))
    opening =
      recent.map { Row(item: $0.item, group: .recent, key: $0.key, name: $0.name) }
      + all.filter { $0.item.isInOpeningList && !recentIDs.contains($0.id) }
    rows = opening
  }

  /// The terminal's own commands, which only its runtime knows.
  mutating func add(_ commands: [GhosttyCommand]) {
    guard worktreeID != nil, !isMissing else { return }
    all.removeAll { $0.group == .terminal }
    // Topology and search entries are owned by the app's own menus and chords;
    // their surface-emitted actions are ignored, so drop the Ghostty entries.
    all += commands.filter { !$0.isTopologyCommand && !$0.isSearchCommand }.map { command in
      let item = CommandPaletteItem(
        id: "ghostty.\(command.action)|\(command.title)", title: command.title, kind: .ghosttyCommand(command.action))
      return Row(item: item, group: .terminal, key: nil, name: WorktreeSwitcher.folded(command.title))
    }
  }

  /// Every word has to occur in the title. In each group, the titles that begin with the first word come first.
  mutating func search(_ query: String) {
    words = WorktreeSwitcher.words(in: query)
    guard let first = words.first else {
      rows = opening
      return
    }
    let found = all.filter { row in words.allSatisfy { row.name.contains($0) } }
    guard found.isEmpty else {
      rows = Group.allCases.flatMap { group in
        let inGroup = found.filter { $0.group == group }
        return inGroup.filter { $0.name.hasPrefix(first) } + inGroup.filter { !$0.name.hasPrefix(first) }
      }
      return
    }
    // A slip of the finger must not bring up merging.
    rows = all.filter { row in
      row.item.care < .dangerous && words.allSatisfy { WorktreeSwitcher.isScattered($0, in: row.name) }
    }
  }

  func startsGroup(at index: Int) -> Bool {
    index == 0 || rows[index].group != rows[index - 1].group
  }

  /// The row Return acts on by itself: at opening a harmless one, and the best match of what is typed. If that one
  /// ends something, none: another row would not be what the person typed.
  var firstChoice: Int? {
    guard !words.isEmpty else { return rows.firstIndex { $0.item.care == .harmless } }
    return rows.first.flatMap { $0.item.care < .ending ? 0 : nil }
  }
}

// MARK: - Commands

extension CommandPalette {
  /// `repository` is that of the selected worktree.
  fileprivate static func appItems(
    hasAgents: Bool, repository: SettingsRepositorySummary? = nil
  ) -> [CommandPaletteItem] {
    var items: [CommandPaletteItem] = [
      .init(id: "global.new-worktree", title: "New Worktree…", kind: .newWorktree, isInOpeningList: true),
      .init(id: "global.go-to-worktree", title: "Go to Worktree…", kind: .goToWorktree, isInOpeningList: true),
      .init(
        id: "global.open-repository", title: "Open Repository or Folder…", kind: .openRepository,
        isInOpeningList: true),
      .init(
        id: "global.show-notifications", title: "Show Notifications", kind: .showNotifications, isInOpeningList: true),
      .init(id: "global.open-settings", title: "Settings…", kind: .openSettings, isInOpeningList: true),
    ]
    if let repository {
      items.append(
        .init(
          id: CommandID.settings(RepositoryID(repository.id)), title: "Settings for \(repository.name)",
          kind: .openSettingsPage(repository.section)))
    }
    // "Settings…" already opens General.
    items += SettingsSection.pages.filter { $0 != .general }.map { page in
      CommandPaletteItem(
        id: "global.settings.\(page)", title: "Settings: \(page.title)", kind: .openSettingsPage(page))
    }
    items += [
      .init(id: "global.add-remote-repository", title: "Add Remote Repository…", kind: .addRemoteRepository),
      .init(id: "global.refresh-worktrees", title: "Refresh Worktrees", kind: .refreshWorktrees),
      .init(id: "global.view-archived-worktrees", title: "View Archived Worktrees", kind: .viewArchivedWorktrees),
    ]
    if hasAgents {
      items.append(.init(id: "global.next-agent", title: "Next Agent That Needs You", kind: .nextAgent))
    }
    #if DEBUG
      items.append(
        .init(
          id: "debug.toast.inProgress", title: "[Debug] Toast: In Progress",
          kind: .debugTestMessage(.progress("Merging pull request…"))))
      items.append(
        .init(
          id: "debug.toast.success", title: "[Debug] Toast: Success",
          kind: .debugTestMessage(.success("Pull request merged"))))
    #endif
    return items
  }

  private static func worktreeItems(
    _ state: AppFeature.State, title: WorktreeToolbarTitle, isMissing: Bool
  ) -> [CommandPaletteItem] {
    let repositories = state.repositories
    let worktree = repositories.worktree(for: title.worktreeID)
    let capabilities = repositories.forgeCapabilities(for: title.repositoryID)
    let pullRequest = repositories.selectedWorktreeSlice?.pullRequest
    var items: [CommandPaletteItem] = []

    let editor = WorktreeDetailView.resolvedOpenSelection(
      hasActiveWorktree: title.canOpen, selectedWorktree: worktree, state: state)
    if let editor {
      items.append(
        .init(
          id: CommandID.open, title: "Open in \(editor.labelTitle)", kind: .openWorktree(editor), isInOpeningList: true)
      )
    }
    if title.canOpen { items += scriptItems(state) }
    let canLookUp = state.settings.githubIntegrationEnabled && title.host == nil
    if !title.isFolder, pullRequest != nil || canLookUp {
      items.append(
        .init(
          id: CommandID.openPullRequest, title: "Open \(capabilities.vocabulary.noun)", kind: .openPullRequest,
          isInOpeningList: true))
    }
    if title.canRenameBranch {
      items.append(
        .init(
          id: CommandID.renameBranch(title.worktreeID), title: "Rename Branch…",
          kind: .renameBranch(title.worktreeID, title.repositoryID), isInOpeningList: true))
    }
    if title.canOpen, title.host == nil {
      items.append(
        .init(id: CommandID.reveal, title: "Reveal in Finder", kind: .revealInFinder, isInOpeningList: true))
    }
    if title.canCustomize, !title.isFolder, !title.isMainWorktree {
      items.append(
        .init(
          id: "worktree.\(title.worktreeID).archive", title: "Archive Worktree…",
          kind: .archiveWorktree(title.worktreeID, title.repositoryID), isInOpeningList: true))
    }
    if title.canOpen {
      let isShown = repositories.inspectorPresented && repositories.inspectorPane == .files
      items.append(.init(id: CommandID.files, title: isShown ? "Hide Files" : "Show Files", kind: .toggleFiles))
    }
    items.append(
      .init(
        id: CommandID.windowMode, title: "Toggle Window Mode: Move to New Window or Back", kind: .toggleWindowMode))
    items += LayoutPaletteCommand.allCases.filter { !isMissing || !$0.startsShell }.map {
      CommandPaletteItem(id: CommandID.layout($0), title: $0.title, kind: .layoutCommand($0))
    }
    items += appearanceItems(repositories, title: title)
    if let pullRequest {
      items += pullRequestItems(pullRequest, title: title, capabilities: capabilities)
    }
    return items
  }

  private static func scriptItems(_ state: AppFeature.State) -> [CommandPaletteItem] {
    // Before the repository's scripts are read, a global one could stand for the one that overrides it.
    guard state.hasLoadedRepoScripts else { return [] }
    let primary = state.primaryScript?.id
    let running = state.runningScriptIDs
    return state.allScripts.map { script -> CommandPaletteItem in
      let isPrimary = script.id == primary
      let suffix = isPrimary ? "" : ": \(script.displayName)"
      if running.contains(script.id) {
        return .init(
          id: "script.\(script.id).stop", title: "Stop Script\(suffix)", kind: .stopScript(script.id),
          isInOpeningList: true, isPrimaryScript: isPrimary)
      }
      let isEmpty = script.command.allSatisfy(\.isWhitespace)
      return .init(
        id: CommandID.runScript(script.id), title: "\(isEmpty ? "Configure" : "Run") Script\(suffix)",
        subtitle: isEmpty ? "No command, opens Settings." : nil, kind: .runScript(script), isInOpeningList: !isEmpty,
        isPrimaryScript: isPrimary)
    }
  }

  /// A folder or a worktree has its own; in a repository, that of the repository is offered too.
  private static func appearanceItems(
    _ repositories: RepositoriesFeature.State, title: WorktreeToolbarTitle
  ) -> [CommandPaletteItem] {
    var items: [CommandPaletteItem] = []
    if title.canCustomize, title.isFolder || !title.isMainWorktree {
      items.append(
        .init(
          id: CommandID.customize(title.worktreeID), title: "Rename in Sidebar", subtitle: title.name,
          kind: .customizeWorktreeAppearance(title.worktreeID, title.repositoryID)))
    }
    if !title.isFolder, repositories.removingRepositoryIDs[title.repositoryID] == nil {
      items.append(
        .init(
          id: CommandID.customize(title.repositoryID), title: "Rename Repository in Sidebar",
          subtitle: title.repositoryName, kind: .customizeRepositoryAppearance(title.repositoryID)))
    }
    return items
  }

  private static func pullRequestItems(
    _ pullRequest: ForgePullRequest, title: WorktreeToolbarTitle, capabilities: ForgeCapabilities
  ) -> [CommandPaletteItem] {
    guard pullRequest.number > 0, pullRequest.state == .open else { return [] }
    let checks = pullRequest.statusCheckRollup?.checks ?? []
    let breakdown = PullRequestCheckBreakdown(checks: checks)
    let noun = capabilities.vocabulary.noun
    let named = "\(noun) \(pullRequest.numberSigil)\(pullRequest.number)…"
    func item(
      _ id: String, _ text: String, _ action: RepositoriesFeature.PullRequestAction, note: String? = nil
    ) -> CommandPaletteItem {
      .init(
        id: CommandID.pullRequest(title.repositoryID, id), title: text, subtitle: pullRequest.title, note: note,
        kind: .pullRequest(title.worktreeID, action))
    }
    var items: [CommandPaletteItem] = []
    if pullRequest.isDraft, capabilities.canMarkReady {
      items.append(item("ready", "Mark \(noun) Ready for Review", .markReadyForReview))
    }
    if breakdown.failed > 0 {
      let hasDetails = checks.contains { $0.checkState == .failure && $0.detailsUrl != nil }
      if hasDetails { items.append(item(CommandID.copyURL, "Copy Failing Job URL", .copyFailingJobURL)) }
      if capabilities.canCopyCIFailureLogs {
        items.append(item(CommandID.copyLogs, "Copy CI Failure Logs", .copyCiFailureLogs))
      }
      if capabilities.canRerunChecks {
        items.append(item("rerun-failed-jobs", "Re-run Failed Jobs", .rerunFailedJobs))
      }
      if hasDetails {
        items.append(item(CommandID.openCheck, "Open Failing Check Details", .openFailingCheckDetails))
      }
    }
    // Permissive on purpose: merging stays offered while the forge still works out whether it can be done.
    if !pullRequest.isDraft, PullRequestMergeReadiness(pullRequest: pullRequest).blockingReason == nil {
      let note = breakdown.unfinished > 0 ? "Checks still running" : breakdown.passed > 0 ? "Checks passed" : nil
      items.append(item("merge", "Merge \(named)", .merge, note: note))
    }
    items.append(item("close", "Close \(named)", .close))
    return items
  }

  // MARK: - Recent

  fileprivate enum CommandID {
    static let open = "worktree.open"
    static let openPullRequest = "worktree.open-pull-request"
    static let reveal = "worktree.reveal-in-finder"
    static let files = "worktree.toggle-files"
    static let windowMode = "worktree.toggle-window-mode"
    static let copyURL = "copy-failing-job-url"
    static let copyLogs = "copy-ci-logs"
    static let openCheck = "open-failing-check"

    static func layout(_ command: LayoutPaletteCommand) -> String { "worktree.layout.\(command.rawValue)" }
    static func renameBranch(_ id: Worktree.ID) -> String { "worktree.\(id).rename-branch" }
    static func customize(_ id: Worktree.ID) -> String { "worktree.\(id).customize-appearance" }
    static func customize(_ id: Repository.ID) -> String { "repository.\(id).customize-appearance" }
    static func settings(_ id: Repository.ID) -> String { "repository.\(id).settings" }
    static func pullRequest(_ id: Repository.ID, _ name: String) -> String { "pr.\(id).\(name)" }
    static func runScript(_ id: UUID) -> String { "script.\(id).run" }
  }
}

extension CommandPaletteFeature {
  /// What can stand under "Recent"; the use of anything else is forgotten.
  static func recencyRetentionIDs(
    from repositories: IdentifiedArrayOf<Repository>,
    scripts: [ScriptDefinition] = []
  ) -> [CommandPaletteItem.ID] {
    typealias CommandID = CommandPalette.CommandID
    var ids = CommandPalette.appItems(hasAgents: true).map(\.id)
    ids += [CommandID.open, CommandID.openPullRequest, CommandID.reveal, CommandID.files, CommandID.windowMode]
    ids += LayoutPaletteCommand.allCases.map(CommandID.layout)
    for repository in repositories {
      ids += [CommandID.customize(repository.id), CommandID.settings(repository.id)]
      ids += [CommandID.copyURL, CommandID.copyLogs, CommandID.openCheck].map {
        CommandID.pullRequest(repository.id, $0)
      }
      for worktree in repository.worktrees {
        ids += [CommandID.renameBranch(worktree.id), CommandID.customize(worktree.id)]
      }
    }
    return ids + scripts.map { CommandID.runScript($0.id) }
  }
}
