import SupacodeSettingsShared

/// A script that runs by itself.
struct ScriptHook: Hashable {
  let title: String
  let icon: KitIcon.Name
  let note: String
  let command: WritableKeyPath<RepositorySettings, String>
  var runs = true

  static let afterCreating = ScriptHook(
    title: "After creating", icon: .download, note: "Runs once, in the first terminal of a new worktree.",
    command: \.setupScript)
  /// The app opens no first terminal for a worktree it creates on another machine, so nothing runs there.
  static let afterCreatingRemotely = ScriptHook(
    title: "After creating", icon: .download, note: "Does not run in worktrees on another machine.",
    command: \.setupScript, runs: false)
  static let beforeArchiving = ScriptHook(
    title: "Before archiving", icon: .archive, note: "Runs before a worktree is archived.", command: \.archiveScript)
  static let beforeDeleting = ScriptHook(
    title: "Before deleting", icon: .trash, note: "Runs before a worktree is deleted.", command: \.deleteScript)
  static let beforeRemovingFolder = ScriptHook(
    title: "Before deleting", icon: .trash, note: "Runs before this folder is removed from Supacode.",
    command: \.deleteScript)
  static let openingFile = ScriptHook(
    title: "Opening a file", icon: .file,
    note: "Opens the file you click. Without it the global script does, then the default app.",
    command: \.openFileScript)

  /// Only a Git repository has worktrees to create and archive.
  static func all(isGitRepository: Bool, isRemote: Bool) -> [ScriptHook] {
    guard isGitRepository else { return [beforeRemovingFolder, openingFile] }
    return [isRemote ? afterCreatingRemotely : afterCreating, beforeArchiving, beforeDeleting, openingFile]
  }
}
