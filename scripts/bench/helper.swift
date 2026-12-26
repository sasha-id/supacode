// The only bench process that needs macOS permissions: it posts keys to one pid and
// reads that app's windows through ScreenCaptureKit. It never captures another app's
// window and never posts to the system event stream, so no other app sees or receives anything.
import AppKit
import ScreenCaptureKit

struct Failure: Error, CustomStringConvertible {
  let description: String
  init(_ description: String) { self.description = description }
}

func machSeconds(_ ticks: UInt64) -> Double {
  var base = mach_timebase_info_data_t()
  mach_timebase_info(&base)
  return Double(ticks) * Double(base.numer) / Double(base.denom) / 1e9
}
func now() -> Double { machSeconds(mach_absolute_time()) }

struct Pixel: Equatable {
  let red: Bool, green: Bool, blue: Bool
  static let white = Pixel(red: true, green: true, blue: true)
  static let black = Pixel(red: false, green: false, blue: false)
  // Same order as `colours` in pane.c.
  static let identities = [
    Pixel(red: true, green: false, blue: false), Pixel(red: false, green: true, blue: false),
    Pixel(red: false, green: false, blue: true), Pixel(red: true, green: true, blue: false),
    Pixel(red: false, green: true, blue: true), Pixel(red: true, green: false, blue: true),
  ]
}

/// One downscaled window frame and the time WindowServer displayed it.
struct Frame {
  let time: Double
  let width: Int, height: Int, stride: Int
  let bytes: [UInt8]

  func pixel(_ x: Int, _ y: Int) -> Pixel? {
    guard x >= 0, y >= 0, x < width, y < height else { return nil }
    let at = y * stride + x * 4
    func high(_ value: UInt8) -> Bool? { value > 150 ? true : value < 100 ? false : nil }
    guard let blue = high(bytes[at]), let green = high(bytes[at + 1]), let red = high(bytes[at + 2]) else { return nil }
    return Pixel(red: red, green: green, blue: blue)
  }

  /// Bounding box of `colour`, ignoring rows and columns with only a few such
  /// pixels, like sidebar icons.
  func box(_ colour: Pixel) -> CGRect? {
    var columns = [Int](repeating: 0, count: width)
    var rows = [Int](repeating: 0, count: height)
    for y in 0..<height {
      for x in 0..<width where pixel(x, y) == colour {
        columns[x] += 1
        rows[y] += 1
      }
    }
    let xs = columns.indices.filter { columns[$0] >= 12 }
    let ys = rows.indices.filter { rows[$0] >= 24 }
    guard let left = xs.first, let right = xs.last, let top = ys.first, let bottom = ys.last else { return nil }
    return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
  }
}

