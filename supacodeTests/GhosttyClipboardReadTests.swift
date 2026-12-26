import GhosttyKit
import Testing

@testable import supacode

struct GhosttyClipboardReadTests {
  @Test(arguments: [
    GHOSTTY_CLIPBOARD_REQUEST_OSC_52_READ, GHOSTTY_CLIPBOARD_REQUEST_KITTY_READ,
    GHOSTTY_CLIPBOARD_REQUEST_KITTY_WRITE,
  ])
  func aProgramsOwnAccessIsDenied(request: ghostty_clipboard_request_e) {
    #expect(GhosttyRuntime.isDenied(request))
  }

  @Test func anUnsafePasteGoesThrough() {
    #expect(!GhosttyRuntime.isDenied(GHOSTTY_CLIPBOARD_REQUEST_PASTE))
  }
}
