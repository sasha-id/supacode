import CoreGraphics
import IdentifiedCollections
import SupacodeSettingsShared
import Testing

@testable import supacode

struct TabOverflowTests {
  private func makeTabs(_ count: Int) -> IdentifiedArrayOf<TabItem> {
    IdentifiedArray(
      uniqueElements: (0..<count).map { index in
        TabItem(
          id: TabID(), title: "Tab \(index)",
          content: ContentSnapshot(id: ContentID(), state: .terminal(TerminalContentState(workingDirectory: nil))))
      })
  }

  private func overflow(
    _ tabs: IdentifiedArrayOf<TabItem>, outOfView: Set<TabID>, _ statuses: [TabID: ActivityStatus] = [:]
  ) -> TabOverflow {
    TabOverflow(tabs.filter { outOfView.contains($0.id) }.map { statuses[$0.id] ?? .idle })
  }

  // MARK: - Counts.

  @Test func overflowNone() {
    #expect(overflow(makeTabs(5), outOfView: []).hidden == 0)
  }

  @Test func overflowRight() {
    let tabs = makeTabs(12)
    let result = overflow(
      tabs, outOfView: Set(tabs[6...].map(\.id)), [tabs[9].id: .waiting, tabs[0].id: .waiting, tabs[6].id: .working])
    #expect(result.text("more") == "6 more, 1 needs you")
  }

  @Test func overflowBothSides() {
    let tabs = makeTabs(12)
    let visible = Set(tabs[4..<7].map(\.id))
    let result = overflow(
      tabs, outOfView: Set(tabs.ids).subtracting(visible),
      [tabs[0].id: .waiting, tabs[9].id: .waiting, tabs[3].id: .failed])
    #expect(result.hidden == 9)
    #expect(result.waitingText == "2 need you")
    #expect(result.failedText == "1 failed")
    #expect(result.text("more") == "9 more, 2 need you, 1 failed")
  }

  @Test func finishedAndWorkingAreNotNamed() {
    #expect(TabOverflow([.finished, .working, .idle]).text("more") == "3 more")
  }

  @Test func closedTabLeavesCount() {
    var tabs = makeTabs(3)
    let outOfView = Set(tabs[1...].map(\.id))
    let waiting = tabs[2].id
    #expect(overflow(tabs, outOfView: outOfView, [waiting: .waiting]).text("more") == "2 more, 1 needs you")
    tabs.remove(id: waiting)
    #expect(overflow(tabs, outOfView: outOfView, [waiting: .waiting]).text("more") == "1 more")
  }

  @Test func onlyAWholeTabIsInView() {
    let tab = CGSize(width: 100, height: 24)
    // The visible part of the strip, seen from the tab.
    #expect(TabOverflow.isOutOfView(tab, visible: CGRect(x: -300, y: 0, width: 398, height: 34)))
    #expect(!TabOverflow.isOutOfView(tab, visible: CGRect(x: -300, y: 0, width: 400, height: 34)))
    #expect(TabOverflow.isOutOfView(tab, visible: CGRect(x: 2, y: 0, width: 400, height: 34)))
    #expect(TabOverflow.isOutOfView(tab, visible: CGRect(x: 120, y: 0, width: 400, height: 34)))
    #expect(!TabOverflow.isOutOfView(tab, visible: CGRect(x: -300, y: 0, width: 800, height: 34)))
    // A tab that fills a very narrow strip shows.
    #expect(!TabOverflow.isOutOfView(tab, visible: CGRect(x: 0, y: 0, width: 60, height: 34)))
    // Before the strip is measured nothing is out of view; in one without room everything is.
    #expect(!TabOverflow.isOutOfView(tab, visible: nil))
    #expect(TabOverflow.isOutOfView(tab, visible: .zero))
  }

  // MARK: - Zoom.

