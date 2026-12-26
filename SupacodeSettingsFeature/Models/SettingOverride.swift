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

  /// Those the page shows as overridden, also when the value is the same as the global one.
  static func overridden(in state: RepositorySettingsFeature.State) -> [SettingOverride] {
    allCases.filter { $0.applies(to: state) && $0.isSet(in: state.settings) }
  }

  func isSet(in settings: RepositorySettings) -> Bool {
    switch self {
    case .folder: settings.worktreeBaseDirectoryPath != nil
    case .copy: settings.copyIgnoredOnWorktreeCreate != nil || settings.copyUntrackedOnWorktreeCreate != nil
    case .afterMerge: settings.mergedWorktreeAction != nil
    case .mergeMethod: settings.pullRequestMergeStrategy != nil
    case .editor:
      settings.openActionID != OpenWorktreeAction.automaticSettingsID
        && OpenWorktreeAction.allCases.contains { $0.settingsID == settings.openActionID }
    case .openFiles: !settings.openFileScript.allSatisfy(\.isWhitespace)
    }
  }

  func reset(_ settings: inout RepositorySettings) {
    switch self {
    case .folder: settings.worktreeBaseDirectoryPath = nil
    case .copy:
      settings.copyIgnoredOnWorktreeCreate = nil
      settings.copyUntrackedOnWorktreeCreate = nil
    case .afterMerge: settings.mergedWorktreeAction = nil
    case .mergeMethod: settings.pullRequestMergeStrategy = nil
    case .editor: settings.openActionID = OpenWorktreeAction.automaticSettingsID
    case .openFiles: settings.openFileScript = ""
    }
  }

  /// The app copies nothing into a bare repository's worktrees, and another machine has its own folder.
  private func applies(to state: RepositorySettingsFeature.State) -> Bool {
    switch self {
    case .folder: state.host == nil
    case .copy: state.host == nil && !state.isBareRepository
    case .afterMerge, .mergeMethod, .editor, .openFiles: true
    }
  }
}
