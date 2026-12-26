import Foundation

/// The shell command whose output is the diff of one file.
nonisolated enum DiffCommand {
  /// `nil` when a path holds control characters, which would act as keys in a terminal, or a
  /// backslash, which fish reads inside single quotes and other shells do not.
  /// `root` is named because a new tab opens where the shell in front of it stands.
  static func input(path: String, isUntracked: Bool, root: String) -> String? {
    let isUnsafe = (root + path).unicodeScalars.contains { $0 == "\\" || $0.properties.generalCategory == .control }
    guard !isUnsafe else { return nil }
    let diff = isUntracked ? "diff --no-index -- /dev/null" : "diff HEAD --"
    return "git --literal-pathspecs -C \(quoted(root)) \(diff) \(quoted(path))"
  }

  private static func quoted(_ value: String) -> String {
    "'\(value.replacing("'", with: #"'\''"#))'"
  }
}
