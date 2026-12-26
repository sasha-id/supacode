import Foundation
import SupacodeSettingsShared

/// The branches a new worktree can start from or track. Built once when they are loaded, so that opening
/// a list or typing in it only filters.
struct BranchList: Equatable {
  /// `origin/main`, remote by remote.
  let remote: [String]
  let local: [String]
  /// Every branch name in lower case and without its remote, to find a free one.
  let names: Set<String>

  init(_ inventory: GitBranchInventory) {
    remote = inventory.remotes.flatMap { remote in remote.branches.map { "\(remote.name)/\($0)" } }
    local = inventory.localBranches
    names = Set((local + inventory.remotes.flatMap(\.branches)).map { $0.lowercased() })
  }

  /// `automatic` leads, also when it is no branch (`HEAD`).
  func baseRefs(automatic: String) -> [String] {
    let all = remote + local
    return automatic.isEmpty ? all : [automatic] + all.filter { $0 != automatic }
  }
}
