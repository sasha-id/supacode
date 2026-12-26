import SupacodeSettingsShared
import Testing

@testable import supacode

struct BranchListTests {
  private let inventory = GitBranchInventory(
    localBranches: ["Feature/X", "main"],
    remotes: [
      GitRemoteBranchGroup(name: "origin", branches: ["dev", "main"]),
      GitRemoteBranchGroup(name: "fork", branches: ["main"]),
    ]
  )

  @Test func remoteBranchesComeBeforeLocalOnes() {
    #expect(BranchList(inventory).baseRefs == ["origin/dev", "origin/main", "fork/main", "Feature/X", "main"])
  }

  @Test func theAutomaticBaseLeadsAndIsListedOnce() {
    #expect(
      BranchList(inventory, automatic: "origin/main").baseRefs == [
        "origin/main", "origin/dev", "fork/main", "Feature/X", "main",
      ])
    #expect(BranchList(inventory, automatic: "HEAD").baseRefs.first == "HEAD")
  }

  @Test func namesHaveNoRemoteAndNoCase() {
    #expect(BranchList(inventory).names == ["dev", "main", "feature/x"])
  }

  @Test func containsOnlyWholeRefsAndKnowsNothingWhenEmpty() {
    let list = BranchList(inventory)
    #expect(list.contains("fork/main") && list.contains("Feature/X"))
    #expect(!list.contains("fork/dev") && !list.contains("dev"))
    #expect(BranchList(GitBranchInventory()).contains("anything"))
    #expect(list.upstreams == [.branch("origin/dev"), .branch("origin/main"), .branch("fork/main")])
  }
}
