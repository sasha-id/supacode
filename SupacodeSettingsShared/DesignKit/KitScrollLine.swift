import AppKit
import SwiftUI

/// A small mark beside the scroll line, for something that needs the person further up or down.
public nonisolated struct KitScrollMark: Hashable, Sendable {
  /// Where it is in the content: 0 at the top, 1 at the bottom.
  public let position: CGFloat
  public let status: ActivityStatus

  public init(position: CGFloat, status: ActivityStatus = .waiting) {
    self.position = position
    self.status = status
  }
}

extension View {
  /// Replaces the system scroller of a `ScrollView` or `List` by a thin line over the content that widens under the
  /// pointer. Apply it to the scrolling view itself. Wheel, keys and VoiceOver scroll as always.
  /// With `staysAtTop` a list that shows its top still shows it when rows arrive there; a `List` keeps the old rows in
  /// place instead. Off while the code scrolls to a row.
  public func kitScrollLine(marks: [KitScrollMark] = [], staysAtTop: Bool = false) -> some View {
    modifier(KitScrollLineModifier(marks: marks, staysAtTop: staysAtTop))
  }
}

private struct KitScrollLineModifier: ViewModifier {
  let marks: [KitScrollMark]
  let staysAtTop: Bool

  func body(content: Content) -> some View {
    content
      .scrollIndicators(.never)
      .overlay(alignment: .trailing) {
        KitScrollLineHost(marks: marks, staysAtTop: staysAtTop).frame(width: KitScrollLineView.width)
      }
  }
}

private struct KitScrollLineHost: NSViewRepresentable {
  let marks: [KitScrollMark]
  let staysAtTop: Bool

  func makeNSView(context: Context) -> KitScrollLineView { KitScrollLineView() }

  func updateNSView(_ view: KitScrollLineView, context: Context) {
    view.findsScrollView = true
    view.staysAtTop = staysAtTop
    view.update(theme: context.environment.kitTheme, marks: marks)
  }
}

/// Where the handle and the marks are, all measured from the top.
nonisolated struct KitScrollGeometry: Equatable {
  var content: CGFloat
  var visible: CGFloat
  var offset: CGFloat
  var track: CGFloat

  private static let smallestHandle: CGFloat = 28

  private var range: CGFloat { max(content - visible, 0) }

  var isScrollable: Bool { range > 1 && track > Self.smallestHandle }

  var handleHeight: CGFloat { max(Self.smallestHandle, visible * track / content) }

  var handleTop: CGFloat { clamped(offset) * (track - handleHeight) / range }

  /// The offset that brings a place on the track to the middle of the view.
  func offset(centredAt position: CGFloat) -> CGFloat { clamped(position * content / track - visible / 2) }

  /// The offset after the handle moved by `distance` from where it is now.
  func offset(draggedBy distance: CGFloat) -> CGFloat {
    clamped(offset + distance * range / (track - handleHeight))
  }

  /// `nil` while that part of the content is in view.
  func markTop(at position: CGFloat) -> CGFloat? {
    let place = position * content
    return place >= offset && place <= offset + visible ? nil : position * track
  }

  private func clamped(_ offset: CGFloat) -> CGFloat { min(max(offset, 0), range) }
}

/// Tells a list that moved away from its top because its rows changed from one that somebody scrolled.
nonisolated struct KitTopHold {
  private var topSeenAt: TimeInterval?
  private var rowsChangedAt: TimeInterval?

  mutating func reset() { self = Self() }

  /// Whether to go back to the top. Rows and place change one after the other, in either order, and while the change is
  /// animated the place changes many times.
  mutating func returnsToTop(
    from old: KitScrollGeometry, to new: KitScrollGeometry, at time: TimeInterval, isByHand: Bool
  ) -> Bool {
    guard !isByHand else {
      reset()
      return false
    }
    if old.offset <= 1 { topSeenAt = time }
    if new.content != old.content, let topSeenAt, time - topSeenAt < 0.1 { rowsChangedAt = time }
    guard new.offset > 1, let rowsChangedAt else { return false }
    return time - rowsChangedAt < 0.5
  }
}

/// The scroll line of one `NSScrollView`. SwiftUI scroll views get it through `kitScrollLine(marks:)`; for any other,
/// such as the terminal's, lay it over the right edge, `width` wide, and call `attach(to:)`.
///
/// It works on layers and only when the scroll view reports a change, so it costs nothing at rest and no SwiftUI view
/// is evaluated while scrolling.
public final class KitScrollLineView: NSView {
  /// How near to the edge the pointer widens the line.
  public static let width: CGFloat = 13

  private static let margin: CGFloat = 2

