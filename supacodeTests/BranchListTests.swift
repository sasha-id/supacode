import SupacodeSettingsShared
import Testing

@testable import supacode

struct BranchListTests {
  private let list = BranchList(
    GitBranchInventory(
      localBranches: ["Feature/X", "main"],
      remotes: [
        GitRemoteBranchGroup(name: "origin", branches: ["dev", "main"]),
        GitRemoteBranchGroup(name: "fork", branches: ["main"]),
      ]
    ))

  @Test func remoteBranchesComeBeforeLocalOnes() {
    #expect(list.baseRefs(automatic: "") == ["origin/dev", "origin/main", "fork/main", "Feature/X", "main"])
  }

  @Test func theAutomaticBaseLeadsAndIsListedOnce() {
    #expect(
      list.baseRefs(automatic: "origin/main") == ["origin/main", "origin/dev", "fork/main", "Feature/X", "main"])
    #expect(list.baseRefs(automatic: "HEAD").first == "HEAD")
  }

  @Test func namesHaveNoRemoteAndNoCase() {
    #expect(list.names == ["dev", "main", "feature/x"])
  }
}
