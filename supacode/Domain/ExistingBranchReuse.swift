import Foundation

/// How a branch name stands against the repository's local branches.
nonisolated enum GitBranchAvailability: Equatable, Sendable {
  case absent
  /// The branch exists and no worktree has it checked out.
  case reusable
  case checkedOut(worktreePath: String)
}

/// The rules for checking an existing branch out into a new worktree. Such a branch and its
/// upstream belong to the user, so no failure, cancel or retry may touch them.
nonisolated enum ExistingBranchReuse {
  struct Refusal: Equatable, Sendable {
    let title: String
    let message: String
  }

  static func refusal(
    branch: String,
    availability: GitBranchAvailability,
    isNameInUse: Bool,
    folder: URL
  ) -> Refusal? {
    switch availability {
    case .absent:
      return Refusal(title: "Local branch not found", message: notFoundMessage(branch))
    case .checkedOut(let worktreePath):
      return checkedOutRefusal(worktreePath: worktreePath)
    case .reusable:
      break
    }
    if isNameInUse {
      return Refusal(
        title: "Branch is in use",
        message: "Another worktree named '\(branch)' exists or is being created.")
    }
    return folderRefusal(folder)
  }

  /// For every creation, also of a new branch.
  static func folderRefusal(_ folder: URL) -> Refusal? {
    // Git accepts an empty folder, and a cancel would then remove a folder this creation didn't make.
    let path = folder.path(percentEncoded: false)
    if FileManager.default.fileExists(atPath: path) {
      return Refusal(
        title: "Worktree folder already exists",
        message: "'\(path)' already exists. Choose a different worktree name or parent folder.")
    }
    return nil
  }

  static func checkedOutRefusal(worktreePath: String) -> Refusal {
    Refusal(title: "Branch already checked out", message: checkedOutMessage(worktreePath))
  }

  /// Git's announcement (stderr, `LC_ALL=C`) that it is checking `branch` out into a new worktree.
  /// `wt` also succeeds without it, by handing back a worktree somebody else made.
  static func isCheckoutAnnouncement(_ line: String, branch: String) -> Bool {
    line == "Preparing worktree (checking out '\(branch)')"
  }

  /// What the New Worktree prompt says about a submitted name; `nil` lets the creation start.
  static func promptMessage(
    branch: String,
    isRemote: Bool,
    reuseExistingBranch: Bool,
    availability: GitBranchAvailability?
  ) -> String? {
    guard !isRemote else {
      return "Branch name already exists. An existing branch can be reused only in a local repository."
    }
    switch availability {
    case nil:
      return "Couldn't check whether the branch is available. Try again."
    case .reusable:
      return reuseExistingBranch ? nil : "Branch already exists. Turn on Reuse existing branch to check it out."
    case .checkedOut(let worktreePath):
      return checkedOutMessage(worktreePath)
    case .absent:
      return reuseExistingBranch ? notFoundMessage(branch) : "Branch name already exists."
    }
  }

  static func checkedOutMessage(_ worktreePath: String) -> String {
    "Branch is already checked out at '\(worktreePath)'."
  }

  private static func notFoundMessage(_ branch: String) -> String {
    "No local branch named '\(branch)' exists."
  }
}
