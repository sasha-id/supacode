import Foundation
import SupacodeSettingsFeature
import SupacodeSettingsShared

/// One command of the palette.
struct CommandPaletteItem: Identifiable, Equatable {
  enum Kind: Equatable {
    case openRepository
    case addRemoteRepository
    case openSettings
    case openSettingsPage(SettingsSection)
    case newWorktree
    case goToWorktree
    case showNotifications
    case nextAgent
    case viewArchivedWorktrees
    case refreshWorktrees
    case openWorktree(OpenWorktreeAction)
    case revealInFinder
    case toggleFiles
    case openPullRequest
    case pullRequest(Worktree.ID, RepositoriesFeature.PullRequestAction)
    case archiveWorktree(Worktree.ID, Repository.ID)
    case renameBranch(Worktree.ID, Repository.ID)
    case customizeRepositoryAppearance(Repository.ID)
    case customizeWorktreeAppearance(Worktree.ID, Repository.ID)
    case toggleWindowMode
    case layoutCommand(LayoutPaletteCommand)
    case runScript(ScriptDefinition)
    case stopScript(UUID)
    case ghosttyCommand(String)
    #if DEBUG
      case debugTestMessage(SidebarMessage)
    #endif
  }

  /// How far the palette goes by itself.
  nonisolated enum Care: Int, Comparable {
    case harmless
    /// Listed among the recent ones, but not chosen at opening.
    case remembered
    /// Not listed among the recent ones either.
    case careful
    /// Ends or puts away something, so the person has to choose it.
    case ending
    /// Only listed when typed.
    case dangerous

    static func < (left: Self, right: Self) -> Bool { left.rawValue < right.rawValue }
  }

  let id: String
  let title: String
  /// A second line.
  var subtitle: String?
  /// At the right, before the shortcut.
  var note: String?
  let kind: Kind
  /// Whether it is listed before anything is typed; the others are found by typing.
  var isInOpeningList = false
  /// The script that ⌘R runs.
  var isPrimaryScript = false

  var care: Care {
    switch kind {
    case .pullRequest(_, .merge), .pullRequest(_, .close):
      .dangerous
    case .archiveWorktree, .layoutCommand(.closeTab), .stopScript:
      .ending
    case .ghosttyCommand(let action):
      action == "quit" || action.hasPrefix("close_") ? .ending : .careful
    case .pullRequest(_, .markReadyForReview), .pullRequest(_, .rerunFailedJobs):
      .careful
    case .runScript:
      .remembered
    default:
      .harmless
    }
  }

  /// The others are for the worktree that is selected.
  var isAboutApp: Bool {
    switch kind {
    case .openRepository, .addRemoteRepository, .openSettings, .openSettingsPage, .newWorktree, .goToWorktree,
      .showNotifications, .nextAgent, .viewArchivedWorktrees, .refreshWorktrees:
      true
    #if DEBUG
      case .debugTestMessage: true
    #endif
    default:
      false
    }
  }

  var icon: KitIcon.Name {
    switch kind {
    case .openRepository, .revealInFinder: .folder
    case .addRemoteRepository: .remote
    case .openSettings: .gear
    case .openSettingsPage(let page): page.icon
    case .newWorktree: .plus
    case .goToWorktree: .branch
    case .renameBranch: .edit
    case .showNotifications: .bell
    case .nextAgent: .agent
    case .viewArchivedWorktrees, .archiveWorktree: .archive
    case .refreshWorktrees: .refresh
    case .openWorktree: .external
    case .toggleFiles: .files
    case .openPullRequest: .pull
    case .pullRequest(_, let action): action.paletteIcon
    case .customizeRepositoryAppearance, .customizeWorktreeAppearance: .edit
    case .toggleWindowMode: .detach
    case .layoutCommand(let command): command.icon
    case .runScript(let script): script.kind == .run ? .run : .hammer
    case .stopScript: .stop
    case .ghosttyCommand: .terminal
    #if DEBUG
      case .debugTestMessage: .info
    #endif
    }
  }

