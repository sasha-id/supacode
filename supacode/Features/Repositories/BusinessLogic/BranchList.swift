import Foundation
import SupacodeSettingsShared

/// The branches a new worktree can start from or track. Built once when they are loaded, so that opening
/// a list or typing in it only filters.
struct BranchList: Equatable {
  /// `origin/main`, remote by remote.
  let remote: [String]
  let local: [String]
  /// What "Start from" offers. The automatic base leads, also when it is no branch (`HEAD`).
  let baseRefs: [String]
  /// What "Tracks" offers.
  let upstreams: [WorktreeUpstreamPreference]
  private let refs: Set<String>
  /// Every branch name in lower case and without its remote, to find a free one.
  let names: Set<String>

  init(_ inventory: GitBranchInventory, automatic: String = "") {
    remote = inventory.remotes.flatMap { remote in remote.branches.map { "\(remote.name)/\($0)" } }
    local = inventory.localBranches
    let all = remote + local
    baseRefs = automatic.isEmpty ? all : [automatic] + all.filter { $0 != automatic }
    upstreams = remote.map(WorktreeUpstreamPreference.branch)
    refs = Set(all)
    names = Set((local + inventory.remotes.flatMap(\.branches)).map { $0.lowercased() })
  }

  /// An empty list also stands for one that could not be loaded, which proves nothing.
  func contains(_ ref: String) -> Bool { refs.isEmpty || refs.contains(ref) }
}
