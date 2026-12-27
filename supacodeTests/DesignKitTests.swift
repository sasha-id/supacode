import AppKit
import SwiftUI
import Testing

@testable import SupacodeSettingsShared

@MainActor
struct DesignKitTests {
  // MARK: - Colours. The expected values are the drawings' own colours, as a browser mixes them.

  @Test func darkThemeMixesTheDrawnColours() {
    let theme = KitTheme(background: Self.color(0x23_2331), foreground: Self.color(0xCD_D1E3))
    #expect(theme.isDark)
    #expect(Self.hex(theme.frame) == 0x1B_1B26)
    #expect(Self.hex(theme.raised) == 0x2A_2A39)
    #expect(Self.hex(theme.text2) == 0x9B_9EAF)
    #expect(Self.hex(theme.line2) == 0x54_5565)
    #expect(Self.hex(theme.green) == 0x76_B680)
    #expect(Self.hex(theme.orange) == 0xCD_9874)
    #expect(Self.hex(theme.redText) == 0xDB_8E8D)
  }

  @Test func lightThemeAlsoMixesTheHuesWithBlack() {
    let theme = KitTheme(background: Self.color(0xFB_FBFE), foreground: Self.color(0x2B_2B3D))
    #expect(!theme.isDark)
    #expect(Self.hex(theme.frame) == 0xEE_EEF3)
    #expect(Self.hex(theme.raised) == 0xFB_FBFE)
    #expect(Self.hex(theme.text2) == 0x57_5767)
    #expect(Self.hex(theme.line2) == 0xB2_B2BC)
    #expect(Self.hex(theme.green) == 0x4A_7451)
    #expect(Self.hex(theme.orange) == 0x87_6148)
    #expect(Self.hex(theme.redText) == 0x74_3F42)
  }

  @Test func themesFromTheSameTerminalColoursAreEqual() {
    let theme = KitTheme(background: Self.color(0x23_2331), foreground: Self.color(0xCD_D1E3))
    #expect(theme == KitTheme(background: Self.color(0x23_2331), foreground: Self.color(0xCD_D1E3)))
    #expect(theme != KitTheme(background: Self.color(0x23_2332), foreground: Self.color(0xCD_D1E3)))
  }

  @Test func aTerminalThemeWithTooLittleContrastGivesWayToTheSystemPair() {
    let dark = KitTheme(background: Self.color(0x23_2331), foreground: Self.color(0x4A_4A55))
    #expect(dark == .system(.dark))
    let light = KitTheme(background: Self.color(0xFB_FBFE), foreground: Self.color(0xC8_C8D0))
    #expect(light == .system(.light))
  }

  @Test func rowsStartAsDrawnBelowTheirHeadings() {
    #expect([0, 1, 2, 3].map(KitMetrics().rowIndent(level:)) == [8, 21, 35, 49])
    #expect([0, 1, 2].map(KitMetrics(scale: 1.5).rowIndent(level:)) == [12, 32, 53])
  }

  // MARK: - The status filter

