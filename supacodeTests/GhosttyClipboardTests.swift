import AppKit
import DependenciesTestSupport
import Foundation
import GhosttyKit
import Testing

@testable import supacode

/// Real surfaces, so the clipboard callbacks are checked against the library.
/// They use a private stand-in for the selection pasteboard, never the user's clipboard.
@MainActor
@Suite(.serialized)
struct GhosttyClipboardTests {
  @Test(.dependencies) func pasteSendsTheTextToTheProgram() async throws {
    let terminal = try await ClipboardTerminal()
    defer { terminal.close() }
    terminal.pasteboard.setString("héllo wörld", forType: .string)
    terminal.view.performBindingAction("paste_from_selection")
    #expect(await terminal.programReceives("héllo wörld"))
  }

  @Test(.dependencies) func pasteEventListsTextWithoutSendingIt() async throws {
    let terminal = try await ClipboardTerminal(setup: #"\033[?5522h"#)
    defer { terminal.close() }
    terminal.pasteboard.setString("secret", forType: .string)
    terminal.view.performBindingAction("paste_from_selection")
    #expect(await terminal.programReceives(Data("text/plain".utf8).base64EncodedString()))
    #expect(!terminal.input.contains("secret"))
    #expect(!terminal.input.contains(Data("secret".utf8).base64EncodedString()))
  }

  @Test(.dependencies) func programReadsTheSelectionThroughOSC52() async throws {
    let text = "from the pasteboard"
    let terminal = try await ClipboardTerminal(request: #"\033]52;s;?\007"#, selection: text)
    defer { terminal.close() }
    #expect(await terminal.programReceives(Data(text.utf8).base64EncodedString()))
  }

  @Test(.dependencies, arguments: [(Data("wörld".utf8), "wörld"), (Data([0x61, 0xFF, 0x62]), "a\u{FFFD}b")])
  func programWritesTheSelectionThroughOSC52(bytes: Data, expected: String) async throws {
    let terminal = try await ClipboardTerminal(request: #"\033]52;s;\#(bytes.base64EncodedString())\007"#)
    defer { terminal.close() }
    #expect(await terminal.poll { terminal.pasteboard.string(forType: .string) == expected })
  }

  /// There is no prompt to ask with, so the program gets an answer but never the contents.
  @Test(.dependencies) func programNeverReadsTheClipboardThroughOSC5522() async throws {
    let mime = Data("text/plain".utf8).base64EncodedString()
    let terminal = try await ClipboardTerminal(request: #"\033]5522;type=read;\#(mime)\033\\"#)
    defer { terminal.close() }
    #expect(await terminal.programReceives("status="))
    #expect(!terminal.input.contains("status=DATA"))
  }
}

/// A surface whose program prints `setup` and `request` and records everything it receives.
@MainActor
private final class ClipboardTerminal {
  let view: GhosttySurfaceView
  let pasteboard = NSPasteboard.withUniqueName()
  private let previousSelection = NSPasteboard.ghosttySelection
  private let directory: URL
  private let recording: URL

  init(setup: String = "", request: String = "", selection: String? = nil) async throws {
    pasteboard.clearContents()
    if let selection { pasteboard.setString(selection, forType: .string) }
    NSPasteboard.ghosttySelection = pasteboard
    directory = FileManager.default.temporaryDirectory.appending(path: "clipboard-\(UUID())")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    recording = directory.appending(path: "input")
    let script = directory.appending(path: "run.sh")
    try """
    stty raw -echo
    printf '\(setup)\\033]2;ready\\007\(request)'
    exec cat > '\(recording.path(percentEncoded: false))'
    """.write(to: script, atomically: true, encoding: .utf8)
    view = GhosttySurfaceView(
      id: UUID(),
      runtime: GhosttyRuntime(
        configResolutionPlan: .init(loadUserDefaultFiles: false, loadSupacodeUserConfig: false)),
      workingDirectory: nil,
      command: "/bin/sh \(script.path(percentEncoded: false))", disableShellIntegration: true,
      initialGeometry: .fallback, context: GHOSTTY_SURFACE_CONTEXT_WINDOW)
    try #require(view.surface != nil)
    try #require(await poll { self.view.bridge.state.title == "ready" && self.exists })
  }

  private var exists: Bool { FileManager.default.fileExists(atPath: recording.path(percentEncoded: false)) }

  var input: String { (try? String(contentsOf: recording, encoding: .utf8)) ?? "" }

  func programReceives(_ text: String) async -> Bool { await poll { self.input.contains(text) } }

  func poll(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<400 {
      if condition() { return true }
      await withCheckedContinuation { continuation in
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.025) { continuation.resume() }
      }
    }
    return false
  }

  func close() {
    NSPasteboard.ghosttySelection = previousSelection
    pasteboard.releaseGlobally()
    view.closeSurface()
    try? FileManager.default.removeItem(at: directory)
  }
}
