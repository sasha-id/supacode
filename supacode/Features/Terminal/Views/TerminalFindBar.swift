import AppKit
import Sharing
import SupacodeSettingsShared
import SwiftUI

/// A terminal's find bar, exposed to the layout as an opaque
/// `TabContentToolbar`. Reads the surface's own search state, so the bar shows
/// only while a search is active and stays scoped to that one surface.
@MainActor
@Observable
final class TerminalSearchToolbar: TabContentToolbar {
  let contentID: ContentID
  // Weak: `TerminalContent` is the sole owner of the surface. Set on session
  // start, cleared on hibernate/teardown so a dropped surface hides the bar.
  weak var surfaceView: GhosttySurfaceView?

  init(contentID: ContentID) {
    self.contentID = contentID
  }

  var view: AnyView? {
    guard let surfaceView else { return nil }
    // Pinned to the content id so a tab switch builds a new field instead of
    // handing the previous tab's field, and its keyboard focus, to this one.
    return AnyView(TerminalFindBarSlot(surfaceView: surfaceView).id(contentID))
  }
}

/// A stable slot that observes the surface's search state and shows the bar only
/// while a search is active. Reading `search` in a real view body (rather than a
/// computed property on the toolbar) keeps the appearance reactive: the bar
/// shows the instant the state changes, not only on the next remount.
private struct TerminalFindBarSlot: View {
  let surfaceView: GhosttySurfaceView

  var body: some View {
    if let search = surfaceView.bridge.state.search {
      TerminalFindBar(surfaceView: surfaceView, search: search)
    }
  }
}

/// The find bar floating over the top trailing corner of a terminal: the text,
/// how many matches there are, a step to either side and Close. Holds no search
/// state of its own.
struct TerminalFindBar: View {
  let surfaceView: GhosttySurfaceView
  let search: GhosttySurfaceSearch
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  @Shared(.settingsFile) private var settingsFile
  @State private var isFocused = false

  var body: some View {
    // Until the new text is searched for, the count is that of the old one.
    let total = search.pendingSearch == nil ? search.total : nil
    let hasNothing = search.needle.isEmpty || total == 0
    HStack(spacing: metrics.scaled(2)) {
      searchField(total: total).padding(.trailing, metrics.scaled(3))
      // Matches count from the newest, so the next one is older and stands above.
      Group {
        KitToolButton(.up, label: "Next match", key: display(AppShortcuts.findNext)) { search.navigate(.next) }
        KitToolButton(.down, label: "Previous match", key: display(AppShortcuts.findPrevious)) {
          search.navigate(.previous)
        }
      }
      .disabled(hasNothing)
      .opacity(hasNothing ? 0.4 : 1)
      KitToolButton(.close, label: "Close", key: "Esc", action: close)
    }
    .padding(metrics.scaled(5))
    // A narrow pane takes the rest from the field.
    .frame(maxWidth: metrics.scaled(330))
    .kitSurface(.message)
    .padding(.top, metrics.scaled(6))
    .padding(.trailing, metrics.space3)
    .padding([.leading, .bottom], metrics.space2)
  }

  private func searchField(total: Int?) -> some View {
    HStack(spacing: metrics.scaled(7)) {
      KitIcon(.search).foregroundStyle(theme.text2)
      GhosttySearchField(
        surfaceView: surfaceView,
        search: search,
        needle: search.needle,
        wantsFocus: search.wantsFocus,
        look: .init(size: metrics.scaled(12), text: theme.text, placeholder: theme.text2),
        onFocusChange: { isFocused = $0 },
        onEscape: { close() }
      )
      .frame(minWidth: 30)
      if let words = Self.words(needle: search.needle, selected: search.selected, total: total) {
        Text(words).monospacedDigit().foregroundStyle(theme.text2).lineLimit(1).layoutPriority(1)
      }
    }
    .kitField(isFocused: isFocused)
  }

  /// "3 of 16"; nothing until there is a count for this text.
  static func words(needle: String, selected: Int?, total: Int?) -> String? {
    guard !needle.isEmpty, let total else { return nil }
    guard total > 0 else { return "No results" }
    guard let selected else { return total == 1 ? "1 match" : "\(total) matches" }
    let place = "\(selected + 1) of \(total)"
    return total > 1 && selected + 1 == total ? "Last match, \(place)" : place
  }

  private func display(_ shortcut: AppShortcut) -> String? {
    shortcut.effective(from: settingsFile.global.shortcutOverrides)?.display
  }

  private func close() {
    search.end()
    surfaceView.requestFocus()
  }
}

