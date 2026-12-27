import AppKit
import Carbon.HIToolbox
import Darwin
import DependenciesTestSupport
import Foundation
import GhosttyKit
import IOSurface
import Sharing
import SupacodeSettingsShared
import Synchronization
import Testing

@testable import supacode

@MainActor
struct GhosttySurfaceViewTests {
  @Test(.dependencies, .enabled(if: TerminalPerformance.enabled))
  func profileShaderFocusPolicy() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "shader-profile-\(UUID())")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let shader = directory.appending(path: "pulse.glsl")
    try """
    void mainImage(out vec4 fragColor, in vec2 fragCoord) {
      vec2 uv = fragCoord / iResolution.xy;
      fragColor = texture2D(iChannel0, uv);
      fragColor.rgb += vec3(0.02 * sin(iTime));
    }
    """.write(to: shader, atomically: true, encoding: .utf8)
    let configURL = directory.appending(path: "config")
    let runtime = GhosttyRuntime(
      configResolutionPlan: .init(loadUserDefaultFiles: false, loadSupacodeUserConfig: false))
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
      styleMask: .borderless, backing: .buffered, defer: false)
    let geometry = try #require(
      ContentGeometry.candidate(
        pointSize: CGSize(width: 800, height: 600), scale: window.backingScaleFactor))
    let view = GhosttySurfaceView(
      id: UUID(), runtime: runtime, workingDirectory: nil,
      command: "/bin/cat", disableShellIntegration: true,
      initialGeometry: geometry, context: GHOSTTY_SURFACE_CONTEXT_WINDOW)
    defer {
      window.orderOut(nil)
      window.contentView = nil
      view.closeSurface()
    }
    let surface = try #require(view.surface, "Native profiling requires an active display.")
    window.contentView = view.hostedView()
    window.orderFront(nil)
    window.contentView?.layoutSubtreeIfNeeded()
    let layer = try #require(view.layer)
    let frames = Mutex<[Double]>([])
    let observation = layer.observe(\.contents) { _, _ in
      frames.withLock { $0.append(ProcessInfo.processInfo.systemUptime) }
    }
    defer { observation.invalidate() }
    view.setOcclusion(true)
    for mode in ["false", "true", "always"] {
      try """
      custom-shader = \(shader.path())
      custom-shader-animation = \(mode)
      cursor-style-blink = false
      window-vsync = true
      """.write(to: configURL, atomically: true, encoding: .utf8)
      let config = try #require(ghostty_config_new())
      defer { ghostty_config_free(config) }
      configURL.path().withCString { ghostty_config_load_file(config, $0) }
      ghostty_config_finalize(config)
      #expect(ghostty_config_diagnostics_count(config) == 0)
      ghostty_surface_update_config(surface, config)
      for focused in [true, false] {
        view.focusDidChange(focused)
        await Self.settleNativeCleanup()
        let before = frames.withLock { $0.count }
        let sampleStarted = ProcessInfo.processInfo.systemUptime
        await withCheckedContinuation { continuation in
          DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(2)) { continuation.resume() }
        }
        let samples = frames.withLock { Array($0.dropFirst(before)) }
        let applied = samples.count
        let animates = mode == "always" || (mode == "true" && focused)
        SupaLogger("TerminalPerformance").info(
          "Shader policy: mode=\(mode) focused=\(focused) applied_frames=\(applied)")
        if animates {
          #expect(applied > 10, "The custom shader must animate under its enabled policy.")
        } else {
          SupaLogger("TerminalPerformance").info(
            "Disabled shader frame offsets: \(samples.map { $0 - sampleStarted })")
          // Ghostty's focused cursor timer still rebuilds cells every 600 ms,
          // even with cursor blinking disabled. Allow those, not display-rate animation.
          #expect(applied <= (focused ? 5 : 2), "Disabled shaders must not animate at display cadence.")
        }
      }
    }
  }

  /// Isolated continuous-output workload; measures layer application, not PTY bytes.
  @Test(.dependencies, .enabled(if: TerminalPerformance.enabled))
  func profileBackgroundOutput() async throws {
    let runtime = GhosttyRuntime(
      configResolutionPlan: .init(loadUserDefaultFiles: false, loadSupacodeUserConfig: false))
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
      styleMask: .borderless, backing: .buffered, defer: false)
    let geometry = try #require(
      ContentGeometry.candidate(
        pointSize: CGSize(width: 800, height: 600), scale: window.backingScaleFactor))
    let view = GhosttySurfaceView(
      id: UUID(), runtime: runtime, workingDirectory: nil,
      command: "/usr/bin/yes performance", disableShellIntegration: true,
      initialGeometry: geometry, context: GHOSTTY_SURFACE_CONTEXT_WINDOW)
    defer {
      window.orderOut(nil)
      window.contentView = nil
      view.closeSurface()
    }
    _ = try #require(view.surface, "Native profiling requires an active display.")
    let hosted = view.hostedView()
    window.contentView = hosted
    window.orderFront(nil)
    hosted.layoutSubtreeIfNeeded()
    let layer = try #require(view.layer)
    let frames = Mutex(0)
    let observation = layer.observe(\.contents) { _, _ in frames.withLock { $0 += 1 } }
    defer { observation.invalidate() }
    var initiallyApplied = 0
    var initialSeconds = 0.0
    view.focusDidChange(true)
    for (phase, visible) in [("visible", true), ("hidden", false), ("revealed", true)] {
      if !visible { view.focusDidChange(false) }
      hosted.isHidden = !visible
      view.setOcclusion(visible)
      if visible { view.preparePresentation() }
      await Self.settleNativeCleanup()
      let before = frames.withLock { $0 }
      let footprintBefore = Self.physicalFootprint()
      let started = ProcessInfo.processInfo.systemUptime
      await withCheckedContinuation { continuation in
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(2)) { continuation.resume() }
      }
      let elapsed = ProcessInfo.processInfo.systemUptime - started
      let applied = frames.withLock { $0 } - before
      SupaLogger("TerminalPerformance").info(
        """
        Background output: phase=\(phase) seconds=\(elapsed) applied_frames=\(applied) \
        footprint_before=\(Self.formatBytes(footprintBefore)) \
        footprint_after=\(Self.formatBytes(Self.physicalFootprint()))
        """)
      if visible {
        #expect(applied > 0, "Continuous output must render while visible and resume after reveal.")
        #expect(view.layer?.contents is IOSurface)
        if phase == "visible" {
          initiallyApplied = applied
          initialSeconds = elapsed
        } else {
          // Allow refresh-rate variation, but not an order-of-magnitude jump
          // into unpaced drawing after an unfocused surface is revealed.
          #expect(Double(applied) / elapsed <= Double(initiallyApplied) / initialSeconds * 3)
        }
      } else {
        #expect(applied == 0, "Hidden output must not keep applying rendered frames after settling.")
      }
    }
  }

  /// Measures native retained-frame reveal only, not SwiftUI selection or scan-out.
  @Test(.dependencies, .serialized, .enabled(if: TerminalPerformance.enabled), arguments: [1, 4], [false, true])
  func profileRetainedReveal(paneCount: Int, translucent: Bool) async throws {
    @Shared(.settingsFile) var settings
    $settings.withLock { $0.global.terminalTranslucencyEnabled = translucent }
    let runtime = GhosttyRuntime(
      configResolutionPlan: .init(loadUserDefaultFiles: false, loadSupacodeUserConfig: false))
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
      styleMask: .borderless, backing: .buffered, defer: false)
    let container = NSView(frame: window.contentLayoutRect)
    window.contentView = container
    var views: [GhosttySurfaceView] = []
    defer {
      window.orderOut(nil)
      window.contentView = nil
      for view in views { view.closeSurface() }
    }
    let columns = paneCount == 1 ? 1 : 2
    let size = CGSize(width: 800 / columns, height: 600 / columns)
    let geometry = try #require(
      ContentGeometry.candidate(pointSize: size, scale: window.backingScaleFactor))
    for index in 0..<paneCount {
      let view = GhosttySurfaceView(
        id: UUID(), runtime: runtime, workingDirectory: nil,
        command: "/bin/cat", disableShellIntegration: true,
        initialGeometry: geometry, context: GHOSTTY_SURFACE_CONTEXT_WINDOW)
      views.append(view)
      _ = try #require(view.surface, "Native profiling requires an active display.")
      let hosted = view.hostedView()
      hosted.frame = NSRect(
        x: CGFloat(index % columns) * size.width, y: CGFloat(index / columns) * size.height,
        width: size.width, height: size.height)
      container.addSubview(hosted)
    }
    window.orderFront(nil)
    container.layoutSubtreeIfNeeded()
    for view in views {
      view.preparePresentation()
      let surface = try #require(view.surface)
      await withCheckedContinuation { continuation in
        guard view.presentation.isCovered else {
          continuation.resume()
          return
        }
        let updateCover = view.presentation.onChange
        view.presentation.onChange = {
          updateCover?()
          guard !view.presentation.isCovered else { return }
          view.presentation.onChange = updateCover
          continuation.resume()
        }
        ghostty_surface_draw(surface)
      }
    }
    for iteration in 0..<100 {
      container.isHidden = true
      let started = ProcessInfo.processInfo.systemUptime
      container.isHidden = false
      for view in views { view.preparePresentation() }
      let elapsed = (ProcessInfo.processInfo.systemUptime - started) * 1_000
      for view in views {
        let frame = try #require(view.layer?.contents as? IOSurface)
        let backingSize = view.convertToBacking(view.bounds.size)
        #expect(frame.width == Int(floor(backingSize.width)))
        #expect(frame.height == Int(floor(backingSize.height)))
        #expect(!view.presentation.isCovered)
      }
      SupaLogger("TerminalPerformance").info(
        "Retained reveal: panes=\(paneCount) translucent=\(translucent) iteration=\(iteration) reveal_ms=\(elapsed)")
      await Task.yield()
    }
    for view in views {
      view.focusDidChange(true)
      view.focusDidChange(false)
      view.setOcclusion(true)
    }
    await Self.settleNativeCleanup()
    let cpuBefore = try #require(Self.cpuSeconds())
    let idleStarted = ProcessInfo.processInfo.systemUptime
    await withCheckedContinuation { continuation in
      DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(3)) { continuation.resume() }
    }
    let idleSeconds = ProcessInfo.processInfo.systemUptime - idleStarted
    let cpuAfter = try #require(Self.cpuSeconds())
    SupaLogger("TerminalPerformance").info(
      """
      Idle split: panes=\(paneCount) translucent=\(translucent) seconds=\(idleSeconds) \
      process_cpu_percent=\((cpuAfter - cpuBefore) / idleSeconds * 100) \
      footprint_bytes=\(Self.formatBytes(Self.physicalFootprint()))
      """)
  }

  /// Opt-in native construction workload. Disposable windows never take
  /// keyboard focus; this measures native creation, not zmx replay completion.
  @Test(.serialized, .enabled(if: TerminalPerformance.enabled), arguments: [1, 4], [false, true])
  func profileColdConstruction(paneCount: Int, keepResident: Bool) async throws {
    try await runColdConstruction(paneCount: paneCount, keepResident: keepResident, iterations: 5)
  }

  @Test(.enabled(if: TerminalPerformance.enabled))
  func profileLifecycleSoak() async throws {
    try await runColdConstruction(paneCount: 4, keepResident: false, iterations: 120, settleBetween: true)
  }

  private func runColdConstruction(
    paneCount: Int, keepResident: Bool, iterations: Int, settleBetween: Bool = false
  ) async throws {
    let runtime = GhosttyRuntime()
    let logger = SupaLogger("TerminalPerformance")
    await Self.settleNativeCleanup()
    let initialFootprint = Self.physicalFootprint()
    var retained: [GhosttySurfaceView] = []
    defer { for view in retained { view.closeSurface() } }
    for iteration in 0..<iterations {
      if settleBetween {
        await withCheckedContinuation { continuation in
          DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(1)) { continuation.resume() }
        }
      }
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
        styleMask: .borderless, backing: .buffered, defer: false)
      let container = NSView(frame: window.contentLayoutRect)
      window.contentView = container
      var views: [GhosttySurfaceView] = []
      defer {
        window.orderOut(nil)
        window.contentView = nil
        if keepResident {
          retained.append(contentsOf: views)
        } else {
          for view in views { view.closeSurface() }
        }
      }
      let columns = paneCount == 1 ? 1 : 2
      let size = CGSize(width: 800 / columns, height: 600 / columns)
      let geometry = try #require(
        ContentGeometry.candidate(pointSize: size, scale: window.backingScaleFactor))
      let footprintBefore = Self.physicalFootprint()
      let started = ProcessInfo.processInfo.systemUptime
      for index in 0..<paneCount {
        let view = GhosttySurfaceView(
          id: UUID(), runtime: runtime, workingDirectory: nil,
          command: "/bin/cat", disableShellIntegration: true,
          initialGeometry: geometry, context: GHOSTTY_SURFACE_CONTEXT_WINDOW)
        views.append(view)
        _ = try #require(
          view.surface, "Native profiling requires an active display and a valid surface.")
        let hosted = view.hostedView()
        hosted.frame = NSRect(
          x: CGFloat(index % columns) * size.width, y: CGFloat(index / columns) * size.height,
          width: size.width, height: size.height)
        container.addSubview(hosted)
      }
      let constructionMilliseconds = (ProcessInfo.processInfo.systemUptime - started) * 1_000
      window.orderFront(nil)
      container.layoutSubtreeIfNeeded()
      for view in views { view.preparePresentation() }
      for view in views {
        let surface = try #require(view.surface)
        await withCheckedContinuation { continuation in
          guard view.presentation.isCovered else {
            continuation.resume()
            return
          }
          let updateCover = view.presentation.onChange
          view.presentation.onChange = {
            updateCover?()
            guard !view.presentation.isCovered else { return }
            view.presentation.onChange = updateCover
            continuation.resume()
          }
          ghostty_surface_draw(surface)
        }
      }
      let readyMilliseconds = (ProcessInfo.processInfo.systemUptime - started) * 1_000
      var displayedTargetBytes = 0
      for view in views {
        let surface = try #require(view.layer?.contents as? IOSurface)
        displayedTargetBytes += surface.allocationSize
      }
      logger.info(
        """
        Cold construction: panes=\(paneCount) retained=\(keepResident) iteration=\(iteration) \
        construction_ms=\(constructionMilliseconds) first_frame_ms=\(readyMilliseconds) \
        displayed_target_bytes=\(displayedTargetBytes) footprint_before=\(Self.formatBytes(footprintBefore)) \
        footprint_after=\(Self.formatBytes(Self.physicalFootprint()))
        """
      )
    }
    await Self.settleNativeCleanup()
    logger.info(
      """
      Cold retained footprint: panes=\(paneCount) retained=\(keepResident) live_renderers=\(retained.count) \
      initial_bytes=\(Self.formatBytes(initialFootprint)) settled_bytes=\(Self.formatBytes(Self.physicalFootprint()))
      """
    )
  }

  private static func settleNativeCleanup() async {
    // This opt-in workload uses a fixed real-time settling interval, not a CI
    // timing assertion. Allow compositor/autorelease cleanup before sampling.
    await withCheckedContinuation { continuation in
      DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(200)) { continuation.resume() }
    }
  }

  private static func formatBytes(_ bytes: UInt64?) -> String {
    bytes.map(String.init) ?? "unavailable"
  }

  private static func physicalFootprint() -> UInt64? {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(
      MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let status = withUnsafeMutablePointer(to: &info) { pointer in
      pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
      }
    }
    return status == KERN_SUCCESS ? info.phys_footprint : nil
  }

  private static func cpuSeconds() -> Double? {
    var usage = rusage()
    guard getrusage(RUSAGE_SELF, &usage) == 0 else { return nil }
    return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
      + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
  }

  /// The renderer makes its buffers as large as the layer's bounds times its scale,
  /// and draws before the first layout. A frame in pixels makes them twice too wide
  /// and high on a Retina screen.
  @Test(arguments: [1.0, 2.0]) func theInitialFrameIsInPoints(_ scale: CGFloat) throws {
    let points = CGSize(width: 801, height: 600)
    let geometry = try #require(ContentGeometry.candidate(pointSize: points, scale: scale))
    let view = GhosttySurfaceView(
      id: UUID(), runtime: GhosttyRuntime(), workingDirectory: nil,
      command: "/bin/cat", disableShellIntegration: true,
      initialGeometry: geometry, context: GHOSTTY_SURFACE_CONTEXT_WINDOW)
    defer { view.closeSurface() }
    #expect(view.frame.size == points)
    let layer = try #require(view.layer)
    #expect(layer.bounds.size == points)
    #expect(layer.contentsScale == scale)
    // The program still starts on the grid of the full pixel size.
    let surface = try #require(view.surface)
    let size = ghostty_surface_size(surface)
    #expect(CGSize(width: Int(size.width_px), height: Int(size.height_px)) == geometry.pixelSize)
  }

  @Test func nativeFrameReleasesPresentationCover() async throws {
    let runtime = GhosttyRuntime()
    let geometry = try #require(ContentGeometry.candidate(pointSize: CGSize(width: 800, height: 600), scale: 2))
    let start = ContinuousClock.now
    let view = GhosttySurfaceView(
      id: UUID(), runtime: runtime, workingDirectory: nil,
      command: "/bin/cat", disableShellIntegration: true,
      initialGeometry: geometry, context: GHOSTTY_SURFACE_CONTEXT_WINDOW)
    defer { view.closeSurface() }
    if TerminalPerformance.enabled {
      SupaLogger("TerminalPerformance").info("Test surface construction: \(start.duration(to: .now))")
    }
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
      styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = view.hostedView()
    window.contentView?.layoutSubtreeIfNeeded()
    view.preparePresentation()
    let surface = try #require(view.surface)
    await withCheckedContinuation { continuation in
      guard view.presentation.isCovered else {
        continuation.resume()
        return
      }
      let updateCover = view.presentation.onChange
      view.presentation.onChange = {
        updateCover?()
        guard !view.presentation.isCovered else { return }
        view.presentation.onChange = updateCover
        continuation.resume()
      }
      ghostty_surface_draw(surface)
    }
    #expect(view.layer?.contents != nil)
    #expect(!view.presentation.isCovered)
    window.contentView = nil
  }

  /// A zoomed pane that hibernated: its program must start on the saved grid, and
  /// the zoom must still count as one, or the next hibernation saves "default size".
  @Test func aRestoredZoomedSurfaceStartsOnItsSavedGridAndStaysZoomed() async throws {
    let runtime = GhosttyRuntime(
      configResolutionPlan: .init(loadUserDefaultFiles: false, loadSupacodeUserConfig: false))
    let original = GhosttySurfaceView(
      id: UUID(), runtime: runtime, workingDirectory: nil,
      command: "/bin/cat", disableShellIntegration: true,
      initialGeometry: .fallback, context: GHOSTTY_SURFACE_CONTEXT_WINDOW)
    defer { original.closeSurface() }
    let unzoomed = try #require(original.captureFrozenGrid())
    original.performBindingAction("increase_font_size:3")
    let saved = try #require(original.captureFrozenGrid())
    #expect(saved.columns < unzoomed.columns)

    let restored = GhosttySurfaceView(
      id: UUID(), runtime: runtime, workingDirectory: nil,
      command: #"printf '\033]2;grid:%s\007' "$(stty size)"; read -r _"#, disableShellIntegration: true,
      fontSize: try #require(saved.fontSize),
      initialGeometry: try #require(ContentGeometry.restored(saved)), context: GHOSTTY_SURFACE_CONTEXT_WINDOW)
    defer { restored.closeSurface() }
    #expect(restored.captureFrozenGrid() == saved)
    let (titles, continuation) = AsyncStream<String>.makeStream()
    restored.bridge.onTitleChange = { continuation.yield($0) }
    var firstGrid: String?
    for await title in titles where title.hasPrefix("grid:") {
      firstGrid = title
      break
    }
    #expect(firstGrid == "grid:\(saved.rows) \(saved.columns)")

    restored.performBindingAction("reset_font_size")
    #expect(restored.captureFrozenGrid() == unzoomed)
  }

  /// The core anchors a click on the last cursor position the app pushed, so a press
  /// that arrives while hover updates are stale must carry its own position or the
  /// double-click selects the word under wherever the pointer was last seen.
  @Test func doubleClickSelectsTheWordUnderThePressNotTheStaleHover() async throws {
    let runtime = GhosttyRuntime()
    let geometry = try #require(
      ContentGeometry.candidate(pointSize: CGSize(width: 800, height: 600), scale: 2))
    let view = GhosttySurfaceView(
      id: UUID(), runtime: runtime, workingDirectory: nil,
      command: "/bin/cat", initialInput: "alpha\rbravo\r",
      disableShellIntegration: true,
      initialGeometry: geometry, context: GHOSTTY_SURFACE_CONTEXT_WINDOW)
    defer { view.closeSurface() }
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
      styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = view.hostedView()
    window.contentView?.layoutSubtreeIfNeeded()
    defer { window.contentView = nil }
    let surface = try #require(view.surface)

    _ = try #require(
      await Self.screenLines(surface, containingAll: ["alpha", "bravo"]),
      "the PTY never echoed the seeded input")

    // Window padding offsets the grid within the view, so find each word by
    // double-clicking candidate rows the honest way instead of deriving a point.
    var located: [String: NSPoint] = [:]
    for row in 0..<6 {
      let point = try Self.cellCenter(on: view, column: 4, row: row)
      try Self.doubleClick(on: view, at: point)
      let word = Self.selectedText(surface)
      if located[word] == nil { located[word] = point }
    }
    let hover = try #require(located["alpha"], "no view point resolves to the hover word")
    let press = try #require(located["bravo"], "no view point resolves to the press word")

    // Leave the click anchor on the hover word, then press the other word with no
    // intervening move: the shape AppKit produces whenever it withholds `mouseMoved`.
    try Self.doubleClick(on: view, at: hover)
    view.mouseMoved(with: try Self.mouseEvent(.mouseMoved, on: view, at: hover))
    for clickCount in 1...2 {
      view.mouseDown(
        with: try Self.mouseEvent(.leftMouseDown, on: view, at: press, clickCount: clickCount))
      view.mouseUp(
        with: try Self.mouseEvent(.leftMouseUp, on: view, at: press, clickCount: clickCount))
    }

    #expect(Self.selectedText(surface) == "bravo")
  }

  /// Drives a double-click the way AppKit does when hover tracking is healthy.
  private static func doubleClick(on view: GhosttySurfaceView, at point: NSPoint) throws {
    view.mouseMoved(with: try mouseEvent(.mouseMoved, on: view, at: point))
    for clickCount in 1...2 {
      view.mouseDown(with: try mouseEvent(.leftMouseDown, on: view, at: point, clickCount: clickCount))
      view.mouseUp(with: try mouseEvent(.leftMouseUp, on: view, at: point, clickCount: clickCount))
    }
  }

  /// Polls the screen until every needle has been echoed, then returns its rows.
  private static func screenLines(
    _ surface: ghostty_surface_t,
    containingAll needles: [String]
  ) async -> [String]? {
    let deadline = ContinuousClock.now + HangGuard.duration
    while ContinuousClock.now < deadline {
      let contents = readText(surface, tag: GHOSTTY_POINT_SCREEN)
      if needles.allSatisfy(contents.contains) {
        return contents.components(separatedBy: "\n")
      }
      await Task.yield()
    }
    return nil
  }

  private static func selectedText(_ surface: ghostty_surface_t) -> String {
    var text = ghostty_text_s()
    guard ghostty_surface_read_selection(surface, &text) else { return "" }
    defer { ghostty_surface_free_text(surface, &text) }
    return String(cString: text.text)
  }

  private static func readText(
    _ surface: ghostty_surface_t,
    tag: ghostty_point_tag_e
  ) -> String {
    var text = ghostty_text_s()
    let selection = ghostty_selection_s(
      top_left: ghostty_point_s(tag: tag, coord: GHOSTTY_POINT_COORD_TOP_LEFT, x: 0, y: 0),
      bottom_right: ghostty_point_s(tag: tag, coord: GHOSTTY_POINT_COORD_BOTTOM_RIGHT, x: 0, y: 0),
      rectangle: false
    )
    guard ghostty_surface_read_text(surface, selection, &text) else { return "" }
    defer { ghostty_surface_free_text(surface, &text) }
    return String(cString: text.text)
  }

  /// The middle of a cell counted from the view's top-left, which is the grid's
  /// origin only when the surface carries no window padding.
  private static func cellCenter(
    on view: GhosttySurfaceView,
    column: Int,
    row: Int
  ) throws -> NSPoint {
    let surface = try #require(view.surface)
    let size = ghostty_surface_size(surface)
    try #require(size.cell_width_px > 0 && size.cell_height_px > 0)
    let scale = view.window?.backingScaleFactor ?? 1
    return NSPoint(
      x: (Double(column) + 0.5) * Double(size.cell_width_px) / scale,
      y: view.bounds.height - (Double(row) + 0.5) * Double(size.cell_height_px) / scale
    )
  }

  private static func mouseEvent(
    _ type: NSEvent.EventType,
    on view: GhosttySurfaceView,
    at pointInView: NSPoint,
    clickCount: Int = 0
  ) throws -> NSEvent {
    try #require(
      NSEvent.mouseEvent(
        with: type,
        location: view.convert(pointInView, to: nil),
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: view.window?.windowNumber ?? 0,
        context: nil,
        eventNumber: 0,
        clickCount: clickCount,
        pressure: type == .leftMouseDown ? 1 : 0
      ))
  }

  @Test func normalizedWorkingDirectoryPathRemovesTrailingSlashForNonRootPath() {
    #expect(
      GhosttySurfaceView.normalizedWorkingDirectoryPath("/Users/onevcat/Sync/github/supacode/")
        == "/Users/onevcat/Sync/github/supacode"
    )
    #expect(
      GhosttySurfaceView.normalizedWorkingDirectoryPath("/Users/onevcat/Sync/github/supacode///")
        == "/Users/onevcat/Sync/github/supacode"
    )
  }

  @Test func normalizedWorkingDirectoryPathKeepsRootPath() {
    #expect(GhosttySurfaceView.normalizedWorkingDirectoryPath("/") == "/")
  }

  @Test func accessibilityLineCountsLineBreaksUpToIndex() {
    let content = "alpha\nbeta\ngamma"

    #expect(GhosttySurfaceView.accessibilityLine(for: 0, in: content) == 0)
    #expect(GhosttySurfaceView.accessibilityLine(for: 5, in: content) == 0)
    #expect(GhosttySurfaceView.accessibilityLine(for: 6, in: content) == 1)
    #expect(GhosttySurfaceView.accessibilityLine(for: content.count, in: content) == 2)
  }

  @Test func accessibilityStringReturnsSubstringForValidRange() {
    let content = "alpha\nbeta"

    #expect(
      GhosttySurfaceView.accessibilityString(
        for: NSRange(location: 6, length: 4),
        in: content
      ) == "beta"
    )
    #expect(
      GhosttySurfaceView.accessibilityString(
        for: NSRange(location: 99, length: 1),
        in: content
      ) == nil
    )
  }

  @Test func shouldHealOcclusionOnlyFiresForLatchedSurfaceAtKeyWindow() {
    // Not latched (nil or visible): never heal.
    #expect(
      !GhosttySurfaceView.shouldHealOcclusion(
        lastOcclusion: nil, windowIsKey: true, windowIsVisible: true, requiresVisibleWindow: false
      ))
    #expect(
      !GhosttySurfaceView.shouldHealOcclusion(
        lastOcclusion: true, windowIsKey: true, windowIsVisible: true, requiresVisibleWindow: false
      ))
    // Latched but window not key: never heal.
    #expect(
      !GhosttySurfaceView.shouldHealOcclusion(
        lastOcclusion: false, windowIsKey: false, windowIsVisible: true, requiresVisibleWindow: false
      ))
    // Typing at a key window heals even when the window server reports covered.
    #expect(
      GhosttySurfaceView.shouldHealOcclusion(
        lastOcclusion: false, windowIsKey: true, windowIsVisible: false, requiresVisibleWindow: false
      ))
    // Pointer events additionally require a visible report.
    #expect(
      !GhosttySurfaceView.shouldHealOcclusion(
        lastOcclusion: false, windowIsKey: true, windowIsVisible: false, requiresVisibleWindow: true
      ))
    #expect(
      GhosttySurfaceView.shouldHealOcclusion(
        lastOcclusion: false, windowIsKey: true, windowIsVisible: true, requiresVisibleWindow: true
      ))
  }

  @Test func keyboardLayoutChangeKeyUpSuppressionSuppressesMatchingKeyUp() {
    let suppression = GhosttySurfaceView.KeyboardLayoutChangeKeyUpSuppression(
      keyCode: 49,
      timestamp: 10
    )

    #expect(suppression.suppresses(keyCode: 49, timestamp: 10.1))
    #expect(!suppression.isExpired(at: 10.1))
  }

  @Test func keyboardLayoutChangeKeyUpSuppressionIgnoresDifferentKeyUp() {
    let suppression = GhosttySurfaceView.KeyboardLayoutChangeKeyUpSuppression(
      keyCode: 49,
      timestamp: 10
    )

    #expect(!suppression.suppresses(keyCode: 50, timestamp: 10.1))
    #expect(suppression.suppresses(keyCode: 49, timestamp: 10.2))
    #expect(!suppression.isExpired(at: 10.1))
  }

  @Test func keyboardLayoutChangeKeyUpSuppressionExpires() {
    let suppression = GhosttySurfaceView.KeyboardLayoutChangeKeyUpSuppression(
      keyCode: 49,
      timestamp: 10
    )

    #expect(!suppression.suppresses(keyCode: 49, timestamp: 11.1))
    #expect(suppression.isExpired(at: 11.1))
  }

  private static func keyEvent(
    chars: String,
    ignoringModifiers: String,
    modifiers: NSEvent.ModifierFlags,
    keyCode: Int = 4
  ) -> NSEvent {
    NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: modifiers,
      timestamp: 0,
      windowNumber: 0,
      context: nil,
      characters: chars,
      charactersIgnoringModifiers: ignoringModifiers,
      isARepeat: false,
      keyCode: UInt16(keyCode)
    )!
  }

  private static func item(action: Selector?, keyEquivalent: String, mask: NSEvent.ModifierFlags) -> NSMenuItem {
    let item = NSMenuItem(title: "Item", action: action, keyEquivalent: keyEquivalent)
    item.keyEquivalentModifierMask = mask
    return item
  }

  private static func menu(action: Selector?, keyEquivalent: String, mask: NSEvent.ModifierFlags) -> NSMenu {
    let menu = NSMenu()
    menu.addItem(item(action: action, keyEquivalent: keyEquivalent, mask: mask))
    return menu
  }

  /// The `⌥⌘H` chord that collides with the Hide Others built-in.
  private static func optionCommandH() -> NSEvent {
    keyEvent(chars: "˙", ignoringModifiers: "h", modifiers: [.command, .option])
  }

  private static func commandV(modifiers: NSEvent.ModifierFlags = [.command]) -> NSEvent {
    keyEvent(chars: "v", ignoringModifiers: "v", modifiers: modifiers)
  }

  /// The Hide Others built-in item bound to `⌥⌘H`.
  private static func hideOthersItem() -> NSMenuItem {
    item(
      action: #selector(NSApplication.hideOtherApplications(_:)),
      keyEquivalent: "h",
      mask: [.command, .option]
    )
  }

  @Test func forwardableMenuItemSkipsHideOthersBuiltIn() {
    let menu = Self.menu(
      action: #selector(NSApplication.hideOtherApplications(_:)),
      keyEquivalent: "h",
      mask: [.command, .option]
    )

    #expect(GhosttySurfaceView.forwardableMenuItem(for: Self.optionCommandH(), in: menu) == nil)
  }

  @Test func imageOnlyCommandVRoutesForClaudeImagePaste() {
    #expect(
      GhosttySurfaceView.shouldRouteCommandPasteToNativeImagePaste(
        event: Self.commandV(),
        pasteboardTypes: [.tiff],
        imagePasteAgents: [.claude],
        keySequenceActive: false,
        keyTableDepth: 0
      )
    )
  }

  @Test func imageCommandVDoesNotOverrideTextOrFilePaste() {
    #expect(
      !GhosttySurfaceView.shouldRouteCommandPasteToNativeImagePaste(
        event: Self.commandV(),
        pasteboardTypes: [.string, .tiff],
        imagePasteAgents: [.claude],
        keySequenceActive: false,
        keyTableDepth: 0
      )
    )
    #expect(
      !GhosttySurfaceView.shouldRouteCommandPasteToNativeImagePaste(
        event: Self.commandV(),
        pasteboardTypes: [.fileURL, .tiff],
        imagePasteAgents: [.claude],
        keySequenceActive: false,
        keyTableDepth: 0
      )
    )
  }

  @Test func imageCommandVRequiresExactCommandVAndSupportedAgent() {
    #expect(
      !GhosttySurfaceView.shouldRouteCommandPasteToNativeImagePaste(
        event: Self.commandV(modifiers: [.command, .shift]),
        pasteboardTypes: [.tiff],
        imagePasteAgents: [.claude],
        keySequenceActive: false,
        keyTableDepth: 0
      )
    )
    #expect(
      !GhosttySurfaceView.shouldRouteCommandPasteToNativeImagePaste(
        event: Self.commandV(),
        pasteboardTypes: [.tiff],
        imagePasteAgents: [.opencode],
        keySequenceActive: false,
        keyTableDepth: 0
      )
    )
  }

  @Test func imageCommandVDoesNotInterruptGhosttyKeySequences() {
    #expect(
      !GhosttySurfaceView.shouldRouteCommandPasteToNativeImagePaste(
        event: Self.commandV(),
        pasteboardTypes: [.tiff],
        imagePasteAgents: [.claude],
        keySequenceActive: true,
        keyTableDepth: 0
      )
    )
    #expect(
      !GhosttySurfaceView.shouldRouteCommandPasteToNativeImagePaste(
        event: Self.commandV(),
        pasteboardTypes: [.tiff],
        imagePasteAgents: [.claude],
        keySequenceActive: false,
        keyTableDepth: 1
      )
    )
  }

  @Test func imageCommandVIgnoresRichTextAndUrlRepresentations() {
    // Browser / Preview image copies carry TIFF alongside RTF, HTML, or a URL; those paste as text.
    #expect(
      !GhosttySurfaceView.shouldRouteCommandPasteToNativeImagePaste(
        event: Self.commandV(),
        pasteboardTypes: [NSPasteboard.PasteboardType("public.rtf"), .tiff],
        imagePasteAgents: [.claude],
        keySequenceActive: false,
        keyTableDepth: 0
      )
    )
    #expect(
      !GhosttySurfaceView.shouldRouteCommandPasteToNativeImagePaste(
        event: Self.commandV(),
        pasteboardTypes: [NSPasteboard.PasteboardType("public.html"), .tiff],
        imagePasteAgents: [.claude],
        keySequenceActive: false,
        keyTableDepth: 0
      )
    )
    #expect(
      !GhosttySurfaceView.shouldRouteCommandPasteToNativeImagePaste(
        event: Self.commandV(),
        pasteboardTypes: [.URL, .tiff],
        imagePasteAgents: [.claude],
        keySequenceActive: false,
        keyTableDepth: 0
      )
    )
  }

  @Test func imageCommandVRoutesForNonTiffImageType() {
    #expect(
      GhosttySurfaceView.shouldRouteCommandPasteToNativeImagePaste(
        event: Self.commandV(),
        pasteboardTypes: [.png],
        imagePasteAgents: [.claude],
        keySequenceActive: false,
        keyTableDepth: 0
      )
    )
  }

  @Test func imageCommandVDoesNotRouteWithoutImageType() {
    #expect(
      !GhosttySurfaceView.shouldRouteCommandPasteToNativeImagePaste(
        event: Self.commandV(),
        pasteboardTypes: [],
        imagePasteAgents: [.claude],
        keySequenceActive: false,
        keyTableDepth: 0
      )
    )
    #expect(
      !GhosttySurfaceView.shouldRouteCommandPasteToNativeImagePaste(
        event: Self.commandV(),
        pasteboardTypes: nil,
        imagePasteAgents: [.claude],
        keySequenceActive: false,
        keyTableDepth: 0
      )
    )
  }

  @Test func nativeImagePasteEventConvertsCommandVToControlV() throws {
    let converted = try #require(GhosttySurfaceView.nativeImagePasteEvent(from: Self.commandV()))

    #expect(converted.characters == "v")
    #expect(converted.charactersIgnoringModifiers == "v")
    #expect(converted.modifierFlags.intersection([.shift, .control, .option, .command]) == [.control])
  }

  @Test func forwardableMenuItemKeepsAppOwnedItem() {
    let menu = Self.menu(action: Selector(("appOwnedAction:")), keyEquivalent: "h", mask: [.command, .option])

    #expect(GhosttySurfaceView.forwardableMenuItem(for: Self.optionCommandH(), in: menu) != nil)
  }

  @Test func forwardableMenuItemSkipsHideBuiltIn() {
    let event = Self.keyEvent(chars: "h", ignoringModifiers: "h", modifiers: [.command])
    let menu = Self.menu(action: #selector(NSApplication.hide(_:)), keyEquivalent: "h", mask: [.command])

    #expect(GhosttySurfaceView.forwardableMenuItem(for: event, in: menu) == nil)
  }

  @Test func forwardableMenuItemHonorsImplicitShiftForAppOwnedItem() {
    let event = Self.keyEvent(chars: "A", ignoringModifiers: "a", modifiers: [.command, .shift])
    let menu = Self.menu(action: Selector(("appOwnedAction:")), keyEquivalent: "A", mask: [.command])

    #expect(GhosttySurfaceView.forwardableMenuItem(for: event, in: menu) != nil)
  }

  @Test func forwardableMenuItemRecursesIntoSubmenusAndSkipsBuiltIns() {
    let builtInSubmenu = NSMenu()
    builtInSubmenu.addItem(Self.hideOthersItem())
    let builtInRoot = NSMenu()
    builtInRoot.addItem(withTitle: "App", action: nil, keyEquivalent: "").submenu = builtInSubmenu
    #expect(GhosttySurfaceView.forwardableMenuItem(for: Self.optionCommandH(), in: builtInRoot) == nil)

    let appSubmenu = NSMenu()
    appSubmenu.addItem(Self.item(action: Selector(("appOwnedAction:")), keyEquivalent: "h", mask: [.command, .option]))
    let appRoot = NSMenu()
    appRoot.addItem(withTitle: "App", action: nil, keyEquivalent: "").submenu = appSubmenu
    #expect(GhosttySurfaceView.forwardableMenuItem(for: Self.optionCommandH(), in: appRoot) != nil)
  }

  @Test func forwardableMenuItemResolvesAppOwnedItemSharingChordWithBuiltIn() {
    let menu = NSMenu()
    menu.addItem(Self.hideOthersItem())
    let appOwned = Self.item(action: Selector(("appOwnedAction:")), keyEquivalent: "h", mask: [.command, .option])
    menu.addItem(appOwned)

    // The built-in is listed first, so this pins that we dispatch the app-owned item, never Hide Others.
    #expect(GhosttySurfaceView.forwardableMenuItem(for: Self.optionCommandH(), in: menu) === appOwned)
  }

  @Test func forwardableMenuItemIgnoresBuiltInWithNonMatchingMask() {
    let event = Self.keyEvent(chars: "h", ignoringModifiers: "h", modifiers: [.command])
    let menu = NSMenu()
    menu.addItem(Self.hideOthersItem())
    let appOwned = Self.item(action: Selector(("appOwnedAction:")), keyEquivalent: "h", mask: [.command])
    menu.addItem(appOwned)

    #expect(GhosttySurfaceView.forwardableMenuItem(for: event, in: menu) === appOwned)
  }

  @Test func menuHasSystemManagedConflictDetectsBuiltInSharingChord() {
    // A custom `close_surface` remapped onto ⌘M collides with Minimize, so the chord must
    // stay with Ghostty instead of forwarding (which could fire Minimize).
    let event = Self.keyEvent(chars: "m", ignoringModifiers: "m", modifiers: [.command])
    let menu = NSMenu()
    menu.addItem(Self.item(action: Selector(("appOwnedAction:")), keyEquivalent: "m", mask: [.command]))
    menu.addItem(Self.item(action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m", mask: [.command]))

    #expect(GhosttySurfaceView.menuHasSystemManagedConflict(for: event, in: menu))
  }

  @Test func menuHasSystemManagedConflictIgnoresAppOwnedOnlyChord() {
    let event = Self.keyEvent(chars: "w", ignoringModifiers: "w", modifiers: [.command])
    let menu = Self.menu(action: Selector(("appOwnedAction:")), keyEquivalent: "w", mask: [.command])

    #expect(!GhosttySurfaceView.menuHasSystemManagedConflict(for: event, in: menu))
  }

  @Test func menuHasSystemManagedConflictRecursesIntoSubmenus() {
    let submenu = NSMenu()
    submenu.addItem(Self.hideOthersItem())
    let root = NSMenu()
    root.addItem(withTitle: "App", action: nil, keyEquivalent: "").submenu = submenu

    #expect(GhosttySurfaceView.menuHasSystemManagedConflict(for: Self.optionCommandH(), in: root))
  }

  @Test func menuItemMatchesExactCommandChord() {
    let event = Self.keyEvent(chars: "w", ignoringModifiers: "w", modifiers: [.command])
    let item = Self.item(action: Selector(("appOwnedAction:")), keyEquivalent: "w", mask: [.command])

    #expect(GhosttySurfaceView.menuItem(item, matches: event))
  }

  @Test func menuItemRejectsSupersetModifierChord() {
    // `⌘,` (Settings) must not match `⌘⇧,` (Ghostty's reload_config).
    let event = Self.keyEvent(chars: ",", ignoringModifiers: ",", modifiers: [.command, .shift])
    let item = Self.item(action: Selector(("appOwnedAction:")), keyEquivalent: ",", mask: [.command])

    #expect(!GhosttySurfaceView.menuItem(item, matches: event))
  }

  @Test func menuItemRejectsEmptyKeyEquivalent() {
    let event = Self.keyEvent(chars: "w", ignoringModifiers: "w", modifiers: [.command])
    let item = Self.item(action: Selector(("appOwnedAction:")), keyEquivalent: "", mask: [.command])

    #expect(!GhosttySurfaceView.menuItem(item, matches: event))
  }

  @Test func menuItemHonorsImplicitShiftBothDirections() {
    // An uppercase `keyEquivalent` encodes shift: it matches ⌘⇧A but not plain ⌘a.
    let shiftEvent = Self.keyEvent(chars: "A", ignoringModifiers: "a", modifiers: [.command, .shift])
    let plainEvent = Self.keyEvent(chars: "a", ignoringModifiers: "a", modifiers: [.command])
    let item = Self.item(action: Selector(("appOwnedAction:")), keyEquivalent: "A", mask: [.command])

    #expect(GhosttySurfaceView.menuItem(item, matches: shiftEvent))
    #expect(!GhosttySurfaceView.menuItem(item, matches: plainEvent))
  }

  private static func menu(title: String, keyEquivalent: String, mask: NSEvent.ModifierFlags) -> NSMenu {
    let menu = Self.menu(action: Selector(("menuAction:")), keyEquivalent: keyEquivalent, mask: mask)
    menu.items[0].title = title
    return menu
  }

  private static func constantMenuItem(
    for event: NSEvent, in menu: NSMenu, overrides: [AppShortcutID: AppShortcutOverride]
  ) -> NSMenuItem? {
    GhosttySurfaceView.forwardableMenuItem(for: event, in: menu).flatMap {
      GhosttySurfaceView.isConstantMenuItem($0, for: event, overrides: overrides) ? $0 : nil
    }
  }

  @Test(
    arguments: zip(
      1...9,
      [
        kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9,
      ]))
  func constantMenuItemCoversNumberedTabsAndWorktrees(number: Int, keyCode: Int) {
    for (title, modifiers) in [("Select Tab", NSEvent.ModifierFlags.command), ("Select Worktree", .control)] {
      let event = Self.keyEvent(
        chars: "\(number)", ignoringModifiers: "\(number)", modifiers: modifiers, keyCode: keyCode)
      let menu = Self.menu(title: "\(title) \(number)", keyEquivalent: "\(number)", mask: modifiers)

      #expect(Self.constantMenuItem(for: event, in: menu, overrides: [:]) === menu.items[0])
    }
  }

  @Test func constantMenuItemCoversBackTabAndArrows() {
    let backTab = Self.keyEvent(
      chars: "\u{19}", ignoringModifiers: "\u{19}", modifiers: [.control, .shift], keyCode: kVK_Tab)
    let previousTab = Self.menu(title: "Select Previous Tab", keyEquivalent: "\t", mask: [.control, .shift])
    #expect(Self.constantMenuItem(for: backTab, in: previousTab, overrides: [:]) != nil)

    let down = Self.keyEvent(
      chars: "\u{F701}", ignoringModifiers: "\u{F701}",
      modifiers: [.command, .control, .function, .numericPad], keyCode: kVK_DownArrow)
    let nextWorktree = Self.menu(title: "Next Worktree", keyEquivalent: "\u{F701}", mask: [.command, .control])
    #expect(Self.constantMenuItem(for: down, in: nextWorktree, overrides: [:]) != nil)
  }

  @Test func constantMenuItemLeavesOtherItemsToTheNativePath() {
    // Close Tab acts on whatever was focused when its item was built, so it needs the refresh.
    let event = Self.keyEvent(chars: "w", ignoringModifiers: "w", modifiers: [.command], keyCode: kVK_ANSI_W)
    let menu = Self.menu(title: "Close Tab", keyEquivalent: "w", mask: [.command])

    #expect(Self.constantMenuItem(for: event, in: menu, overrides: [:]) == nil)
  }

  @Test func constantMenuItemFollowsTheSettingsNotAStaleMenu() {
    // The item still holds the chord from before the change.
    let event = Self.keyEvent(chars: "1", ignoringModifiers: "1", modifiers: [.command], keyCode: kVK_ANSI_1)
    let menu = Self.menu(title: "Select Tab 1", keyEquivalent: "1", mask: [.command])
    let moved = AppShortcutOverride(keyCode: UInt16(kVK_ANSI_J), modifiers: .command)

    #expect(Self.constantMenuItem(for: event, in: menu, overrides: [.selectTab(1): .disabled]) == nil)
    #expect(Self.constantMenuItem(for: event, in: menu, overrides: [.selectTab(1): moved]) == nil)

    let movedEvent = Self.keyEvent(chars: "j", ignoringModifiers: "j", modifiers: [.command], keyCode: kVK_ANSI_J)
    let refreshed = Self.menu(title: "Select Tab 1", keyEquivalent: "j", mask: [.command])
    #expect(
      Self.constantMenuItem(for: movedEvent, in: refreshed, overrides: [.selectTab(1): moved]) != nil)
  }

  private final class MenuActionTarget: NSObject {
    var fired = false
    @objc func fire(_ sender: Any?) { fired = true }
  }

  @Test func performMenuItemDispatchesEnabledItem() {
    let target = MenuActionTarget()
    let item = NSMenuItem(title: "Go", action: #selector(MenuActionTarget.fire(_:)), keyEquivalent: "")
    item.target = target
    item.isEnabled = true

    #expect(GhosttySurfaceView.performMenuItem(item))
    #expect(target.fired)
  }

  @Test func performMenuItemRejectsDisabledItem() {
    let target = MenuActionTarget()
    let item = NSMenuItem(title: "Off", action: #selector(MenuActionTarget.fire(_:)), keyEquivalent: "")
    item.target = target
    item.isEnabled = false

    #expect(!GhosttySurfaceView.performMenuItem(item))
    #expect(!target.fired)
  }

  @Test func performMenuItemRejectsItemWithoutAction() {
    let item = NSMenuItem(title: "Inert", action: nil, keyEquivalent: "")
    item.isEnabled = true

    #expect(!GhosttySurfaceView.performMenuItem(item))
  }

  @Test func dispatchForwardableChordFiresResolvedItemDirectlyOnConflict() {
    // A custom `close_surface` on ⌘M shares the chord with Minimize: dispatch must fire the resolved
    // app item directly (so its explicit-close action runs) instead of the native path, which could
    // fire Minimize.
    let target = MenuActionTarget()
    let event = Self.keyEvent(chars: "m", ignoringModifiers: "m", modifiers: [.command])
    let menu = NSMenu()
    menu.autoenablesItems = false
    let appItem = NSMenuItem(title: "Close", action: #selector(MenuActionTarget.fire(_:)), keyEquivalent: "m")
    appItem.keyEquivalentModifierMask = [.command]
    appItem.target = target
    appItem.isEnabled = true
    menu.addItem(appItem)
    menu.addItem(Self.item(action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m", mask: [.command]))

    #expect(GhosttySurfaceView.dispatchForwardableChord(appItem, for: event, in: menu))
    #expect(target.fired)
  }

  @Test func isSystemManagedMenuItemClassifiesActions() {
    let hideOthers = NSMenuItem(
      title: "Hide Others",
      action: #selector(NSApplication.hideOtherApplications(_:)),
      keyEquivalent: ""
    )
    #expect(GhosttySurfaceView.isSystemManagedMenuItem(hideOthers))

    let appOwned = NSMenuItem(title: "Custom", action: Selector(("appOwnedAction:")), keyEquivalent: "")
    #expect(!GhosttySurfaceView.isSystemManagedMenuItem(appOwned))

    let noAction = NSMenuItem(title: "Inert", action: nil, keyEquivalent: "")
    #expect(!GhosttySurfaceView.isSystemManagedMenuItem(noAction))
  }

  @Test func reportedSurfaceSizeUsesScrollContentSize() {
    // 799 rather than the wrapper's full 816: a legacy scroller's width is not
    // part of the grid.
    #expect(
      GhosttySurfaceScrollView.reportedSurfaceSize(
        scrollContentSize: CGSize(width: 799, height: 600)
      ) == CGSize(width: 799, height: 600)
    )
  }

  @Test func reportedSurfaceSizeIsNilBeforeTheClipViewIsLaidOut() {
    // A sync that lands before the first layout pass must report nothing rather
    // than a half-measured size; the surface keeps the geometry it was born with.
    #expect(GhosttySurfaceScrollView.reportedSurfaceSize(scrollContentSize: .zero) == nil)
    #expect(
      GhosttySurfaceScrollView.reportedSurfaceSize(
        scrollContentSize: CGSize(width: 800, height: 0)
      ) == nil
    )
  }

  @Test func wrapperSafeAreaInsetsAreZero() {
    let surfaceView = GhosttySurfaceView(
      id: UUID(),
      runtime: GhosttyRuntime(),
      workingDirectory: nil,
      initialGeometry: .fallback,
      context: GHOSTTY_SURFACE_CONTEXT_TAB
    )
    let wrapper = GhosttySurfaceScrollView(surfaceView: surfaceView)

    #expect(wrapper.safeAreaInsets.top == 0)
    #expect(wrapper.safeAreaInsets.left == 0)
    #expect(wrapper.safeAreaInsets.bottom == 0)
    #expect(wrapper.safeAreaInsets.right == 0)
  }

  @Test func hostedViewIsBuiltOnceAndReleasedOnTeardown() {
    let surfaceView = GhosttySurfaceView(
      id: UUID(),
      runtime: GhosttyRuntime(),
      workingDirectory: nil,
      initialGeometry: .fallback,
      context: GHOSTTY_SURFACE_CONTEXT_TAB
    )

    let hosted = surfaceView.hostedView()
    let wrappingSuperview = surfaceView.superview

    // A second host container asks for the same view, so the surface itself
    // stays where it is instead of being re-parented into a new wrapper.
    #expect(surfaceView.hostedView() === hosted)
    #expect(surfaceView.scrollWrapper === hosted)
    #expect(surfaceView.superview === wrappingSuperview)

    // Teardown drops the surface's hold on the wrapper; without it the two
    // would retain each other and the surface would never deinit.
    surfaceView.closeSurfaceDeferringFree()
    #expect(surfaceView.hostedView() !== hosted)
    surfaceView.closeSurfaceDeferringFree()
  }

  @Test func unchangedSurfaceLayoutDoesNotInvalidateItsWrapper() {
    let surfaceView = GhosttySurfaceView(
      id: UUID(),
      runtime: GhosttyRuntime(),
      workingDirectory: nil,
      initialGeometry: .fallback,
      context: GHOSTTY_SURFACE_CONTEXT_TAB
    )
    defer { surfaceView.closeSurface() }
    let wrapper = surfaceView.hostedView()
    wrapper.frame.size = CGSize(width: 800, height: 600)
    wrapper.layoutSubtreeIfNeeded()
    #expect(!wrapper.needsLayout)

    surfaceView.layout()

    #expect(!wrapper.needsLayout)
    #expect(surfaceView.frame.size == CGSize(width: 800, height: 600))
  }

  @Test func surfaceTrackingAreaSurvivesLayoutAndResize() {
    let surfaceView = GhosttySurfaceView(
      id: UUID(),
      runtime: GhosttyRuntime(),
      workingDirectory: nil,
      initialGeometry: .fallback,
      context: GHOSTTY_SURFACE_CONTEXT_TAB
    )
    defer { surfaceView.closeSurface() }
    surfaceView.updateTrackingAreas()
    let original = surfaceView.trackingAreas.first
    #expect(original != nil)

    surfaceView.frame.size = CGSize(width: 800, height: 600)
    surfaceView.updateTrackingAreas()
    surfaceView.updateTrackingAreas()

    #expect(surfaceView.trackingAreas.count == 1)
    #expect(surfaceView.trackingAreas.first === original)
    #expect(original?.options.contains(.inVisibleRect) == true)
  }

  @Test func unchangedScrollerGeometryRetainsItsTrackingArea() throws {
    let surfaceView = GhosttySurfaceView(
      id: UUID(), runtime: GhosttyRuntime(), workingDirectory: nil,
      initialGeometry: .fallback, context: GHOSTTY_SURFACE_CONTEXT_TAB
    )
    defer { surfaceView.closeSurface() }
    let wrapper = surfaceView.hostedView()
    let scrollView = try #require(wrapper.subviews.first as? NSScrollView)
    scrollView.hasVerticalScroller = true
    wrapper.updateTrackingAreas()
    let original = try #require(wrapper.trackingAreas.first)

    wrapper.updateTrackingAreas()

    #expect(wrapper.trackingAreas.count == 1)
    #expect(wrapper.trackingAreas.first === original)

    let scroller = try #require(scrollView.verticalScroller)
    scroller.frame.size.height += 20
    wrapper.updateTrackingAreas()
    #expect(wrapper.trackingAreas.first !== original)
    #expect(wrapper.trackingAreas.first?.rect == wrapper.convert(scroller.bounds, from: scroller))

    scrollView.hasVerticalScroller = false
    wrapper.updateTrackingAreas()
    #expect(wrapper.trackingAreas.isEmpty)
  }

  @Test func commandCountsAsShiftCommandOnlyWhileTheMouseIsCaptured() {
    let captured = { GhosttySurfaceView.pointerModifierFlags($0, mouseCaptured: true) }
    #expect(captured([.command]) == [.command, .shift])
    #expect(captured([.command, .capsLock]) == [.command, .shift, .capsLock])
    for flags: NSEvent.ModifierFlags in [[], [.shift], [.command, .option], [.command, .control]] {
      #expect(captured(flags) == flags)
    }
    #expect(GhosttySurfaceView.pointerModifierFlags([.command], mouseCaptured: false) == [.command])
  }

  @Test(.dependencies) func commandClickOpensALinkWhileAProgramCapturesTheMouse() async throws {
    let terminal = try await CapturedMouseTerminal()
    defer { terminal.close() }
    try terminal.click(terminal.linkPoint)
    #expect(terminal.view.bridge.state.openUrl == nil)
    try terminal.click(terminal.linkPoint, .command)
    #expect(terminal.view.bridge.state.openUrl == terminal.link)
  }

  @Test(.dependencies) func commandClickOpensALinkAgainWithoutLeavingItsCell() async throws {
    let terminal = try await CapturedMouseTerminal()
    defer { terminal.close() }
    for _ in 0..<3 {
      try terminal.send(.mouseMoved, terminal.linkPoint)
      terminal.view.bridge.state.openUrl = nil
      try terminal.click(terminal.linkPoint, .command)
      #expect(terminal.view.bridge.state.openUrl == terminal.link)
    }
  }

  @Test(.dependencies) func commandClickOpensALinkAndKeepsAnEarlierSelection() async throws {
    let terminal = try await CapturedMouseTerminal()
    defer { terminal.close() }
    let end = NSPoint(x: terminal.textPoint.x + 200, y: terminal.textPoint.y)
    try terminal.send(.leftMouseDown, terminal.textPoint, .shift)
    try terminal.send(.leftMouseDragged, end, .shift)
    try terminal.send(.leftMouseUp, end, .shift)
    let selection = try #require(terminal.selection)
    // Ghostty extends a selection only once the multi-click interval has passed.
    await terminal.wait(NSEvent.doubleClickInterval + 0.1)
    try terminal.click(terminal.linkPoint, .command)
    #expect(terminal.view.bridge.state.openUrl == terminal.link)
    #expect(terminal.selection == selection)
  }

  @Test(.dependencies) func commandClickBesideALinkLeavesNothingBehind() async throws {
    let terminal = try await CapturedMouseTerminal()
    defer { terminal.close() }
    try terminal.click(terminal.textPoint, .command)
    #expect(terminal.view.bridge.state.openUrl == nil)
    #expect(terminal.selection == nil)
    try terminal.send(.mouseMoved, terminal.linkPoint)
    #expect(terminal.selection == nil)
    try terminal.click(terminal.textPoint)
    #expect(await terminal.programReceives(["press", "release"]))
  }

  @Test(.dependencies) func aProgramNeverReceivesHalfAClickWhenCommandChangesMidway() async throws {
    let terminal = try await CapturedMouseTerminal()
    defer { terminal.close() }
    try terminal.send(.leftMouseDown, terminal.textPoint)
    try terminal.send(.leftMouseUp, terminal.textPoint, .command)
    #expect(await terminal.programReceives(["press", "release"]))
    try terminal.send(.leftMouseDown, terminal.textPoint, .command)
    try terminal.send(.leftMouseUp, terminal.textPoint)
    try terminal.click(terminal.textPoint)
    #expect(await terminal.programReceives(["press", "release", "press", "release"]))
  }

  @Test(.dependencies) func commandMiddleClickStillReachesTheProgram() async throws {
    let terminal = try await CapturedMouseTerminal()
    defer { terminal.close() }
    try terminal.middleClick(terminal.textPoint, .command)
    #expect(await terminal.programReceives(["middle press", "middle release"]))
  }
}

/// A real surface whose program shows links above plain text, captures the mouse and records its input.
@MainActor
private final class CapturedMouseTerminal {
  let view: GhosttySurfaceView
  let link: String
  let linkPoint = NSPoint(x: 100, y: 40)
  let textPoint = NSPoint(x: 100, y: 300)
  private let window: NSWindow
  private let directory: URL
  private let input: URL

  init() async throws {
    directory = FileManager.default.temporaryDirectory.appending(path: "link-click-\(UUID())")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    input = directory.appending(path: "input")
    // Opening a file that does not exist starts no other app.
    link = "file://\(directory.path(percentEncoded: false))/missing"
    let script = directory.appending(path: "run.sh")
    try """
    stty raw -echo
    printf '\\033]8;;\(link)\\033\\\\'
    i=0; while [ $i -lt 100 ]; do printf 'link '; i=$((i+1)); done
    printf '\\033]8;;\\033\\\\\\r\\n'
    i=0; while [ $i -lt 400 ]; do printf 'text '; i=$((i+1)); done
    printf '\\033[?1000h\\033[?1002h\\033[?1003h\\033[?1006h'
    exec cat > '\(input.path(percentEncoded: false))'
    """.write(to: script, atomically: true, encoding: .utf8)
    window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
      styleMask: .borderless, backing: .buffered, defer: false)
    let geometry = try #require(
      ContentGeometry.candidate(
        pointSize: CGSize(width: 800, height: 600), scale: window.backingScaleFactor))
    view = GhosttySurfaceView(
      id: UUID(),
      runtime: GhosttyRuntime(
        configResolutionPlan: .init(loadUserDefaultFiles: false, loadSupacodeUserConfig: false)),
      workingDirectory: nil,
      command: "/bin/sh \(script.path(percentEncoded: false))", disableShellIntegration: true,
      initialGeometry: geometry, context: GHOSTTY_SURFACE_CONTEXT_WINDOW)
    let surface = try #require(view.surface)
    window.contentView = view.hostedView()
    window.contentView?.layoutSubtreeIfNeeded()
    let deadline = ContinuousClock.now + HangGuard.duration
    while ContinuousClock.now < deadline, !ghostty_surface_mouse_captured(surface) { await wait(0.025) }
    try #require(ghostty_surface_mouse_captured(surface))
  }

  func close() {
    window.contentView = nil
    view.closeSurface()
    try? FileManager.default.removeItem(at: directory)
  }

  func wait(_ seconds: TimeInterval) async {
    await withCheckedContinuation { continuation in
      DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { continuation.resume() }
    }
  }

  /// `point` is measured from the top left corner of the terminal.
  func send(_ type: NSEvent.EventType, _ point: NSPoint, _ flags: NSEvent.ModifierFlags = []) throws {
    let location = view.convert(NSPoint(x: point.x, y: view.bounds.height - point.y), to: nil)
    let event = try #require(
      NSEvent.mouseEvent(
        with: type, location: location, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
        context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    switch type {
    case .leftMouseDown: view.mouseDown(with: event)
    case .leftMouseUp: view.mouseUp(with: event)
    case .leftMouseDragged: view.mouseDragged(with: event)
    default: view.mouseMoved(with: event)
    }
  }

  func click(_ point: NSPoint, _ flags: NSEvent.ModifierFlags = []) throws {
    try send(.leftMouseDown, point, flags)
    try send(.leftMouseUp, point, flags)
  }

  func middleClick(_ point: NSPoint, _ flags: NSEvent.ModifierFlags) throws {
    let location = view.convert(NSPoint(x: point.x, y: view.bounds.height - point.y), to: nil)
    let screenHeight = try #require(NSScreen.screens.first).frame.height
    for type in [CGEventType.otherMouseDown, .otherMouseUp] {
      // Only a CGEvent can carry the button number.
      let source = try #require(
        CGEvent(
          mouseEventSource: nil, mouseType: type,
          mouseCursorPosition: CGPoint(x: location.x, y: screenHeight - location.y), mouseButton: .center))
      source.flags = CGEventFlags(rawValue: UInt64(flags.rawValue))
      let event = try #require(NSEvent(cgEvent: source))
      if type == .otherMouseDown { view.otherMouseDown(with: event) } else { view.otherMouseUp(with: event) }
    }
  }

  var selection: String? {
    guard let surface = view.surface, ghostty_surface_has_selection(surface) else { return nil }
    var text = ghostty_text_s()
    guard ghostty_surface_read_selection(surface, &text) else { return nil }
    defer { ghostty_surface_free_text(surface, &text) }
    return text.text.map { String(cString: $0) }
  }

  /// Whether the left and middle button events the program has read so far become exactly `expected`.
  func programReceives(_ expected: [String]) async -> Bool {
    let deadline = ContinuousClock.now + HangGuard.duration
    while ContinuousClock.now < deadline {
      let reports = ((try? String(contentsOf: input, encoding: .utf8)) ?? "").split(separator: "\u{1b}[<")
      let events = reports.compactMap { report -> String? in
        let phase = report.hasSuffix("m") ? "release" : "press"
        // 28 masks the modifier bits, which leaves the button.
        switch Int(report.prefix { $0 != ";" }).map({ $0 & ~28 }) {
        case 0: return phase
        case 1: return "middle \(phase)"
        default: return nil
        }
      }
      if events == expected { return true }
      await wait(0.025)
    }
    return false
  }
}