  @Test func zoomCountsHiddenPanes() throws {
    let panes = (0..<4).map { _ in Pane(id: PaneID(), tabs: makeTabs(2)) }
    var tree = try SplitTree(view: panes[0].id)
      .inserting(view: panes[1].id, at: panes[0].id, direction: .right)
      .inserting(view: panes[2].id, at: panes[0].id, direction: .down)
      .inserting(view: panes[3].id, at: panes[1].id, direction: .down)
    #expect(TabOverflow.panesHiddenByZoom(in: PaneLayout(tree: tree, panes: .init(uniqueElements: panes))).isEmpty)

    tree = tree.settingZoomed(tree.find(id: panes[0].id.rawValue))
    let layout = PaneLayout(tree: tree, panes: .init(uniqueElements: panes), focusedPaneID: panes[0].id)
    let hidden = TabOverflow.panesHiddenByZoom(in: layout)
    #expect(Set(hidden.map(\.id)) == Set(panes[1...].map(\.id)))

    // Two waiting tabs in one pane are one pane that needs you; the zoomed pane itself does not count.
    let waiting = Set(panes[1].tabs.ids).union(panes[0].tabs.ids)
    let result = TabOverflow(panes: hidden) { waiting.contains($0.id) ? .waiting : .idle }
    #expect(result.text("hidden") == "3 hidden, 1 needs you")

    // A pane in its own window is on screen.
    #expect(TabOverflow.panesHiddenByZoom(in: layout, windowed: [panes[1].id]).count == 2)
  }

  // MARK: - Widths.

  @Test func tabsTakeTheirOwnWidthWhereTheyFit() {
    #expect(TabWidths.fit([60, 140, 100], room: 304, spacing: 2, limits: 128...220) == [60, 140, 100])
    #expect(TabWidths.fit([60, 400], room: .infinity, spacing: 2, limits: 128...220) == [60, 220])
    #expect(TabWidths.fit([], room: 100, spacing: 2, limits: 128...220) == [])
  }

  @Test func onlyAChangedTitleIsMeasured() {
    var widths = TabWidths()
    var measured: [Int] = []
    func pass(_ titles: [String], room: CGFloat = 1000) -> [CGFloat] {
      widths.row(for: titles.map { .init(title: $0) }, room: room, spacing: 2, limits: 10...220) { index in
        measured.append(index)
        return CGFloat(titles[index].count * 10)
      }.widths
    }
    #expect(pass(["one", "three", "four"]) == [30, 50, 40])
    #expect(pass(["one", "three", "four"]) == [30, 50, 40])
    #expect(measured == [0, 1, 2])
    #expect(pass(["one", "seven77", "four"]) == [30, 70, 40])
    #expect(measured == [0, 1, 2, 1])
    #expect(pass(["one", "seven77", "four"], room: 114) == [30, 40, 40])
    #expect(pass(["four", "one"]) == [40, 30])
    #expect(measured == [0, 1, 2, 1])
  }

  @Test func theLongestTitlesGiveWayFirst() {
    #expect(TabWidths.fit([60, 200, 180], room: 364, spacing: 2, limits: 128...220) == [60, 150, 150])
    #expect(TabWidths.fit([60, 200, 140], room: 354, spacing: 2, limits: 128...220) == [60, 150, 140])
  }

  @Test func tabsStopShrinkingAtTheMinimum() {
    #expect(TabWidths.fit([60, 200, 200, 200], room: 200, spacing: 2, limits: 128...220) == [60, 128, 128, 128])
  }

  @Test func anOrdinaryTitleKeepsItsWidthWhenTabsOverflow() {
    #expect(TabWidths.fit([137, 165, 300, 137], room: 400, spacing: 2, limits: 176...220) == [137, 165, 176, 137])
  }

  @Test func aTabAloneGivesWayInsteadOfOverflowing() {
    #expect(TabWidths.fit([137], room: 90, spacing: 2, limits: 176...220) == [90])
    #expect(TabWidths.fit([137], room: 300, spacing: 2, limits: 176...220) == [137])
  }

  @Test func noTabIsWiderThanWhatShows() {
    let row = TabWidths.row([137, 60, 200], room: 180, visible: 100, spacing: 2, limits: 176...220)
    #expect(row == TabWidths.Row(widths: [100, 60, 100], spacing: 2))
  }

  @Test(arguments: [1, 2, 5], [48, 80, 120, 180, 250, 310] as [CGFloat])
  func aNarrowPaneShowsATabAndTheButtonForTheOthers(count: Int, room: CGFloat) {
    let visible = max(48, room - 82)
    let row = TabWidths.row(
      Array(repeating: 137, count: count), room: room, visible: visible, spacing: 2, limits: 176...220)
    #expect(row.widths.allSatisfy { $0 >= 48 })
    // The button shows while the row is wider than the room.
    let overflows = count == 5 || (count == 2 && room < 276)
    #expect((row.width > room) == overflows)
    #expect(row.widths.allSatisfy { $0 <= (overflows ? visible : room) })
  }
}