final class Capture: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
  private let condition = NSCondition()
  private var frames: [Frame] = []
  private var stream: SCStream?
  private var failure: String?

  func start(pid: pid_t) async throws {
    let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
    guard
      let window = content.windows
        .filter({ $0.owningApplication?.processID == pid && $0.windowLayer == 0 && $0.frame.height > 200 })
        .max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height })
    else { throw Failure("no window for pid \(pid)") }
    // All windows of the app, not just this one: Ghostty makes a window per tab.
    guard let app = window.owningApplication, let display = content.displays.first(where: { $0.frame.intersects(window.frame) })
    else { throw Failure("no display for pid \(pid)") }
    let configuration = SCStreamConfiguration()
    configuration.sourceRect = window.frame.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
    configuration.width = Int(window.frame.width / 2)
    configuration.height = Int(window.frame.height / 2)
    configuration.pixelFormat = kCVPixelFormatType_32BGRA
    configuration.colorSpaceName = CGColorSpace.sRGB
    configuration.minimumFrameInterval = CMTime(value: 1, timescale: 120)
    configuration.queueDepth = 8
    configuration.showsCursor = false
    let stream = SCStream(
      filter: SCContentFilter(display: display, including: [app], exceptingWindows: []), configuration: configuration,
      delegate: self)
    try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: DispatchQueue(label: "capture"))
    try await stream.startCapture()
    self.stream = stream
  }

  /// What the bench window looked like when a scenario failed.
  static func picture(of pid: pid_t, to file: URL) async {
    guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true),
      let window = content.windows.filter({ $0.owningApplication?.processID == pid && $0.windowLayer == 0 })
        .max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height })
    else { return }
    let configuration = SCStreamConfiguration()
    configuration.width = Int(window.frame.width)
    configuration.height = Int(window.frame.height)
    guard let image = try? await SCScreenshotManager.captureImage(
      contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: configuration)
    else { return }
    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: file)
  }

  func stop() async { try? await stream?.stopCapture() }

  func stream(_ stream: SCStream, didStopWithError error: any Error) {
    condition.withLock { failure = "\(error)"; condition.broadcast() }
  }

  func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
    guard
      let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
        as? [[SCStreamFrameInfo: Any]])?.first,
      let raw = info[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
      let displayed = info[.displayTime] as? UInt64, let buffer = sample.imageBuffer
    else { return }
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
    let stride = CVPixelBufferGetBytesPerRow(buffer)
    let height = CVPixelBufferGetHeight(buffer)
    let frame = Frame(
      time: machSeconds(displayed), width: CVPixelBufferGetWidth(buffer), height: height, stride: stride,
      bytes: [UInt8](UnsafeRawBufferPointer(start: base, count: stride * height)))
    condition.withLock {
      frames.append(frame)
      if frames.count > 40 { frames.removeFirst(frames.count - 40) }
      condition.broadcast()
    }
  }

  func isFirst(_ frame: Frame) -> Bool { condition.withLock { frames.first?.time == frame.time } }

  var latest: Frame? { condition.withLock { frames.last } }

  /// The first frame displayed at or after `start` that satisfies `match`.
  func first(after start: Double, timeout: Double = 3, where match: (Frame) -> Bool) throws -> Frame? {
    let deadline = Date(timeIntervalSinceNow: timeout)
    var seen = start
    condition.lock()
    defer { condition.unlock() }
    while true {
      if let failure { throw Failure("capture stopped: \(failure)") }
      for frame in frames where frame.time >= seen {
        if match(frame) { return frame }
        seen = frame.time.nextUp
      }
      if !condition.wait(until: deadline) { return nil }
    }
  }
}

struct Key {
  let code: CGKeyCode
  var flags: CGEventFlags = []
  static let flip = Key(code: 7)  // x
  static let digits: [CGKeyCode] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
}

@MainActor
final class Bench {
  let pid: pid_t
  let state: URL
  let capture = Capture()
  var samples: [String: [Double]] = [:]
  var misses: [String: Int] = [:]
  /// Name, key time and frame time of each sample, to line up with the app's signposts.
  var timeline: [[Any]] = []

  init(pid: pid_t, state: URL) {
    self.pid = pid
    self.state = state
  }

  /// Asked of the window server each time: NSWorkspace only updates while the main
  /// run loop turns, and a scenario blocks it.
  static func frontmostPID() -> pid_t? {
    var value: CFTypeRef?
    let system = AXUIElementCreateSystemWide()
    guard AXUIElementCopyAttributeValue(system, kAXFocusedApplicationAttribute as CFString, &value) == .success,
      let value
    else { return nil }
    var pid: pid_t = 0
    AXUIElementGetPid(value as! AXUIElement, &pid)
    return pid
  }

  @discardableResult
  func press(_ key: Key) throws -> Double {
    // Losing focus means a person is using the Mac; stop rather than fight them.
    guard Self.frontmostPID() == pid else {
      throw Failure("the bench app is no longer frontmost (now \(Self.frontmostPID() ?? -1)); run stopped")
    }
    let source = CGEventSource(stateID: .privateState)
    guard let down = CGEvent(keyboardEventSource: source, virtualKey: key.code, keyDown: true),
      let release = CGEvent(keyboardEventSource: source, virtualKey: key.code, keyDown: false)
    else { throw Failure("cannot create key events") }
    down.flags = key.flags
    release.flags = key.flags
    let time = now()
    down.timestamp = mach_absolute_time()
    down.postToPid(pid)
    release.postToPid(pid)
    return time
  }

  func record(_ name: String, from start: Double, timeout: Double = 3, _ match: (Frame) -> Bool) throws {
    if let frame = try capture.first(after: start, timeout: timeout, where: match) {
      samples[name, default: []].append((frame.time - start) * 1000)
      timeline.append([name, start, frame.time])
    } else {
      misses[name, default: 0] += 1
    }
  }

  /// Random gaps keep the presses from locking onto the display's refresh phase.
  func pause(_ range: ClosedRange<Double> = 0.12...0.25) { Thread.sleep(forTimeInterval: .random(in: range)) }

  // MARK: Panes.

  struct Pane { let number: Int; let colour: Pixel; let isNoise: Bool; let directory: String }

