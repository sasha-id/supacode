import SupacodeSettingsShared

/// A setting of a repository that follows the global one until it has a value of its own.
public enum SettingOverride: CaseIterable {
  case folder
  case copy
  case afterMerge
  case mergeMethod
  case editor
  case openFiles

  var label: String {
    switch self {
    case .folder: "Folder for new worktrees"
    case .copy: "Also copy"
    case .afterMerge: "When a pull request is merged"
    case .mergeMethod: "Merge method"
    case .editor: "Open worktrees with"
    case .openFiles: "Open files with"
    }
  }

  /// The row of the page that search leads to.
  var settingID: String { "repository.\(self)" }

  /// Further words that find it: what the repository has instead of the global value.
  func searchWords(in settings: RepositorySettings) -> [String] {
    switch self {
    case .folder: [settings.worktreeBaseDirectoryPath].compactMap(\.self)
    case .copy: ["ignored files", "untracked files"]
    case .afterMerge: [settings.mergedWorktreeAction?.choice].compactMap(\.self)
    case .mergeMethod: [settings.pullRequestMergeStrategy?.title].compactMap(\.self)
    case .editor: ["editor", "app"]
    case .openFiles: ["script"]
    }
  }

  /// Those the page shows as overridden, also when the value is the same as the global one.
  static func overridden(in state: RepositorySettingsFeature.State) -> [SettingOverride] {
    overridden(in: state.settings, isRemote: state.host != nil, isBare: state.isBareRepository)
  }

  static func overridden(
    in settings: RepositorySettings, isRemote: Bool, isBare: Bool = false
  ) -> [SettingOverride] {
    allCases.filter { $0.applies(isRemote: isRemote, isBare: isBare) && $0.isSet(in: settings) }
  }

  func isSet(in settings: RepositorySettings) -> Bool {
    switch self {
    case .folder, .copy, .afterMerge, .mergeMethod: !isSame(in: settings, .default)
    case .editor: OpenWorktreeAction.allCases.contains { $0.settingsID == settings.openActionID }
    case .openFiles: !settings.openFileScript.allSatisfy(\.isWhitespace)
    }
  }

  func reset(_ settings: inout RepositorySettings) { assign(from: .default, to: &settings) }

  func isSame(in settings: RepositorySettings, _ other: RepositorySettings) -> Bool {
    var copy = settings
    assign(from: other, to: &copy)
    return copy == settings
  }

  private func assign(from source: RepositorySettings, to settings: inout RepositorySettings) {
    switch self {
    case .folder: settings.worktreeBaseDirectoryPath = source.worktreeBaseDirectoryPath
    case .copy:
      settings.copyIgnoredOnWorktreeCreate = source.copyIgnoredOnWorktreeCreate
      settings.copyUntrackedOnWorktreeCreate = source.copyUntrackedOnWorktreeCreate
    case .afterMerge: settings.mergedWorktreeAction = source.mergedWorktreeAction
    case .mergeMethod: settings.pullRequestMergeStrategy = source.pullRequestMergeStrategy
    case .editor: settings.openActionID = source.openActionID
    case .openFiles: settings.openFileScript = source.openFileScript
    }
  }

  /// The app copies nothing into a bare repository's worktrees, and another machine has its own folder.
  private func applies(isRemote: Bool, isBare: Bool) -> Bool {
    switch self {
    case .folder: !isRemote
    case .copy: !isRemote && !isBare
    case .afterMerge, .mergeMethod, .editor, .openFiles: true
    }
  }
}
