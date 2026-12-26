import SupacodeSettingsShared

/// A script that runs by itself.
enum ScriptHook: CaseIterable {
  case afterCreating
  case beforeArchiving
  case beforeDeleting
  case openingFile

  /// Only a Git repository has worktrees to create and archive.
  static func all(isGitRepository: Bool) -> [ScriptHook] {
    isGitRepository ? allCases : [.beforeDeleting, .openingFile]
  }

  var title: String {
    switch self {
    case .afterCreating: "After creating"
    case .beforeArchiving: "Before archiving"
    case .beforeDeleting: "Before deleting"
    case .openingFile: "Opening a file"
    }
  }

  var icon: KitIcon.Name {
    switch self {
    case .afterCreating: .download
    case .beforeArchiving: .archive
    case .beforeDeleting: .trash
    case .openingFile: .file
    }
  }

  /// The app opens no first terminal for a worktree it creates on another machine, and that is where the script runs.
  func runs(isRemote: Bool) -> Bool { !isRemote || self != .afterCreating }

  func note(isGitRepository: Bool, isRemote: Bool) -> String {
    switch self {
    case .afterCreating where isRemote: "Does not run in worktrees on another machine."
    case .afterCreating: "Runs once, in the first terminal of a new worktree."
    case .beforeArchiving: "Runs before a worktree is archived."
    case .beforeDeleting where !isGitRepository: "Runs before this folder is removed from Supacode."
    case .beforeDeleting: "Runs before a worktree is deleted."
    case .openingFile: "Opens the file you click. Without it the global script does, then the default app."
    }
  }

  var command: WritableKeyPath<RepositorySettings, String> {
    switch self {
    case .afterCreating: \.setupScript
    case .beforeArchiving: \.archiveScript
    case .beforeDeleting: \.deleteScript
    case .openingFile: \.openFileScript
    }
  }
}
