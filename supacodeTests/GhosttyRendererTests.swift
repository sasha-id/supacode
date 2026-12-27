import AppKit
import DependenciesTestSupport
import Foundation
import GhosttyKit
import IOSurface
import Testing

@testable import supacode

/// Pixels of real terminals, so the renderer patches are checked in the library the app links.
@MainActor
@Suite(.serialized)
struct GhosttyRendererTests {
  /// Holding the main thread keeps one frame on screen while the render thread goes on drawing.
  @Test(.dependencies) func theFrameOnScreenIsNeverDrawnInto() async throws {
    let terminal = try RenderedTerminal(script: "i=0; while :; do i=$((i+1)); echo \"frame $i\"; done")
    defer { terminal.close() }
    try #require(await terminal.poll { terminal.frame != nil })
    for _ in 0..<10 {
      let frame = try #require(terminal.frame)
      let shown = RenderedTerminal.pixels(of: frame)
      RenderedTerminal.holdMainThread()
      #expect(RenderedTerminal.pixels(of: frame) == shown)
      await terminal.settle()
    }
  }

  @Test(.dependencies) func aHiddenTerminalKeepsItsLastFrame() async throws {
    let terminal = try RenderedTerminal(script: "echo before; read -r _; echo after; read -r _")
    defer { terminal.close() }
    // A blinking cursor may draw the same picture into another surface while the terminal shows.
    let shown = try #require(await terminal.final(RenderedTerminal.pixels))
    terminal.view.setOcclusion(false)
    // The last one drawn before that may still be on its way; then no other comes.
    let frame = try #require(await terminal.final { $0 })
    #expect(RenderedTerminal.pixels(of: frame) == shown)
    terminal.view.bridge.sendText("\n")
    for _ in 0..<5 { await terminal.settle() }
    #expect(terminal.frame === frame)
    #expect(RenderedTerminal.pixels(of: frame) == shown)
    terminal.view.setOcclusion(true)
    #expect(await terminal.poll { terminal.frame.map(RenderedTerminal.pixels) != shown })
  }
}

/// A shell script in a visible window.
@MainActor
private final class RenderedTerminal {
  let view: GhosttySurfaceView
  private let window: NSWindow

  init(script: String) throws {
    window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
      styleMask: .borderless, backing: .buffered, defer: false)
    let geometry = try #require(
      ContentGeometry.candidate(pointSize: CGSize(width: 400, height: 300), scale: window.backingScaleFactor))
    view = GhosttySurfaceView(
      id: UUID(),
      runtime: GhosttyRuntime(
        configResolutionPlan: .init(loadUserDefaultFiles: false, loadSupacodeUserConfig: false)),
      // Ghostty runs `exec <command>`, which would end with the first command of a bare script.
      workingDirectory: nil, command: "/bin/sh -c '\(script)'", disableShellIntegration: true,
      initialGeometry: geometry, context: GHOSTTY_SURFACE_CONTEXT_WINDOW)
    _ = try #require(view.surface, "Rendering requires an active display.")
    window.contentView = view.hostedView()
    window.orderFront(nil)
    window.contentView?.layoutSubtreeIfNeeded()
    view.setOcclusion(true)
  }

  var frame: IOSurface? { view.layer?.contents as? IOSurface }

  /// What stays the same about the frame, its picture or its surface, once the terminal has drawn everything.
  func final<Value: Equatable>(_ value: (IOSurface) -> Value) async -> Value? {
    var last: Value?
    var unchanged = 0
    var changes = 0
    let settled = await poll {
      let current = frame.map(value)
      if current != last { changes += 1 }
      unchanged = current != nil && current == last ? unchanged + 1 : 0
      last = current
      return unchanged == 20
    }
    if !settled {
      Issue.record(
        "No final frame: the \(Value.self) changed \(changes) times, the last one was \(last == nil ? "nil" : "set").")
    }
    return settled ? last : nil
  }

  static func pixels(of frame: IOSurface) -> Data {
    frame.lock(options: .readOnly, seed: nil)
    defer { frame.unlock(options: .readOnly, seed: nil) }
    return Data(bytes: frame.baseAddress, count: frame.allocationSize)
  }

  static func holdMainThread() { Thread.sleep(forTimeInterval: 0.1) }

  func settle() async {
    await withCheckedContinuation { continuation in
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { continuation.resume() }
    }
  }

  func poll(_ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + HangGuard.duration
    while ContinuousClock.now < deadline {
      if condition() { return true }
      await settle()
    }
    return false
  }

  func close() {
    window.orderOut(nil)
    window.contentView = nil
    view.closeSurface()
  }
}
