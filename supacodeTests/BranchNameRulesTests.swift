import Testing

@testable import supacode

struct BranchNameRulesTests {
  @Test func dotsMessage() {
    #expect(
      BranchNameRules.problem(in: "feature/print..view") == "A branch name cannot contain two dots in a row.")
  }

  @Test(arguments: [
    "a b", "a//b", "a@{b", "a~b", "a^b", "a:b", "a?b", "a*b", "a[b", "a\\b", "-a", "/a", ".a", "a/.b", "a.lock/b",
    "a\u{7F}b",
  ])
  func refusesWhatGitRefuses(_ name: String) {
    #expect(BranchNameRules.problem(in: name) != nil)
  }

  @Test(arguments: ["", "feature/print-view", "v1.2", "a@b", "umlaut-ä", "feature-", "a.locks/b", "{a}"])
  func acceptsWhatGitAccepts(_ name: String) {
    #expect(BranchNameRules.problemWhenDone(in: name) == nil)
  }

  /// More letters can still make these right, so typing them shows nothing.
  @Test(arguments: ["feature/", "v1.", "a.lock", "HEAD"])
  func waitsForTheRestOfTheName(_ name: String) {
    #expect(BranchNameRules.problem(in: name) == nil)
    #expect(BranchNameRules.problemWhenDone(in: name) != nil)
  }
}
