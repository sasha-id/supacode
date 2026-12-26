import Foundation
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct ArchiveListTests {
  private let now: Date
  private let calendar: Calendar

  init() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
    self.calendar = calendar
    now = try #require(calendar.date(from: DateComponents(year: 2026, month: 7, day: 20, hour: 15)))
  }

  private func ago(days: Int, hours: Int = 0) -> Date {
    now.addingTimeInterval(-Double(days * 24 + hours) * 3600)
  }

  private func row(_ name: String, _ archivedAt: Date?, repository: String = "atlas") -> ArchiveList.Row {
    ArchiveList.Row(
      id: WorktreeID("/tmp/\(repository)/\(name)"), repositoryID: RepositoryID("/tmp/\(repository)"), name: name,
      customTitle: nil, repositoryName: repository, color: nil, archivedAt: archivedAt, isMerged: false,
      isBusy: false, folder: nil)
  }

  private func list(
    _ rows: [ArchiveList.Row], query: String = "", grouping: ArchiveList.Grouping = .date
  ) -> ArchiveList {
    ArchiveList(rows, query: query, grouping: grouping, now: now, calendar: calendar)
  }

  @Test func deletedIn() {
    func text(_ date: Date?, _ period: AutoDeletePeriod?) -> String? {
      ArchiveList.deletedIn(date, period: period, now: now, calendar: calendar)
    }
    #expect(text(ago(days: 0, hours: 2), .fourteenDays) == "14 days")
    #expect(text(ago(days: 1), .fourteenDays) == "13 days")
    #expect(text(ago(days: 13), .fourteenDays) == "Tomorrow")
    #expect(text(ago(days: 14), .fourteenDays) == "Today")
    #expect(text(ago(days: 13), nil) == nil)
    #expect(text(nil, .fourteenDays) == nil)
  }

  @Test func archivedAge() {
    func text(_ date: Date?) -> String { ArchiveList.archived(date, now: now, calendar: calendar) }
    #expect(text(now) == "Just now")
    #expect(text(now.addingTimeInterval(-60)) == "1 minute ago")
    #expect(text(ago(days: 0, hours: 5)) == "5 hours ago")
    // The day counts, not 24 hours.
    #expect(text(ago(days: 0, hours: 16)) == "Yesterday")
    #expect(text(ago(days: 3)) == "3 days ago")
    #expect(text(nil).isEmpty)
  }

  @Test func groupsByDay() {
    let result = list([
      row("older", ago(days: 8)), row("undated", nil), row("week", ago(days: 7)), row("today", ago(days: 0, hours: 2)),
      row("yesterday", ago(days: 1)),
    ])
    #expect(result.groups.map(\.title) == ["Today", "Last 7 days", "Older"])
    #expect(result.groups.map { $0.rows.map(\.name) } == [["today"], ["yesterday", "week"], ["older", "undated"]])
  }

  @Test func groupsByRepository() {
    let result = list(
      [
        row("b", ago(days: 1), repository: "zoo"), row("a", ago(days: 3)), row("c", ago(days: 2)),
      ], grouping: .repository)
    #expect(result.groups.map(\.title) == ["atlas", "zoo"])
    #expect(result.groups.map { $0.rows.map(\.name) } == [["c", "a"], ["b"]])
  }

  @Test func searchLooksAtNameAndRepository() {
    let rows = [row("feature/tunnel", ago(days: 1)), row("bugfix/maps", ago(days: 1), repository: "tunnels")]
    #expect(list(rows, query: " TUNNEL ").groups.flatMap(\.rows).count == 2)
    #expect(list(rows, query: "maps").groups.flatMap(\.rows).map(\.name) == ["bugfix/maps"])
    #expect(list(rows, query: "tunel").groups.isEmpty)
  }
}