  var shortcut: AppShortcut? {
    switch kind {
    case .openRepository: AppShortcuts.openRepository
    case .addRemoteRepository: AppShortcuts.addRemoteRepository
    case .openSettings: AppShortcuts.openSettings
    case .newWorktree: AppShortcuts.newWorktree
    case .goToWorktree: AppShortcuts.worktreeSwitcher
    case .showNotifications: AppShortcuts.toggleNotificationsInspector
    case .nextAgent: AppShortcuts.jumpToLatestUnread
    case .viewArchivedWorktrees: AppShortcuts.archivedWorktrees
    case .refreshWorktrees: AppShortcuts.refreshWorktrees
    case .openWorktree: AppShortcuts.openWorktree
    case .revealInFinder: AppShortcuts.revealInFinder
    case .toggleFiles: AppShortcuts.toggleFilesInspector
    case .openPullRequest: AppShortcuts.openPullRequest
    case .archiveWorktree: AppShortcuts.archiveWorktree
    case .toggleWindowMode: AppShortcuts.toggleWindowMode
    case .layoutCommand(let command): command.appShortcut
    case .runScript: isPrimaryScript ? AppShortcuts.runScript : nil
    case .stopScript: isPrimaryScript ? AppShortcuts.stopRunScript : nil
    default: nil
    }
  }
}

extension RepositoriesFeature.PullRequestAction {
  fileprivate var paletteIcon: KitIcon.Name {
    switch self {
    case .openOnGithub, .openFailingCheckDetails: .external
    case .markReadyForReview: .check
    case .merge: .merge
    case .close: .close
    case .copyFailingJobURL: .link
    case .copyCiFailureLogs: .copy
    case .rerunFailedJobs: .refresh
    }
  }
}

/// The app-owned layout commands the palette offers in place of Ghostty's
/// topology entries.
enum LayoutPaletteCommand: String, CaseIterable, Equatable, Sendable {
  case newTerminalTab = "new-terminal-tab"
  case closeTab = "close-tab"
  case splitRight = "split-right"
  case splitLeft = "split-left"
  case splitDown = "split-down"
  case splitUp = "split-up"
  case focusSplitRight = "focus-split-right"
  case focusSplitLeft = "focus-split-left"
  case focusSplitDown = "focus-split-down"
  case focusSplitUp = "focus-split-up"
  case toggleSplitZoom = "toggle-split-zoom"
  case equalizeSplits = "equalize-splits"

  var title: String {
    switch self {
    case .newTerminalTab: "New Terminal Tab"
    case .closeTab: "Close Tab"
    case .splitRight: "Split Right"
    case .splitLeft: "Split Left"
    case .splitDown: "Split Down"
    case .splitUp: "Split Up"
    case .focusSplitRight: "Focus Split Right"
    case .focusSplitLeft: "Focus Split Left"
    case .focusSplitDown: "Focus Split Down"
    case .focusSplitUp: "Focus Split Up"
    case .toggleSplitZoom: "Toggle Split Zoom"
    case .equalizeSplits: "Equalize Splits"
    }
  }

  var icon: KitIcon.Name {
    switch self {
    case .newTerminalTab: .terminal
    case .closeTab: .close
    case .splitRight, .splitLeft, .equalizeSplits: .splitRight
    case .splitDown, .splitUp: .splitDown
    case .focusSplitRight: .forward
    case .focusSplitLeft: .back
    case .focusSplitDown: .down
    case .focusSplitUp: .up
    case .toggleSplitZoom: .zoom
    }
  }

  var startsShell: Bool {
    switch self {
    case .newTerminalTab, .splitRight, .splitLeft, .splitDown, .splitUp: true
    default: false
    }
  }

  /// The app shortcut shown next to the palette entry, when one exists.
  var appShortcut: AppShortcut? {
    switch self {
    case .newTerminalTab: AppShortcuts.newTerminalTab
    case .closeTab: AppShortcuts.closeTab
    case .splitRight: AppShortcuts.splitRight
    case .splitLeft: AppShortcuts.splitLeft
    case .splitDown: AppShortcuts.splitDown
    case .splitUp: AppShortcuts.splitUp
    case .focusSplitRight: AppShortcuts.focusSplitRight
    case .focusSplitLeft: AppShortcuts.focusSplitLeft
    case .focusSplitDown: AppShortcuts.focusSplitDown
    case .focusSplitUp: AppShortcuts.focusSplitUp
    case .toggleSplitZoom: AppShortcuts.toggleSplitZoom
    case .equalizeSplits: AppShortcuts.equalizeSplits
    }
  }
}