  func pane(_ number: Int) -> Pane? {
    guard let text = try? String(contentsOf: state.appending(path: "pane-\(number)"), encoding: .utf8) else { return nil }
    let parts = text.split(separator: " ", maxSplits: 2)
    guard parts.count == 3, let colour = Int(parts[0]) else { return nil }
    return Pane(
      number: number, colour: Pixel.identities[colour], isNoise: parts[1] == "noise",
      directory: parts[2].trimmingCharacters(in: .newlines))
  }

  var paneCount: Int { (0...).first { pane($0) == nil } ?? 0 }

  func setRole(noise: Bool) throws {
    try (noise ? "noise" : "solid").write(to: state.appending(path: "role"), atomically: true, encoding: .utf8)
  }

  func waitForPane(_ number: Int) throws -> Pane {
    let deadline = now() + 10
    while now() < deadline {
      if let pane = pane(number) { return pane }
      Thread.sleep(forTimeInterval: 0.02)
    }
    throw Failure("pane \(number) never started")
  }

  func grid(of number: Int) -> (columns: Int, rows: Int)? {
    let text = try? String(contentsOf: state.appending(path: "size-\(number)"), encoding: .utf8)
    let parts = text?.split(separator: " ").compactMap { Int($0) } ?? []
    return parts.count == 2 ? (parts[0], parts[1]) : nil
  }