  private weak var scrollView: NSScrollView?
  private weak var observedDocument: NSView?
  /// Set by the SwiftUI host, whose scroll view has to be looked up.
  fileprivate var findsScrollView = false
  fileprivate var staysAtTop = false { didSet { if !staysAtTop { topHold.reset() } } }
  private var topHold = KitTopHold()
  private var isLiveScrolling = false
  private var theme: KitTheme?
  private var marks: [KitScrollMark] = []
  private var geometry: KitScrollGeometry?
  private var grip: (pointer: CGFloat, geometry: KitScrollGeometry)?
  private var isHovered = false { didSet { if isHovered != oldValue { layoutLine(animated: true) } } }
  private let track = CALayer()
  private let handle = CALayer()
  private var markLayers: [CALayer] = []

  public init() {
    super.init(frame: .zero)
    wantsLayer = true
    layer?.addSublayer(track)
    layer?.addSublayer(handle)
    track.opacity = 0
    setAccessibilityElement(false)
    addTrackingArea(
      NSTrackingArea(
        rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

  public override var isFlipped: Bool { true }

  /// Hides the system scroller of `scrollView` and follows it.
  public func attach(to scrollView: NSScrollView) {
    scrollView.hasVerticalScroller = false
    guard scrollView !== self.scrollView else { return }
    let center = NotificationCenter.default
    center.removeObserver(self)
    self.scrollView = scrollView
    observedDocument = nil
    isLiveScrolling = false
    let clip = scrollView.contentView
    clip.postsBoundsChangedNotifications = true
    clip.postsFrameChangedNotifications = true
    for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
      center.addObserver(self, selector: #selector(scrollViewDidChange), name: name, object: clip)
    }
    center.addObserver(
      self, selector: #selector(liveScrollDidStart), name: NSScrollView.willStartLiveScrollNotification,
      object: scrollView)
    center.addObserver(
      self, selector: #selector(liveScrollDidEnd), name: NSScrollView.didEndLiveScrollNotification, object: scrollView)
    scrollViewDidChange()
  }

  public func update(theme: KitTheme, marks: [KitScrollMark]) {
    findScrollView()
    guard theme !== self.theme || marks != self.marks else { return }
    self.theme = theme
    self.marks = marks
    track.backgroundColor = NSColor(theme.selected).cgColor
    handle.backgroundColor = NSColor(theme.text3).cgColor
    for layer in markLayers { layer.removeFromSuperlayer() }
    markLayers = marks.map { mark in
      let layer = CALayer()
      layer.cornerRadius = 1
      layer.backgroundColor = NSColor(theme.color(for: mark.status)).cgColor
      self.layer?.addSublayer(layer)
      return layer
    }
    layoutLine(animated: false)
  }

  public override func layout() {
    super.layout()
    findScrollView()
    scrollViewDidChange()
  }

  public override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    // SwiftUI may add the scroll view after its overlay.
    if window != nil { needsLayout = true }
  }

  private func findScrollView() {
    guard findsScrollView, window != nil, scrollView?.window !== window else { return }
    let edge = convert(bounds, to: nil)
    var ancestor = superview
    while let view = ancestor {
      if let match = Self.scrollView(in: view, at: edge) { return attach(to: match) }
      ancestor = view.superview
    }
  }

  /// The scroll view whose right edge this view lies on, however SwiftUI nests it.
  private static func scrollView(in view: NSView, at edge: NSRect) -> NSScrollView? {
    if let scrollView = view as? NSScrollView {
      let frame = scrollView.convert(scrollView.bounds, to: nil)
      if abs(frame.maxX - edge.maxX) < 2, frame.minY <= edge.midY, frame.maxY >= edge.midY { return scrollView }
    }
    for child in view.subviews {
      if let match = scrollView(in: child, at: edge) { return match }
    }
    return nil
  }

  @objc private func liveScrollDidStart() { isLiveScrolling = true }

  @objc private func liveScrollDidEnd() { isLiveScrolling = false }

  /// The trackpad and the line announce their scrolling; a wheel with notches and the keys do not.
  private var isScrolledByHand: Bool {
    if isLiveScrolling || grip != nil { return true }
    guard let scrollView, let event = NSApp.currentEvent, event.window === window,
      ProcessInfo.processInfo.systemUptime - event.timestamp < 0.2
    else { return false }
    switch event.type {
    case .scrollWheel:
      return scrollView.bounds.contains(scrollView.convert(event.locationInWindow, from: nil))
    case .keyDown:
      return (window?.firstResponder as? NSView)?.isDescendant(of: scrollView) == true
    default:
      return false
    }
  }

  @objc private func scrollViewDidChange() {
    guard let scrollView, let document = scrollView.documentView else { return }
    if document !== observedDocument {
      let center = NotificationCenter.default
      if let observedDocument {
        center.removeObserver(self, name: NSView.frameDidChangeNotification, object: observedDocument)
      }
      center.addObserver(
        self, selector: #selector(scrollViewDidChange), name: NSView.frameDidChangeNotification, object: document)
      observedDocument = document
    }
    let clip = scrollView.contentView
    let insets = clip.contentInsets
    let visible = clip.bounds
    let fromTop = document.isFlipped ? visible.minY : document.frame.height - visible.maxY
    let new = KitScrollGeometry(
      content: document.frame.height + insets.top + insets.bottom, visible: visible.height,
      offset: fromTop + insets.top, track: bounds.height - 2 * Self.margin)
    guard new != geometry else { return }
    let old = geometry
    geometry = new
    if staysAtTop, let old,
      topHold.returnsToTop(
        from: old, to: new, at: ProcessInfo.processInfo.systemUptime, isByHand: isScrolledByHand)
    {
      move(to: 0)
    }
    layoutLine(animated: false)
  }

  private func layoutLine(animated: Bool) {
    let isScrollable = geometry?.isScrollable == true
    let isWide = isHovered || grip != nil
    let width: CGFloat = isWide ? 8 : 3
    CATransaction.begin()
    if animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      CATransaction.setAnimationDuration(0.12)
    } else {
      CATransaction.setDisableActions(true)
    }
    track.isHidden = !isScrollable
    handle.isHidden = !isScrollable
    for layer in markLayers { layer.isHidden = true }
    if let geometry, isScrollable {
      func place(_ layer: CALayer, top: CGFloat, height: CGFloat) {
        layer.frame = CGRect(x: bounds.maxX - 1 - width, y: Self.margin + top, width: width, height: height)
      }
      track.frame = CGRect(x: bounds.maxX - 10, y: Self.margin, width: 10, height: geometry.track)
      track.opacity = isWide ? 1 : 0
      place(handle, top: geometry.handleTop, height: geometry.handleHeight)
      handle.cornerRadius = isWide ? 2 : 1.5
      for (mark, layer) in zip(marks, markLayers) {
        guard let top = geometry.markTop(at: mark.position) else { continue }
        layer.isHidden = false
        place(layer, top: min(top, geometry.track - 3), height: 3)
      }
    }
    CATransaction.commit()
  }

  // MARK: - Pointer

  public override func hitTest(_ point: NSPoint) -> NSView? {
    geometry?.isScrollable == true && NSApp.currentEvent?.type != .rightMouseDown ? super.hitTest(point) : nil
  }

  public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  public override var mouseDownCanMoveWindow: Bool { false }

  public override func scrollWheel(with event: NSEvent) {
    wheelTarget(at: event.locationInWindow)?.scrollWheel(with: event)
  }

  /// The view that would get the wheel without the line; the terminal's has a handler of its own.
  func wheelTarget(at point: NSPoint) -> NSView? {
    guard let scrollView else { return nil }
    return scrollView.hitTest(scrollView.superview?.convert(point, from: nil) ?? point) ?? scrollView
  }

  public override func mouseEntered(with event: NSEvent) { isHovered = true }

  public override func mouseExited(with event: NSEvent) { isHovered = false }

  public override func mouseDown(with event: NSEvent) {
    guard let start = geometry, start.isScrollable else { return }
    let pointer = convert(event.locationInWindow, from: nil).y - Self.margin
    notify(NSScrollView.willStartLiveScrollNotification)
    if pointer < start.handleTop || pointer > start.handleTop + start.handleHeight {
      scroll(to: start.offset(centredAt: pointer))
    }
    grip = (pointer, geometry ?? start)
    layoutLine(animated: true)
  }

  public override func mouseDragged(with event: NSEvent) {
    guard let grip else { return }
    let pointer = convert(event.locationInWindow, from: nil).y - Self.margin
    scroll(to: grip.geometry.offset(draggedBy: pointer - grip.pointer))
  }

  public override func mouseUp(with event: NSEvent) {
    guard grip != nil else { return }
    grip = nil
    notify(NSScrollView.didEndLiveScrollNotification)
    layoutLine(animated: true)
  }

  private func scroll(to offset: CGFloat) {
    move(to: offset)
    notify(NSScrollView.didLiveScrollNotification)
  }

  private func move(to offset: CGFloat) {
    guard let scrollView, let document = scrollView.documentView else { return }
    let clip = scrollView.contentView
    let top = offset - clip.contentInsets.top
    let vertical = document.isFlipped ? top : document.frame.height - top - clip.bounds.height
    clip.scroll(to: NSPoint(x: clip.bounds.minX, y: vertical))
    scrollView.reflectScrolledClipView(clip)
  }

  /// What a system scroller announces while it is dragged; the terminal follows these.
  private func notify(_ name: Notification.Name) {
    NotificationCenter.default.post(name: name, object: scrollView)
  }
}
