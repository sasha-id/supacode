import AppKit
import GhosttyKit
import Sharing
import SupacodeSettingsShared
import SwiftUI

/// What the right-click menu can do where the terminal is now.
struct TerminalMenuPlace: Equatable {
  var isZoomed = false
  var canSplit = true
  var canZoom = false
  var canRename = true
}

extension GhosttySurfaceView {
  /// Every item acts on the clicked terminal, not on whichever one is first responder.
  func makeContextMenu(hasSelection: Bool) -> NSMenu {
    @Shared(.settingsFile) var settingsFile
    let overrides = settingsFile.global.shortcutOverrides
    let place = menuPlace()
    let menu = NSMenu()
    menu.autoenablesItems = false
    func add(_ title: String, _ action: Selector, _ shortcut: KeyboardShortcut?, isEnabled: Bool = true) {
      let key = shortcut.map { String($0.key.character) } ?? ""
      let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
      item.keyEquivalentModifierMask = shortcut?.modifiers.appKit ?? []
      item.target = self
      item.isEnabled = isEnabled
    }
    func addShortcut(_ title: String, _ action: Selector, _ shortcut: AppShortcut, isEnabled: Bool = true) {
      add(title, action, shortcut.effective(from: overrides)?.keyboardShortcut, isEnabled: isEnabled)
    }
    if hasSelection {
      add("Copy", #selector(copy(_:)), KeyboardShortcut("c"))
    }
    let takesInput = bridge.state.readOnly != GHOSTTY_READONLY_ON && bridge.state.childExitCode == nil
    add("Paste", #selector(paste(_:)), KeyboardShortcut("v"), isEnabled: takesInput)
    addShortcut("Find…", #selector(startSearch(_:)), AppShortcuts.startSearch)
    menu.addItem(.separator())
    if place.isZoomed {
      addShortcut("Exit Zoom", #selector(toggleZoom(_:)), AppShortcuts.toggleSplitZoom)
    } else {
      addShortcut("Split Right", #selector(splitRight(_:)), AppShortcuts.splitRight, isEnabled: place.canSplit)
      addShortcut("Split Down", #selector(splitDown(_:)), AppShortcuts.splitDown, isEnabled: place.canSplit)
      addShortcut("Zoom Pane", #selector(toggleZoom(_:)), AppShortcuts.toggleSplitZoom, isEnabled: place.canZoom)
    }
    menu.addItem(.separator())
    addShortcut("Rename Tab…", #selector(changeTitle(_:)), AppShortcuts.renameTab, isEnabled: place.canRename)
    add("Reset Terminal", #selector(resetTerminal(_:)), nil)
    return menu
  }

  @objc fileprivate func startSearch(_ sender: Any?) {
    performBindingAction("start_search")
  }

  @objc fileprivate func splitRight(_ sender: Any?) {
    onSplitMenuSelection?(.right)
  }

  @objc fileprivate func splitDown(_ sender: Any?) {
    onSplitMenuSelection?(.down)
  }

  @objc fileprivate func toggleZoom(_ sender: Any?) {
    onToggleZoomMenuSelection?()
  }
}

extension EventModifiers {
  fileprivate var appKit: NSEvent.ModifierFlags {
    var flags: NSEvent.ModifierFlags = []
    if contains(.command) { flags.insert(.command) }
    if contains(.shift) { flags.insert(.shift) }
    if contains(.option) { flags.insert(.option) }
    if contains(.control) { flags.insert(.control) }
    return flags
  }
}