  @Test(
    arguments: [
      // All at their full width, sharing what is left.
      (200, [40, 40, 40, 40, 40]),
      (150, [30, 30, 30, 30, 30]),
      // The first loses its word, the others keep their gaps.
      (149, [29, 30, 30, 30, 30]),
      (130, [10, 30, 30, 30, 30]),
      // Then the gaps shrink, equally.
      (129, [21, 27, 27, 27, 27]),
      (118, [10, 27, 27, 27, 27]),
      // Every number stays, however narrow.
      (60, [10, 27, 27, 27, 27]),
    ] as [(CGFloat, [CGFloat])])
  func filterChipsGiveWayInTurn(room: CGFloat, widths: [CGFloat]) {
    #expect(
      KitFilterBarLayout.widths(full: [30, 30, 30, 30, 30], least: [10, 27, 27, 27, 27], room: room) == widths)
  }

  @Test func aLongNumberTakesItsRoomFromTheOtherChips() {
    let widths = KitFilterBarLayout.widths(full: [30, 60, 30, 30, 30], least: [10, 57, 27, 27, 27], room: 220)
    #expect(widths == [40, 60, 40, 40, 40])
  }

  // MARK: - Names. Every character is 6 points wide.

  @Test func neighboursKeepWhatTellsThemApart() {
    let tails = KitNameShortener.tailLengths(in: Self.branches)
    #expect(tails["bugfix/stop-map-tiles-reloading-when-the-window-resizes"] == "window-resizes".count)
    #expect(tails["bugfix/stop-map-tiles-reloading-when-the-language-changes"] == "language-changes".count)
    #expect(tails["bugfix/marker-labels-overlap-on-small-screens"] == "on-small-screens".count)
    #expect(tails["bugfix/marker-labels-overlap-after-zooming-out"] == "after-zooming-out".count)
    #expect(tails["bugfix/keyboard-pan-speed"] == "pan-speed".count)
    #expect(tails["main"] == "main".count)
  }

  @Test func aNameOnItsOwnKeepsItsLastWords() {
    #expect(KitNameShortener.tailLength(of: Self.branches[1]) == "changes".count)
    #expect(KitNameShortener.tailLength(of: "bugfix/keyboard-pan-speed") == "pan-speed".count)
    #expect(KitNameShortener.tailLength(of: "main") == "main".count)
  }

  @Test(arguments: [
    (0, 14, 120.0, "b/st…window-resizes"),
    (0, 14, 200, "b/stop-map-tiles…window-resizes"),
    (0, 14, 300, "b/stop-map-tiles-reloading-when…window-resizes"),
    (1, 16, 160, "b/stop…language-changes"),
    (1, 7, 200, "b/stop-map-tiles…changes"),
    (2, 16, 300, "bugfix/marker-labels-overlap-on-small-screens"),
    (3, 17, 126, "b/m…after-zooming-out"),
    (3, 17, 120, "b/…after-zooming-out"),
    (3, 17, 60, "b/…ing-out"),
    (5, 4, 18, "…in"),
    (4, 9, 120, "b/keyboar…pan-speed"),
    (4, 9, 160, "bugfix/keyboard-pan-speed"),
  ])
  func shortensLikeTheDrawings(index: Int, tail: Int, width: Double, expected: String) {
    let short = KitNameShortener.shorten(Self.branches[index], tail: tail, width: width) { Double($0.count) * 6 }
    #expect(short.prefix + short.rest == expected)
  }

  // MARK: - Scroll line

  private let geometry = KitScrollGeometry(content: 1000, visible: 200, offset: 400, track: 196)

  @Test func handleShowsPlaceAndShare() {
    #expect(geometry.isScrollable)
    #expect(geometry.handleHeight == 39.2)
    #expect(abs(geometry.handleTop - 78.4) < 0.001)
    #expect(!KitScrollGeometry(content: 200.5, visible: 200, offset: 0, track: 196).isScrollable)
  }

  @Test func handleStaysLargeEnoughAndInsideTheTrack() {
    let long = KitScrollGeometry(content: 100_000, visible: 200, offset: 99_800, track: 196)
    #expect(long.handleHeight == 28)
    #expect(long.handleTop == 168)
    let bouncing = KitScrollGeometry(content: 1000, visible: 200, offset: -50, track: 196)
    #expect(bouncing.handleTop == 0)
  }

  /// The place in the list, and how high its rows are together.
  private static func place(_ offset: CGFloat, content: CGFloat) -> KitScrollGeometry {
    KitScrollGeometry(content: content, visible: 200, offset: offset, track: 196)
  }

  @Test func aListAtItsTopShowsRowsThatArriveThere() {
    var hold = KitTopHold()
    // The rows, then the place, which an animation changes more than once.
    let returns = hold.returnsToTop(
      from: Self.place(0, content: 1000), to: Self.place(0, content: 1114), at: 10, isByHand: false)
    #expect(!returns)
    for time in [10, 10.1, 10.3] {
      let returnsAgain = hold.returnsToTop(
        from: Self.place(0, content: 1114), to: Self.place(114, content: 1114), at: time, isByHand: false)
      #expect(returnsAgain)
    }
  }

  @Test func aListAtItsTopStaysThereWhenThePlaceChangesFirst() {
    var hold = KitTopHold()
    let returns = hold.returnsToTop(
      from: Self.place(0, content: 1000), to: Self.place(114, content: 1000), at: 10, isByHand: false)
    #expect(!returns)
    let returnsAgain = hold.returnsToTop(
      from: Self.place(114, content: 1000), to: Self.place(114, content: 1114), at: 10.001, isByHand: false)
    #expect(returnsAgain)
  }

  @Test func aScrolledListIsNotMoved() {
    var hold = KitTopHold()
    let returns = hold.returnsToTop(
      from: Self.place(300, content: 1000), to: Self.place(414, content: 1114), at: 10, isByHand: false)
    #expect(!returns)
  }

  @Test func scrollingByHandWinsOverRowsThatArrive() {
    var hold = KitTopHold()
    _ = hold.returnsToTop(
      from: Self.place(0, content: 1000), to: Self.place(0, content: 1114), at: 10, isByHand: false)
    let returns = hold.returnsToTop(
      from: Self.place(0, content: 1114), to: Self.place(40, content: 1114), at: 10.1, isByHand: true)
    #expect(!returns)
    let returnsAgain = hold.returnsToTop(
      from: Self.place(40, content: 1114), to: Self.place(154, content: 1228), at: 10.15, isByHand: false)
    #expect(!returnsAgain)
  }

  @Test func scrollingToARowIsNoArrival() {
    var hold = KitTopHold()
    // VoiceOver, or the code itself, with the same rows.
    let returns = hold.returnsToTop(
      from: Self.place(0, content: 1000), to: Self.place(300, content: 1000), at: 10, isByHand: false)
    #expect(!returns)
    let returnsAgain = hold.returnsToTop(
      from: Self.place(300, content: 1000), to: Self.place(414, content: 1114), at: 12, isByHand: false)
    #expect(!returnsAgain)
  }

  @Test func aClickOnTheTrackCentresThatPlace() {
    #expect(geometry.offset(centredAt: 98) == 400)
    #expect(geometry.offset(centredAt: 0) == 0)
    #expect(geometry.offset(centredAt: 196) == 800)
  }

  @Test func draggingTheHandleToTheEndReachesTheEnd() {
    #expect(abs(geometry.offset(draggedBy: 78.4) - 800) < 0.001)
    #expect(geometry.offset(draggedBy: -500) == 0)
  }

  @Test func aMarkShowsOnlyWhileItsPlaceIsOutOfView() {
    #expect(geometry.markTop(at: 0.1) == 19.6)
    #expect(geometry.markTop(at: 0.5) == nil)
    #expect(geometry.markTop(at: 0.9) == 176.4)
  }

  @Test func theWheelOverTheLineReachesTheViewUnderIt() {
    let scrollView = NSScrollView(frame: CGRect(x: 0, y: 0, width: 100, height: 200))
    let document = NSView(frame: CGRect(x: 0, y: 0, width: 100, height: 1000))
    let surface = NSView(frame: document.bounds)
    document.addSubview(surface)
    scrollView.documentView = document
    let line = KitScrollLineView()
    line.attach(to: scrollView)
    #expect(line.wheelTarget(at: CGPoint(x: 95, y: 50)) === surface)
  }

  // MARK: - Dialog keys

  @Test func returnNeverDestroys() {
    let delete = KitDialogAction.destructive("Delete") {}
    #expect(delete.shortcuts.map(\.kitHint) == ["⌘↩"])
    #expect(KitDialogAction.destructive("Quit and Stop All Agents", hasKey: false) {}.shortcuts.isEmpty)
  }

  @Test func returnConfirmsUnlessWorkWouldStop() {
    #expect(KitDialogAction.confirm("Create") {}.shortcuts.map(\.kitHint) == ["↩"])
    #expect(KitDialogAction.confirm("Stop and Archive", key: .commandReturn) {}.shortcuts.map(\.kitHint) == ["⌘↩"])
    #expect(KitDialogAction.confirm("Run Command", key: .none) {}.shortcuts.isEmpty)
  }

  @Test func escapeCancelsAndReturnToWhereStayingIsSafe() {
    #expect(KitDialogAction.cancel {}.shortcuts.map(\.kitHint) == ["Esc"])
    #expect(KitDialogAction.cancel(isDefault: true) {}.shortcuts.map(\.kitHint) == ["↩", "Esc"])
  }

  // MARK: - Icons

  @Test func everyDrawingFillsItsPlaceOnTheGrid() {
    let grid = CGRect(x: 0, y: 0, width: 16, height: 16)
    for name in KitIcon.Name.allCases {
      let path = KitSVGPath.parse(name.rawValue)
      #expect(!path.isEmpty && grid.contains(path.boundingRect), "\(name)")
    }
  }

  @Test func menuIconsStayTemplatesBelowTheTintOfTheWindow() throws {
    // Without the flag they are black, also in a dark menu.
    let content = Color.clear.contentShape(.rect)
      .contextMenu {
        Button {
        } label: {
          Label("Copy", kitIcon: .copy)
        }
        Menu {
          Button("Path") {}
        } label: {
          Label("Open With", kitIcon: .window)
        }
      }
      .kitTheme(nil)
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: .borderless, backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    let host = NSHostingView(rootView: content)
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    let click = try #require(
      NSEvent.mouseEvent(
        with: .rightMouseDown, location: NSPoint(x: 50, y: 50), modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    let menu = try #require(host.menu(for: click))
    #expect(menu.items.map(\.title) == ["Copy", "Open With"])
    #expect(menu.items.allSatisfy { $0.image?.isTemplate == true })
  }

  @Test func arcsBendTheDrawnWay() {
    let circle = KitSVGPath.parse("M8 2.5a5.5 5.5 0 100 11 5.5 5.5 0 000-11z").boundingRect
    #expect(abs(circle.minX - 2.5) < 0.01 && abs(circle.maxX - 13.5) < 0.01)
    let working = KitSVGPath.parse("M13.5 8A5.5 5.5 0 118 2.5")
    #expect(abs(working.boundingRect.minX - 2.5) < 0.01)
    #expect(abs(working.boundingRect.maxY - 13.5) < 0.01)
  }

  private static let branches = [
    "bugfix/stop-map-tiles-reloading-when-the-window-resizes",
    "bugfix/stop-map-tiles-reloading-when-the-language-changes",
    "bugfix/marker-labels-overlap-on-small-screens",
    "bugfix/marker-labels-overlap-after-zooming-out",
    "bugfix/keyboard-pan-speed",
    "main",
  ]

  private static func color(_ hex: Int) -> NSColor {
    NSColor(
      srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
      blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
  }

  private static func hex(_ color: Color) -> Int {
    guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return -1 }
    return [rgb.redComponent, rgb.greenComponent, rgb.blueComponent]
      .reduce(0) { $0 << 8 | Int(($1 * 255).rounded()) }
  }
}
