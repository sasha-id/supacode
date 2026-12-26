import Foundation

/// The shell command whose output is the diff of one file.
nonisolated enum DiffCommand {
  /// `nil` when a name holds control characters: typed into a terminal, they would act as keys.
  /// `root` is named because a new tab opens where the shell in front of it stands.
  static func input(path: String, isUntracked: Bool, root: String) -> String? {
    guard !(root + path).unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else {
      return nil
    }
    let diff = isUntracked ? "diff --no-index -- /dev/null" : "diff HEAD --"
    return "git -C \(quoted(root)) \(diff) \(quoted(path))"
  }

  private static func quoted(_ value: String) -> String {
    "'\(value.replacing("'", with: #"'\''"#))'"
  }
}
