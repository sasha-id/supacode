import SupacodeSettingsShared

public enum SettingsSection: Hashable {
  case general
  case terminal
  case notifications
  case worktree
  case developer
  case shortcuts
  case forges
  case scripts
  case repository(String)
  case repositoryScripts(String)

  /// The pages for the whole app, as the sidebar lists them.
  public static let pages: [SettingsSection] = [
    .general, .developer, .notifications, .terminal, .worktree, .forges, .scripts, .shortcuts,
  ]

  public var title: String {
    switch self {
    case .general: "General"
    case .developer: "Agents"
    case .notifications: "Notifications"
    case .terminal: "Terminal"
    case .worktree: "Worktrees"
    case .forges: "Git Hosting"
    case .scripts, .repositoryScripts: "Scripts"
    case .shortcuts: "Shortcuts"
    case .repository: "Settings"
    }
  }

  public var icon: KitIcon.Name {
    switch self {
    case .general, .repository: .gear
    case .developer: .agent
    case .notifications: .bell
    case .terminal: .terminal
    case .worktree: .branch
    case .forges: .cloud
    case .scripts, .repositoryScripts: .run
    case .shortcuts: .keyboard
    }
  }

  /// The repository ID for repository-scoped sections.
  public var repositoryID: String? {
    switch self {
    case .repository(let id), .repositoryScripts(let id):
      id
    default:
      nil
    }
  }
}
