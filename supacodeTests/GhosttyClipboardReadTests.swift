import GhosttyKit
import Testing

@testable import supacode

@MainActor
struct GhosttyClipboardReadTests {
  @Test func programReadIsAnsweredWithNothing() {
    let answer = GhosttyRuntime.confirmedClipboardText("secret", for: GHOSTTY_CLIPBOARD_REQUEST_OSC_52_READ)

    #expect(answer.isEmpty)
  }

  @Test func unsafePasteKeepsItsText() {
    let answer = GhosttyRuntime.confirmedClipboardText("ls\nrm x", for: GHOSTTY_CLIPBOARD_REQUEST_PASTE)

    #expect(answer == "ls\nrm x")
  }
}
