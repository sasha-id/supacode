import AppKit
import ComposableArchitecture
import Sharing
import SupacodeSettingsShared
import SwiftUI

extension NSEvent {
  /// `isARepeat` raises on anything but a key event, and a menu action reads the current
  /// event, which is a mouse event when the item is clicked. Gate on the type first.
  var isAutoRepeatKeyDown: Bool {
    type == .keyDown && isARepeat
  }
}

/// Floating key panel that hosts the command palette. Living in its own window
/// keeps the main window's first responder untouched, so dismissing the palette
/// returns keyboard focus to the terminal via the normal key-window sync (no
/// manual focus restore needed). The window itself is clear and keeps its size;
/// the surface in it brings its own ground, border and shadow, and may shrink.
final class CommandPalettePanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

  init() {
    super.init(
      contentRect: .zero,
      styleMask: [.nonactivatingPanel, .borderless],
      backing: .buffered,
      defer: true
    )
    isFloatingPanel = true
    level = .floating
    isMovableByWindowBackground = false
    backgroundColor = .clear
    isOpaque = false
    hasShadow = false
    // Keep the palette visible when the main window is in native fullscreen.
    collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
    animationBehavior = .none
  }

  // Esc while the query field is empty routes here; forward it as a dismiss.
  override func cancelOperation(_ sender: Any?) {
    onCancel?()
  }

  var onCancel: (() -> Void)?
}

/// Background observer (mounted in `ContentView`) that owns the palette panel
/// and shows / hides it in step with `isPresented`. Mirrors `WindowChromeObserver`.
struct CommandPalettePanelHost: NSViewRepresentable {
  let store: StoreOf<CommandPaletteFeature>
  let items: CommandPaletteFeature.PanelContent
  let isPresented: Bool

  func makeNSView(context: Context) -> CommandPalettePanelHostView {
    CommandPalettePanelHostView(store: store)
  }

  func updateNSView(_ nsView: CommandPalettePanelHostView, context: Context) {
    nsView.update(
      store: store, content: items, isPresented: isPresented, theme: context.environment.kitTheme)
  }

  static func dismantleNSView(_ nsView: CommandPalettePanelHostView, coordinator: ()) {
    nsView.tearDown()
  }
}

@MainActor
final class CommandPalettePanelHostView: NSView {
  private var store: StoreOf<CommandPaletteFeature>
  private var content = CommandPaletteFeature.PanelContent.commands([])
  private var theme = KitTheme.system(.dark)
  private var panel: CommandPalettePanel?
  private var hostingView: NSHostingView<CommandPaletteOverlayView>?
  private var shade: CommandPaletteShadeView?
  private nonisolated(unsafe) var resignObserver: NSObjectProtocol?
  private nonisolated(unsafe) var keyMonitor: Any?
  /// Held, not constructed per keystroke: the shared reference is cached weakly,
  /// so a local would re-read the settings file on every key event.
  @Shared(.settingsFile) private var settingsFile