/// The find bar's text field. Taking the keyboard makes its pane the focused
/// one, so the menu's Find, Close, and split commands act on the terminal the
/// user is searching.
final class FindTextField: NSTextField {
  weak var surfaceView: GhosttySurfaceView?
  var search: GhosttySurfaceSearch?
  var onFocusChange: ((Bool) -> Void)?

  /// Without a window nothing is lost: arriving in one asks again.
  func takeKeyboardIfWanted() {
    guard let search, search.wantsFocus, let window else { return }
    search.wantsFocus = false
    window.makeFirstResponder(self)
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    // Deferred: taking the keyboard changes state, and SwiftUI is drawing.
    Task { takeKeyboardIfWanted() }
  }

  override func becomeFirstResponder() -> Bool {
    guard super.becomeFirstResponder() else { return false }
    surfaceView?.onFocusChange?(true)
    onFocusChange?(true)
    return true
  }
}

extension GhosttySurfaceView {
  /// Whether focus that follows a selection or a window may move the keyboard
  /// here. `isLate` is one that comes some time after what the person did: it
  /// never takes the keyboard out of a text field, which may have opened since.
  /// A find bar goes with its terminal: this one's keeps the keyboard, another's
  /// gives it up. A click into the terminal and `requestFocus()` do not ask.
  func mayTakeKeyboard(isLate: Bool) -> Bool {
    // While a text field is in use the first responder is its editor.
    guard let editor = window?.firstResponder as? NSTextView, editor.isEditable else { return true }
    if let find = editor.delegate as? FindTextField { return find.surfaceView !== self }
    return !isLate
  }
}

/// An `NSTextField` that reports edits, submits on Return (Shift-Return goes
/// backward), and closes on Escape, so the terminal's find bar behaves like a
/// native one.
private struct GhosttySearchField: NSViewRepresentable {
  let surfaceView: GhosttySurfaceView
  let search: GhosttySurfaceSearch
  let needle: String
  let wantsFocus: Bool
  let look: Look
  let onFocusChange: (Bool) -> Void
  let onEscape: () -> Void

  struct Look: Equatable {
    let size: CGFloat
    let text: Color
    let placeholder: Color
  }

  func makeCoordinator() -> Coordinator {
    Coordinator(search: search, onEscape: onEscape)
  }

  func makeNSView(context: Context) -> FindTextField {
    let field = FindTextField()
    field.delegate = context.coordinator
    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.usesSingleLineMode = true
    field.lineBreakMode = .byTruncatingTail
    field.cell?.isScrollable = true
    return field
  }

  func updateNSView(_ field: FindTextField, context: Context) {
    context.coordinator.search = search
    context.coordinator.onEscape = onEscape
    field.surfaceView = surfaceView
    field.search = search
    field.onFocusChange = onFocusChange
    // Not at every typed letter.
    if context.coordinator.look != look {
      context.coordinator.look = look
      let font = NSFont.systemFont(ofSize: look.size)
      field.font = font
      field.textColor = NSColor(look.text)
      field.placeholderAttributedString = NSAttributedString(
        string: "Find", attributes: [.font: font, .foregroundColor: NSColor(look.placeholder)])
    }
    // Never replace text an input method is still composing.
    if field.stringValue != needle, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
      field.stringValue = needle
    }
    // The first time the field has no window yet and takes the keyboard on its arrival there.
    if wantsFocus { Task { field.takeKeyboardIfWanted() } }
  }

  final class Coordinator: NSObject, NSTextFieldDelegate {
    var search: GhosttySurfaceSearch
    var onEscape: () -> Void
    var look: Look?

    init(search: GhosttySurfaceSearch, onEscape: @escaping () -> Void) {
      self.search = search
      self.onEscape = onEscape
    }

    func controlTextDidChange(_ obj: Notification) {
      guard let field = obj.object as? NSTextField else { return }
      search.search(for: field.stringValue)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
      (obj.object as? FindTextField)?.onFocusChange?(false)
    }

    // The field editor consumes keyDown, so Return and Escape reach us as
    // editing commands instead. Shift is read from the live event so
    // Shift-Return searches backward.
    func control(
      _ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector
    ) -> Bool {
      switch commandSelector {
      case #selector(NSResponder.insertNewline(_:)),
        #selector(NSResponder.insertLineBreak(_:)),
        #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
        search.navigate(NSApp.currentEvent?.modifierFlags.contains(.shift) == true ? .previous : .next)
        return true
      case #selector(NSResponder.cancelOperation(_:)):
        onEscape()
        return true
      default:
        return false
      }
    }
  }
}
