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

/// A native-styled find bar floating over the top trailing corner of a terminal
/// tab: a search field with a match count and inline clear, previous/next
/// navigation, and a Done control. Holds no search state of its own.
struct TerminalFindBar: View {
  let surfaceView: GhosttySurfaceView
  let search: GhosttySurfaceSearch
  @Shared(.settingsFile) private var settingsFile

  // One height for the field and the controls so nothing sits taller than a
  // small bordered button.
  private let controlHeight: CGFloat = 22

  var body: some View {
    HStack(spacing: 8) {
      searchField

      ControlGroup {
        Button {
          search.navigate(.previous)
        } label: {
          Label("Find Previous", systemImage: "chevron.left")
        }
        .help("Find Previous\(shortcutSuffix(for: AppShortcuts.findPrevious))")

        Button {
          search.navigate(.next)
        } label: {
          Label("Find Next", systemImage: "chevron.right")
        }
        .help("Find Next\(shortcutSuffix(for: AppShortcuts.findNext))")
      }
      .controlGroupStyle(.navigation)
      .fixedSize()

      Button("Done") {
        close()
      }
      .buttonStyle(.bordered)
      .fixedSize()
      .help("Hide the find bar (esc)")
    }
    .controlSize(.small)
    .padding(.horizontal, 8)
    .padding(.vertical, 6)
    // Small, as it covers the row Ghostty scrolls a match to; a narrow pane
    // takes the rest from the field.
    .frame(maxWidth: 300)
    .background {
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .fill(.bar)
        .shadow(radius: 4)
    }
    .padding(8)
  }

  /// The rounded search field: magnifier, editable needle, match count, and an
  /// inline clear. A fixed height keeps it level with the bar's controls.
  private var searchField: some View {
    HStack(spacing: 4) {
      Image(systemName: "magnifyingglass")
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)

      GhosttySearchField(
        surfaceView: surfaceView,
        search: search,
        needle: search.needle,
        wantsFocus: search.wantsFocus,
        onEscape: { close() }
      )
      .frame(minWidth: 30)

      FindMatchLabel(text: Self.matchCountText(selected: search.selected, total: search.total))

      Button {
        search.search(for: "")
        search.wantsFocus = true
      } label: {
        Image(systemName: "xmark.circle.fill")
          .accessibilityHidden(true)
      }
      .buttonStyle(.borderless)
      .foregroundStyle(.secondary)
      .help("Clear the search")
      .accessibilityLabel("Clear the search")
      .opacity(search.needle.isEmpty ? 0 : 1)
      .disabled(search.needle.isEmpty)
    }
    .padding(.horizontal, 6)
    .frame(height: controlHeight)
    .background(
      RoundedRectangle(cornerRadius: 6, style: .continuous)
        .fill(Color(nsColor: .textBackgroundColor))
    )
  }

  /// The count shown inside the field: "selected/total" once a match is
  /// current, "-/total" while total is known but none is selected, else nil.
  static func matchCountText(selected: Int?, total: Int?) -> String? {
    if let selected, let total {
      return "\(selected + 1)/\(total)"
    }
    guard let total else { return nil }
    return "-/\(total)"
  }

  private func shortcutSuffix(for shortcut: AppShortcut) -> String {
    guard let effective = shortcut.effective(from: settingsFile.global.shortcutOverrides) else { return "" }
    return " (\(effective.display))"
  }

  private func close() {
    search.end()
    surfaceView.requestFocus()
  }
}

/// The match count rendered inside the search field; the needle gives
/// way to it when space is short.
private struct FindMatchLabel: View {
  let text: String?

  var body: some View {
    Text(text ?? "")
      .font(.caption.monospacedDigit())
      .lineLimit(1)
      .layoutPriority(1)
      .foregroundStyle(.secondary)
      .accessibilityLabel(text.map { "\($0) matches" } ?? "")
  }
}

/// The find bar's text field. Taking the keyboard makes its pane the focused
/// one, so the menu's Find, Close, and split commands act on the terminal the
/// user is searching.
final class FindTextField: NSTextField {
  weak var surfaceView: GhosttySurfaceView?

  /// Whether the keyboard is in the find bar of `surfaceView`; while it is, the
  /// window's first responder is the field editor, not the field.
  static func isEditing(for surfaceView: GhosttySurfaceView) -> Bool {
    let editor = surfaceView.window?.firstResponder as? NSTextView
    return (editor?.delegate as? FindTextField)?.surfaceView === surfaceView
  }

  override func becomeFirstResponder() -> Bool {
    guard super.becomeFirstResponder() else { return false }
    surfaceView?.onFocusChange?(true)
    return true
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
  let onEscape: () -> Void

  func makeCoordinator() -> Coordinator {
    Coordinator(search: search, onEscape: onEscape)
  }

  func makeNSView(context: Context) -> FindTextField {
    let field = FindTextField()
    field.delegate = context.coordinator
    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.placeholderString = "Search"
    field.usesSingleLineMode = true
    field.lineBreakMode = .byTruncatingTail
    field.cell?.isScrollable = true
    field.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    return field
  }

  func updateNSView(_ field: FindTextField, context: Context) {
    context.coordinator.search = search
    context.coordinator.onEscape = onEscape
    field.surfaceView = surfaceView
    // Never replace text an input method is still composing.
    if field.stringValue != needle, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
      field.stringValue = needle
    }
    guard wantsFocus else { return }
    // Deferred: on the first update the field has no window yet.
    Task { [search] in
      guard search.wantsFocus, let window = field.window else { return }
      search.wantsFocus = false
      window.makeFirstResponder(field)
    }
  }

  final class Coordinator: NSObject, NSTextFieldDelegate {
    var search: GhosttySurfaceSearch
    var onEscape: () -> Void

    init(search: GhosttySurfaceSearch, onEscape: @escaping () -> Void) {
      self.search = search
      self.onEscape = onEscape
    }

    func controlTextDidChange(_ obj: Notification) {
      guard let field = obj.object as? NSTextField else { return }
      search.search(for: field.stringValue)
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