  init(store: StoreOf<CommandPaletteFeature>) {
    self.store = store
    super.init(frame: .zero)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  deinit {
    if let resignObserver {
      NotificationCenter.default.removeObserver(resignObserver)
    }
    if let keyMonitor {
      NSEvent.removeMonitor(keyMonitor)
    }
  }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func update(
    store: StoreOf<CommandPaletteFeature>, content: CommandPaletteFeature.PanelContent, isPresented: Bool,
    theme: KitTheme
  ) {
    self.theme = theme
    self.store = store
    self.content = content
    guard isPresented else {
      hidePanel()
      return
    }
    // Already shown: refresh content only, preserving the in-flight query,
    // selection, and query-field focus against a background items refresh.
    if let hostingView {
      hostingView.rootView = CommandPaletteOverlayView(store: store, content: content, theme: theme)
      return
    }
    showPanel()
  }

  func tearDown() {
    hidePanel()
    panel = nil
  }

  private func showPanel() {
    // Anchor over a key pane window; otherwise the main window hosting this
    // observer.
    guard let anchorWindow = (NSApp.keyWindow as? PaneWindow) ?? window else { return }
    let panel = self.panel ?? makePanel()
    // Fresh hosting view on every present so `CommandPaletteOverlayView.task`
    // re-runs and re-asserts first responder on the query field. The panel and
    // its observer are reused, but `orderOut` alone never re-fires the task.
    let hostingView = NSHostingView(
      rootView: CommandPaletteOverlayView(store: store, content: content, theme: theme)
    )
    // The window keeps its size while the surface in it changes.
    hostingView.sizingOptions = []
    // A light terminal theme on a dark system still needs a dark caret.
    panel.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
    panel.contentView = hostingView
    self.hostingView = hostingView
    showShade(in: anchorWindow)
    position(panel: panel, over: anchorWindow)
    if panel.parent !== anchorWindow {
      // The panel is reused; re-parent when a different window anchors it.
      panel.parent?.removeChildWindow(panel)
      anchorWindow.addChildWindow(panel, ordered: .above)
    }
    installKeyMonitorIfNeeded()
    panel.makeKeyAndOrderFront(nil)
  }

  /// Over everything in the window, its toolbar included, and clipped by the window's own corners: only the
  /// frame view can do both.
  private func showShade(in window: NSWindow) {
    guard let frameView = window.contentView?.superview else { return }
    let shade = CommandPaletteShadeView()
    shade.wantsLayer = true
    shade.layer?.backgroundColor = NSColor(theme.shade).cgColor
    shade.frame = frameView.bounds
    shade.autoresizingMask = [.width, .height]
    frameView.addSubview(shade)
    self.shade = shade
  }

  // While the palette is key it must be the sole keystroke receiver: route each
  // key-down through the panel's own shortcut handling first (its ⌘1..⌘5, arrow,
  // and ctrl navigation), then swallow anything it and the field don't consume
  // so no app-menu shortcut or window behind ever sees it.
  private func installKeyMonitorIfNeeded() {
    guard keyMonitor == nil else { return }
    keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard let self, let panel = self.panel, panel.isKeyWindow else { return event }
      if panel.performKeyEquivalent(with: event) { return nil }
      // Drive the palette's navigation / activation shortcuts (⌘1..⌘5, arrow
      // keys, ⌃P / ⌃N) here: in-view `.keyboardShortcut` buttons don't fire
      // through the panel's `performKeyEquivalent` and would stay registered
      // app-wide for the hosting view's lifetime.
      if let index = Self.paletteActivationIndex(for: event) {
        self.activatePaletteItem(at: index)
        return nil
      }
      // The palette's own shortcuts toggle it: same mode closes, the other mode
      // switches surface. Matched here because the monitor runs ahead of the main
      // menu, so the ⌘P / ⌘⇧P menu items never see the key while the panel is key.
      // Ahead of the move matcher so a shortcut rebound onto ⌃P / ⌃N still toggles,
      // but behind ⌘1..⌘5, which the rows render and must keep honoring.
      if let mode = Self.paletteToggleMode(for: event, overrides: self.settingsFile.global.shortcutOverrides) {
        // Swallow auto-repeat rather than toggling on it: a held chord would flip the
        // palette open and closed. The menu items guard the same way, because closing
        // tears this monitor down and the next repeat would reach them instead.
        if !event.isAutoRepeatKeyDown {
          self.store.send(.togglePresentInMode(mode))
        }
        return nil
      }
      // The row that offers a new worktree shows this shortcut.
      if self.store.mode == .worktreeSwitcher, self.store.switcher.newWorktreeName != nil,
        AppShortcuts.newWorktree.effective(from: self.settingsFile.global.shortcutOverrides)?.matches(event) == true
      {
        self.store.send(.activateSwitcherRow(self.store.switcher.matches.count))
        return nil
      }
      if let moveUp = Self.paletteMoveIsUp(for: event) {
        self.movePaletteSelection(up: moveUp)
        return nil
      }
      // Command chords the palette can't resolve must not leak to the app behind
      // it: route standard field editing (⌘C/⌘V/⌘X/⌘A) to the responder chain,
      // and beep on anything else.
      if event.modifierFlags.contains(.command) {
        if !Self.dispatchFieldEditingAction(for: event) {
          NSSound.beep()
        }
        return nil
      }
      // Control / option chords must not leak to app-menu key equivalents behind
      // the palette (e.g. ⌃1..⌃9 worktree selection). Hand them to the search
      // field so ⌃A/⌃E/⌥⌫ editing still works, then swallow them.
      let modifiers = Self.coreModifiers(of: event)
      if modifiers.contains(.control) || modifiers.contains(.option) {
        panel.firstResponder?.keyDown(with: event)
        return nil
      }
      return event
    }
  }