  /// Resizes the window until its first pane has the same grid in both apps.
  func fitGrid(columns: Int = 120, rows: Int = 36) throws {
    var value: CFTypeRef?
    AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXWindowsAttribute as CFString, &value)
    guard let window = (value as? [AXUIElement])?.first else { throw Failure("no window to resize") }
    var sizeValue: CFTypeRef?
    AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue)
    var size = CGSize.zero
    guard let sizeValue, AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) else { throw Failure("no window size") }
    for _ in 0..<12 {
      guard let grid = grid(of: 0) else { throw Failure("the pane never reported its size") }
      if grid.columns == columns, grid.rows == rows { return }
      size.width += CGFloat(columns - grid.columns) * 8
      size.height += CGFloat(rows - grid.rows) * 15
      AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &size)!)
      Thread.sleep(forTimeInterval: 0.6)
    }
    throw Failure("cannot reach a \(columns)x\(rows) grid, at \(grid(of: 0).map { "\($0)" } ?? "?")")
  }

  /// Where a visible pane's identity band is, once it has settled.
  func locate(_ colour: Pixel) throws -> CGRect {
    let deadline = now() + 5
    var last: CGRect?
    while now() < deadline {
      Thread.sleep(forTimeInterval: 0.25)
      let box = capture.latest?.box(colour)
      if let box, box == last { return box }
      last = box
    }
    throw Failure("cannot find pane colour \(colour) in the window")
  }

  func shows(_ colour: Pixel, at box: CGRect) -> (Frame) -> Bool {
    { $0.pixel(Int(box.midX), Int(box.midY)) == colour }
  }

  // MARK: Scenarios.

  func typing(_ name: String, count: Int) throws {
    let target = try waitForPane(paneCount - 1)
    let box = try locate(target.colour)
    let flipBand = box.offsetBy(dx: 0, dy: -box.height)
    var white = false
    for _ in 0..<count {
      white.toggle()
      let start = try press(.flip)
      try record(name, from: start, shows(white ? .white : .black, at: flipBand))
      pause()
    }
  }

  func open(_ key: Key, noise: Bool = false) throws -> Pane {
    try setRole(noise: noise)
    let number = paneCount
    try press(key)
    let pane = try waitForPane(number)
    Thread.sleep(forTimeInterval: 0.7)
    return pane
  }

  static let newTab = Key(code: 17, flags: .maskCommand)
  static let splitRight = Key(code: 2, flags: .maskCommand)
  static let splitDown = Key(code: 2, flags: [.maskCommand, .maskShift])
  static let close = Key(code: 13, flags: .maskCommand)
  static func arrow(_ code: CGKeyCode, _ flags: CGEventFlags) -> Key {
    Key(code: code, flags: flags.union([.maskNumericPad, .maskSecondaryFn]))
  }

  func busyTyping(count: Int) throws {
    _ = try open(Self.splitRight, noise: true)
    _ = try open(Self.splitDown, noise: true)
    _ = try open(Self.splitDown, noise: true)
    _ = try open(Self.splitRight)
    try typing("key to frame, 3 panes printing", count: count)
  }

  func tabs(count: Int) throws {
    var tabs = [try waitForPane(0)]
    let box = try locate(tabs[0].colour)
    for _ in 0..<3 { tabs.append(try open(Self.newTab)) }
    for index in 0..<count {
      let target = index % tabs.count
      let start = try press(Key(code: Key.digits[target], flags: .maskCommand))
      try record("tab switch, warm", from: start, shows(tabs[target].colour, at: box))
      pause()
    }
    try press(Key(code: Key.digits[3], flags: .maskCommand))
  }

  func paneFocus(count: Int) throws {
    let left = try waitForPane(0)
    let right = try open(Self.splitRight)
    let bands = try [left, right].map {
      let box = try locate($0.colour)
      return box.offsetBy(dx: 0, dy: -2 * box.height)
    }
    for index in 0..<count {
      let target = index % 2
      let start = try press(Self.arrow(target == 0 ? 123 : 124, [.maskCommand, .maskAlternate]))
      try record("pane focus change", from: start, shows(.white, at: bands[target]))
      pause()
    }
  }

  func splits(count: Int) throws {
    let base = try waitForPane(0)
    let box = try locate(base.colour)
    let right = CGRect(x: box.minX + box.width * 0.75, y: box.midY, width: 1, height: 1)
    for _ in 0..<count {
      try setRole(noise: false)
      let number = paneCount
      let start = try press(Self.splitRight)
      let isBase = shows(base.colour, at: right)
      try record("split, layout changed", from: start) { !isBase($0) }
      let pane = try waitForPane(number)
      // Same colour as the base would make "usable" true too early; skip that one.
      if pane.colour != base.colour { try record("split, new pane usable", from: start, shows(pane.colour, at: right)) }
      pause(0.5...0.8)
      if pane.colour != base.colour {
        try record("close pane", from: try press(Self.close), isBase)
      } else {
        try press(Self.close)
      }
      pause(0.5...0.8)
    }
  }

  func newTabs(count: Int) throws {
    let base = try waitForPane(0)
    let box = try locate(base.colour)
    for _ in 0..<count {
      try setRole(noise: false)
      let number = paneCount
      let start = try press(Self.newTab)
      let pane = try waitForPane(number)
      if pane.colour != base.colour { try record("new tab usable", from: start, shows(pane.colour, at: box)) }
      pause(0.5...0.8)
      let closed = try press(Self.close)
      if pane.colour != base.colour { try record("close tab", from: closed, shows(base.colour, at: box)) }
      pause(0.5...0.8)
    }
  }

  /// Command alone: nothing in the terminal changes, so the caller measures CPU.
  func commandPresses(count: Int) throws {
    for _ in 0..<count {
      for flags in [CGEventFlags.maskCommand, []] {
        guard Self.frontmostPID() == pid else { throw Failure("the bench app is no longer frontmost; run stopped") }
        guard let event = CGEvent(keyboardEventSource: CGEventSource(stateID: .privateState), virtualKey: 55, keyDown: flags != [])
        else { throw Failure("cannot create key events") }
        event.type = .flagsChanged
        event.flags = flags
        event.postToPid(pid)
        Thread.sleep(forTimeInterval: 0.3)
      }
    }
  }

  func selectWorktree(_ index: Int) -> Key { Key(code: Key.digits[index], flags: .maskControl) }

  /// Visits every worktree once so each has a live terminal, and learns its colour.
  func visitWorktrees(_ count: Int) throws -> [Pane] {
    try (0..<count).map { index in
      try setRole(noise: false)
      let number = paneCount
      try press(index < 9 ? selectWorktree(index) : Self.arrow(125, [.maskCommand, .maskControl]))
      // An unvisited worktree opens empty.
      Thread.sleep(forTimeInterval: 0.7)
      try press(Self.newTab)
      let pane = try waitForPane(number)
      Thread.sleep(forTimeInterval: 0.5)
      return pane
    }
  }

  func worktrees(count: Int, visits: Int) throws {
    let panes = try visitWorktrees(count)
    let box = try locate(panes[count - 1].colour)
    var previous = count - 1
    for _ in 0..<visits {
      // Two worktrees can share a colour; only a switch between different ones is visible.
      guard let target = panes.indices.filter({ panes[$0].colour != panes[previous].colour }).randomElement() else { return }
      let start = try press(selectWorktree(target))
      try record("worktree switch, warm", from: start, shows(panes[target].colour, at: box))
      previous = target
      pause()
    }
    // The cold pass of the next launch needs to know what each worktree looks like.
    try JSONEncoder().encode(panes.map(\.number)).write(to: state.appending(path: "worktrees.json"))
  }

  /// After a relaunch: the first visit builds the terminal and reattaches its session.
  func coldWorktrees() throws {
    let numbers = try JSONDecoder().decode([Int].self, from: Data(contentsOf: state.appending(path: "worktrees.json")))
    let panes = try numbers.map { try waitForPane($0) }
    try press(selectWorktree(0))
    let box = try locate(panes[0].colour)
    for target in 1..<panes.count where panes[target].colour != panes[target - 1].colour {
      let start = try press(selectWorktree(target))
      try record("worktree switch, cold", from: start, shows(panes[target].colour, at: box))
      pause(0.6...0.9)
    }
  }

  /// After a relaunch with four tabs, of which the fourth was selected.
  func coldTabs() throws {
    let tabs = try (0..<4).map { try waitForPane($0) }
    let box = try locate(tabs[3].colour)
    for target in 0..<3 {
      let start = try press(Key(code: Key.digits[target], flags: .maskCommand))
      try record("tab switch, cold", from: start, shows(tabs[target].colour, at: box))
      pause(0.6...0.9)
    }
    // Leave the fourth selected again for the next relaunch.
    try press(Key(code: Key.digits[3], flags: .maskCommand))
  }

  /// Started before the app, so that nothing but the capture's own start-up can delay
  /// the first frame. `file` receives the pid and the launch time.
  static func awaitLaunch(_ file: String) async throws -> (pid: pid_t, start: Double) {
    try "ready".write(toFile: file + ".ready", atomically: true, encoding: .utf8)
    for _ in 0..<2000 {
      let parts = (try? String(contentsOfFile: file, encoding: .utf8))?.split(separator: " ") ?? []
      if parts.count == 2, let pid = pid_t(parts[0]), let start = Double(parts[1]),
        NSRunningApplication(processIdentifier: pid)?.bundleIdentifier?.hasSuffix(".bench") == true
      {
        return (pid, start)
      }
      try await Task.sleep(for: .milliseconds(10))
    }
    throw Failure("the app never launched")
  }

  func startCaptureAtLaunch() async throws {
    let deadline = now() + 15
    while true {
      do { return try await capture.start(pid: pid) } catch where now() < deadline {
        try await Task.sleep(for: .milliseconds(20))
      }
    }
  }

  func launched(at start: Double, pane number: Int) throws {
    let pane = try waitForPane(number)
    // Capture starts after the window exists, so a frame can already be on screen.
    guard let frame = try capture.first(after: 0, timeout: 10, where: { $0.box(pane.colour) != nil }) else {
      misses["launch to usable terminal", default: 0] += 1
      return
    }
    if capture.isFirst(frame) { misses["launch: already usable in the first captured frame, so at most", default: 0] += 1 }
    samples["launch to usable terminal"] = [(frame.time - start) * 1000]
  }
}

