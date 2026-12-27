/// What Git forbids in a branch name (`git check-ref-format --branch`), in words.
nonisolated enum BranchNameRules {
  /// Checked while typing; `nil` also for a name that more letters can still make right.
  static func problem(in name: String) -> String? {
    if name.contains(where: \.isWhitespace) { return "A branch name cannot contain spaces." }
    if name.contains("..") { return "A branch name cannot contain two dots in a row." }
    if name.contains("//") { return "A branch name cannot contain two slashes in a row." }
    if name.contains("@{") { return "A branch name cannot contain “@{”." }
    if let character = name.first(where: { "~^:?*[\\".contains($0) }) {
      return "A branch name cannot contain “\(character)”."
    }
    if name.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) {
      return "A branch name cannot contain control characters."
    }
    if name.hasPrefix("-") { return "A branch name cannot start with a dash." }
    if name.hasPrefix("/") { return "A branch name cannot start with a slash." }
    let parts = name.split(separator: "/", omittingEmptySubsequences: false)
    if parts.contains(where: { $0.hasPrefix(".") }) {
      return "No part of a branch name can start with a dot."
    }
    if parts.dropLast().contains(where: { $0.hasSuffix(".lock") }) {
      return "No part of a branch name can end with “.lock”."
    }
    return nil
  }

  /// Checked when the name is used.
  static func problemWhenDone(in name: String) -> String? {
    if let problem = problem(in: name) { return problem }
    if name.hasSuffix("/") { return "A branch name cannot end with a slash." }
    if name.hasSuffix(".") { return "A branch name cannot end with a dot." }
    if name.hasSuffix(".lock") { return "A branch name cannot end with “.lock”." }
    if name == "HEAD" { return "Git keeps the name “HEAD” for itself." }
    return nil
  }
}
