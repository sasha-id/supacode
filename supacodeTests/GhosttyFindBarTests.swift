import Testing

@testable import supacode

@MainActor
struct GhosttyFindBarTests {
  @Test func findWords() {
    #expect(TerminalFindBar.words(needle: "error", selected: 2, total: 16) == "3 of 16")
    #expect(TerminalFindBar.words(needle: "error", selected: 15, total: 16) == "Last match, 16 of 16")
    #expect(TerminalFindBar.words(needle: "error", selected: nil, total: 0) == "No results")
    #expect(TerminalFindBar.words(needle: "error", selected: 0, total: 1) == "1 of 1")
  }

  @Test func matchesWithoutASelectedOneAreCounted() {
    #expect(TerminalFindBar.words(needle: "error", selected: nil, total: 3) == "3 matches")
    #expect(TerminalFindBar.words(needle: "error", selected: nil, total: 1) == "1 match")
  }

  @Test func nothingIsSaidBeforeThereIsACount() {
    #expect(TerminalFindBar.words(needle: "error", selected: nil, total: nil) == nil)
    #expect(TerminalFindBar.words(needle: "error", selected: 2, total: nil) == nil)
    #expect(TerminalFindBar.words(needle: "", selected: nil, total: 0) == nil)
  }
}