  private static func dispatchFieldEditingAction(for event: NSEvent) -> Bool {
    guard let selector = Self.fieldEditingSelector(for: event) else { return false }
    return NSApp.sendAction(selector, to: nil, from: nil)
  }

  // Modifiers that matter for shortcut matching, dropping the incidental
  // `.capsLock` / `.function` / `.numericPad` flags that keys carry so an active
  // Caps Lock (or an arrow's function flag) can't defeat an exact match.
  private static func coreModifiers(of event: NSEvent) -> NSEvent.ModifierFlags {
    event.modifierFlags.intersection([.command, .control, .option, .shift])
  }

  // Standard search-field editing chords, dispatched down the responder chain to
  // the field editor. `nil` for anything else so it beeps instead of leaking.
  private static func fieldEditingSelector(for event: NSEvent) -> Selector? {
    guard Self.coreModifiers(of: event) == .command else { return nil }
    if event.keyCode == 51 {  // Delete / backspace.
      return #selector(NSStandardKeyBindingResponding.deleteToBeginningOfLine(_:))
    }
    switch event.specialKey {
    case .leftArrow: return #selector(NSStandardKeyBindingResponding.moveToBeginningOfLine(_:))
    case .rightArrow: return #selector(NSStandardKeyBindingResponding.moveToEndOfLine(_:))
    default: break
    }
    // Lowercase: Caps Lock uppercases `charactersIgnoringModifiers`.
    switch event.charactersIgnoringModifiers?.lowercased() {
    case "x": return #selector(NSText.cut(_:))
    case "c": return #selector(NSText.copy(_:))
    case "v": return #selector(NSText.paste(_:))
    case "a": return #selector(NSText.selectAll(_:))
    default: return nil
    }
  }

  // The mode whose shortcut this event matches, honoring user rebinds. `nil` when the
  // user disabled the shortcut, so a disabled chord keeps falling through to the beep.
  private static func paletteToggleMode(
    for event: NSEvent,
    overrides: [AppShortcutID: AppShortcutOverride]
  ) -> CommandPaletteFeature.PaletteMode? {
    if AppShortcuts.worktreeSwitcher.effective(from: overrides)?.matches(event) == true {
      return .worktreeSwitcher
    }
    if AppShortcuts.commandPalette.effective(from: overrides)?.matches(event) == true {
      return .commands
    }
    return nil
  }

  private static func paletteActivationIndex(for event: NSEvent) -> Int? {
    guard Self.coreModifiers(of: event) == .command else { return nil }
    guard let characters = event.charactersIgnoringModifiers, let digit = Int(characters),
      (1...5).contains(digit)
    else {
      return nil
    }
    return digit
  }

  // `true` for up (↑ / ⌃P), `false` for down (↓ / ⌃N), `nil` otherwise.
  private static func paletteMoveIsUp(for event: NSEvent) -> Bool? {
    switch event.specialKey {
    case .upArrow: return true
    case .downArrow: return false
    default: break
    }
    guard Self.coreModifiers(of: event) == .control,
      // Lowercase: Caps Lock uppercases `charactersIgnoringModifiers`.
      let characters = event.charactersIgnoringModifiers?.lowercased()
    else {
      return nil
    }
    switch characters {
    case "p": return true
    case "n": return false
    default: return nil
    }
  }

