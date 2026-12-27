import Foundation
import Testing

@testable import supacode

@MainActor
struct SidebarHighlightOrderingTests {
  private func candidate(
    _ id: String, branch: String, since: TimeInterval? = nil
  ) -> SidebarHighlightOrdering.Candidate {
    .init(id: WorktreeID(id), branchName: branch, since: since.map(Date.init(timeIntervalSince1970:)))
  }

  @Test func longestComesFirstAndAnUnknownStartLast() {
    let ids = SidebarHighlightOrdering.byLongest([
      candidate("unknown", branch: "alpha"),
      candidate("new", branch: "bravo", since: 90),
      candidate("old", branch: "charlie", since: 10),
    ])
    #expect(ids == ["old", "new", "unknown"])
  }

  @Test func namesSortCaseInsensitively() {
    let ids = SidebarHighlightOrdering.byName([
      candidate("z", branch: "Zulu"),
      candidate("a", branch: "alpha"),
      candidate("b", branch: "Bravo"),
    ])
    #expect(ids == ["a", "b", "z"])
  }

  @Test func equalRowsFallBackToTheirIDForDeterminism() {
    let same = [
      candidate("second", branch: "main", since: 10),
      candidate("first", branch: "main", since: 10),
    ]
    #expect(SidebarHighlightOrdering.byName(same) == ["first", "second"])
    #expect(SidebarHighlightOrdering.byLongest(same) == ["first", "second"])
  }
}