@main
@MainActor
struct Helper {
  static func screen(for pid: pid_t) -> String {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    guard
      let bounds = windows.first(where: { $0[kCGWindowOwnerPID as String] as? pid_t == pid && $0[kCGWindowLayer as String] as? Int == 0 })?[
        kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds)
    else { return "unknown" }
    var display = CGDirectDisplayID()
    var matches: UInt32 = 0
    CGGetDisplaysWithPoint(CGPoint(x: frame.midX, y: frame.midY), 1, &display, &matches)
    let screen = NSScreen.screens.first {
      $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID == display
    }
    return "\(screen?.localizedName ?? "unknown") \(screen?.maximumFramesPerSecond ?? 0) Hz, window \(Int(frame.width))x\(Int(frame.height))"
  }

  /// Moves the bench window to the chosen display and gives both apps the same size.
  static func place(pid: pid_t, builtIn: Bool) throws {
    guard
      let screen = NSScreen.screens.first(where: {
        let id = $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
        return (CGDisplayIsBuiltin(id) != 0) == builtIn
      }), let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    else { throw Failure("the requested display is not connected") }
    var value: CFTypeRef?
    AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXWindowsAttribute as CFString, &value)
    for _ in 0..<40 where (value as? [AXUIElement])?.isEmpty != false {
      Thread.sleep(forTimeInterval: 0.25)
      AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXWindowsAttribute as CFString, &value)
    }
    guard let window = (value as? [AXUIElement])?.first else { throw Failure("no window to place") }
    let bounds = CGDisplayBounds(id)
    // About a 120x36 grid. Under the pointer, because with focus-follows-mouse any
    // window next to it would take the keyboard back.
    var size = CGSize(width: 1260, height: 650)
    guard let pointer = CGEvent(source: nil)?.location, bounds.contains(pointer) else {
      throw Failure("move the pointer to the display under test")
    }
    var origin = CGPoint(
      x: min(max(pointer.x - size.width / 2, bounds.minX + 40), bounds.maxX - size.width - 40),
      y: min(max(pointer.y - size.height / 2, bounds.minY + 40), bounds.maxY - size.height - 40))
    AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &origin)!)
    AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &size)!)
    Thread.sleep(forTimeInterval: 0.5)
  }

  static func main() async {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let arguments = CommandLine.arguments
    func value(_ name: String) -> String? {
      arguments.firstIndex(of: "--\(name)").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
    }
    guard let output = value("out") else {
      // Opened by hand: ask for both permissions, then leave.
      CGRequestScreenCaptureAccess()
      CGRequestPostEventAccess()
      AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
      return
    }
    var result: [String: Any] = [:]
    do {
      let granted = [
        "screenRecording": CGPreflightScreenCaptureAccess(), "accessibility": AXIsProcessTrusted(),
        "postEvents": CGPreflightPostEventAccess(),
      ]
      result["permissions"] = granted
      if value("scenario") != "permissions" {
        guard granted.values.allSatisfy({ $0 }) else { throw Failure("missing permissions: \(granted)") }
        var launch: (pid: pid_t, start: Double)?
        if let file = value("launchfile") { launch = try await Bench.awaitLaunch(file) }
        guard let pid = launch?.pid ?? value("pid").flatMap(pid_t.init), let state = value("state"), let scenario = value("scenario"),
          let app = NSRunningApplication(processIdentifier: pid),
          app.bundleIdentifier?.hasSuffix(".bench") == true
        else { throw Failure("--pid must be a running bench app") }
        let count = value("count").flatMap(Int.init) ?? 100
        let bench = Bench(pid: pid, state: URL(filePath: state))
        // `activate()` is only a request on current macOS; Accessibility can insist.
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        if scenario != "launch" {
          try await Task.sleep(for: .seconds(1))
          try place(pid: pid, builtIn: value("display") == "builtin")
          // A tiling window manager may move focus once more while it lays out the new window.
          for _ in 0..<10 where Bench.frontmostPID() != pid {
            AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            try await Task.sleep(for: .milliseconds(300))
          }
        }
        // Supacode opens without a terminal until a worktree is selected.
        if value("kind") == "supacode", bench.paneCount == 0, !["worktrees", "visit"].contains(scenario) {
          _ = try bench.visitWorktrees(1)
        }
        if ["typing", "busy", "tabs", "focus", "splits", "newtabs"].contains(scenario) { try bench.fitGrid() }
        // Capture fixes its size at the start, so the window must be final by now.
        if launch == nil { try await bench.capture.start(pid: pid) } else { try await bench.startCaptureAtLaunch() }
        result["display"] = screen(for: pid)
        do {
          switch scenario {
          case "typing": try bench.typing("key to frame, idle", count: count)
          case "busy": try bench.busyTyping(count: count)
          case "tabs": try bench.tabs(count: count)
          case "focus": try bench.paneFocus(count: count)
          case "splits": try bench.splits(count: count)
          case "newtabs": try bench.newTabs(count: count)
          case "worktrees": try bench.worktrees(count: 8, visits: count)
          case "cold": try bench.coldWorktrees()
          case "visit": _ = try bench.visitWorktrees(count)
          case "command": try bench.commandPresses(count: count)
          case "coldtabs": try bench.coldTabs()
          case "launch":
            try bench.launched(at: launch?.start ?? 0, pane: value("pane").flatMap(Int.init) ?? 0)
          default: throw Failure("unknown scenario \(scenario)")
          }
        } catch { result["error"] = "\(error)" }
        await bench.capture.stop()
        result["samples"] = bench.samples
        result["misses"] = bench.misses
        result["timeline"] = bench.timeline
      }
    } catch { result["error"] = "\(error)" }
    if result["error"] != nil, let pid = value("pid").flatMap(pid_t.init) {
      await Capture.picture(of: pid, to: URL(filePath: output).deletingLastPathComponent().appending(path: "failure.png"))
    }
    let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
    try? data?.write(to: URL(filePath: output))
  }
}