  private func filtered(_ items: [CommandPaletteItem]) -> [CommandPaletteItem] {
    CommandPaletteFeature.filterItems(
      items: items,
      query: store.query,
      recencyByID: store.recencyByItemID,
      now: .now
    )
  }

  private func activatePaletteItem(at index: Int) {
    switch content {
    case .commands(let items):
      let filtered = filtered(items)
      guard filtered.indices.contains(index - 1) else { break }
      store.send(.activateItem(filtered[index - 1]))
      return
    case .worktrees:
      guard store.switcher.matches.indices.contains(index - 1) else { break }
      store.send(.activateSwitcherRow(index - 1))
      return
    }
    NSSound.beep()
  }

  private func movePaletteSelection(up: Bool) {
    let count =
      switch content {
      case .commands(let items): filtered(items).count
      case .worktrees: store.switcher.count
      }
    store.send(.moveSelection(up ? .upSelection : .downSelection, itemsCount: count))
  }

  private func removeKeyMonitor() {
    guard let keyMonitor else { return }
    NSEvent.removeMonitor(keyMonitor)
    self.keyMonitor = nil
  }

  private func hidePanel() {
    // Drop the hosting view so the next present builds a fresh one (re-running
    // the focus task); the panel and its observer are kept for reuse.
    removeKeyMonitor()
    hostingView = nil
    shade?.removeFromSuperview()
    shade = nil
    guard let panel else { return }
    if panel.isVisible {
      let parent = panel.parent
      parent?.removeChildWindow(panel)
      panel.orderOut(nil)
      // Reclaim key on the anchor window so its preserved first responder (and
      // the terminal-focus sync driven by `didBecomeKey`) is restored, but only
      // when the dismissal stayed inside the app and nothing else took key: if
      // the user dismissed by clicking another in-app window (e.g. Settings),
      // re-keying here would steal focus from it; if they left the app entirely
      // (Cmd-Tab, another app), `keyWindow` is also nil, so the `isActive` guard
      // avoids yanking focus back from the app they switched to. A closed pane
      // window can no longer take key; fall back to the host's own window.
      let reclaim = (parent?.isVisible == true ? parent : nil) ?? window
      if NSApp.isActive, NSApp.keyWindow == nil, let reclaim {
        reclaim.makeKey()
      }
    }
    // Release the content tree, not just our reference: a retained NSHostingView
    // keeps any SwiftUI keyboard shortcuts registered app-wide even while the
    // panel is ordered out, stealing those keys from the rest of the app.
    panel.contentView = nil
  }

  private func makePanel() -> CommandPalettePanel {
    let panel = CommandPalettePanel()
    panel.onCancel = { [weak self] in self?.dismiss() }
    resignObserver = NotificationCenter.default.addObserver(
      forName: NSWindow.didResignKeyNotification,
      object: panel,
      queue: .main
    ) { [weak self] _ in
      Task { @MainActor [weak self] in self?.dismiss() }
    }
    self.panel = panel
    return panel
  }

  // Click-away / Esc close the palette through the store so the reducer clears
  // its transient state; guarded so ordering the panel out doesn't re-fire.
  private func dismiss() {
    guard store.isPresented else { return }
    store.send(.setPresented(false))
  }

  private func position(panel: CommandPalettePanel, over window: NSWindow) {
    let margin = CommandPaletteOverlayView.margin
    let metrics = KitMetrics(scale: settingsFile.global.chromeTextSize.scale)
    let width = metrics.scaled(WorktreeSwitcherView.width)
    let height = WorktreeSwitcherView.height(metrics)
    var left = (window.frame.midX - width / 2).rounded()
    var top = window.frame.maxY - 112
    // All of it stays on the screen; on one too small, its left and top do.
    if let screen = window.screen?.visibleFrame {
      left = max(min(left, screen.maxX - width), screen.minX)
      top = min(max(top, screen.minY + height), screen.maxY)
    }
    panel.setFrame(
      NSRect(x: left, y: top - height, width: width, height: height).insetBy(dx: -margin, dy: -margin),
      display: false)
  }
}

/// Dims the window and lets every click through; the first one closes the palette.
private final class CommandPaletteShadeView: NSView {
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
