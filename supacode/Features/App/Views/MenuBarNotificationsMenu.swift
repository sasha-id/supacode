import AppKit
import ComposableArchitecture
import SupacodeSettingsFeature
import SupacodeSettingsShared
import SwiftUI

private let menuBarLogger = SupaLogger("MenuBar")

/// The panel under the menu bar's place: the agents that need you or failed, one line for the rest, then the app's
/// commands. A window rather than a native menu, so that a question fits below its agent.
struct MenuBarNotificationsMenu: View {
  @Environment(\.openWindow) private var openWindow
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let store: StoreOf<AppFeature>

  var body: some View {
    let list = store.repositories.agentList
    VStack(alignment: .leading, spacing: 0) {
      if list.isCalm {
        Text(list.hasAgents ? "Nothing needs you" : "No agent is running")
          .kitFont(.body, weight: .semibold)
          .padding([.horizontal, .top], metrics.space2)
      } else {
        MenuBarAgentList(store: store, list: list, onOpen: open)
      }
      if let rest = list.restText {
        Text(rest)
          .foregroundStyle(theme.text2)
          .padding(.horizontal, metrics.space2)
          .padding(.top, metrics.scaled(list.isCalm ? 2 : 9))
          .padding(.bottom, metrics.scaled(6))
      }
      KitMenuDivider()
      KitMenuRow("Mark Finished as Read") {
        dismissMenuBarExtra()
        store.send(.repositories(.agentStatus(.markAllFinishedRead)))
      }
      .disabled(list.finished.isEmpty)
      KitMenuRow("Show Main Window") {
        showMainWindow()
      }
      KitMenuRow(
        "Settings…",
        key: AppShortcuts.openSettings.effective(from: store.settings.shortcutOverrides)?.keyboardShortcut.kitHint
      ) {
        dismissMenuBarExtra()
        store.send(.settings(.openTapped))
        openWindow(id: WindowID.settings)
        NSApplication.shared.activate()
      }
      KitMenuDivider()
      KitMenuRow("Quit Supacode", key: "⌘Q") {
        // The quit confirmation is an alert hosted by the main window, so it
        // needs one on screen before it can be answered.
        showMainWindow()
        store.send(.requestQuit)
      }
    }
    .kitFont(.body)
    .foregroundStyle(theme.text)
    .padding(metrics.space1)
    .frame(width: metrics.scaled(344))
    .background(theme.raised)
  }

  private func open(_ entry: AgentList.Entry) {
    showMainWindow()
    store.send(.repositories(.agentStatus(.show(worktreeID: entry.worktreeID, surfaceID: entry.surfaceID))))
  }

  /// `openWindow` re-creates the scene the user closed, which `surfaceMainWindow()`
  /// cannot do (and it reports success after raising any other window, so it
  /// can't gate this either). Surfacing afterwards deminiaturizes it.
  private func showMainWindow() {
    dismissMenuBarExtra()
    openWindow(id: WindowID.main)
    NSApplication.shared.surfaceMainWindow()
  }

  /// Selecting anything must dismiss the whole menu bar extra, not just its
  /// panel: closing the panel window directly leaves the status item stuck
  /// highlighted, so the next click only deselects it. Clicking the status
  /// button toggles the extra off through the system, which closes the panel
  /// and clears the highlight together.
  private func dismissMenuBarExtra() {
    guard let button = Self.statusBarButton() else {
      // Defense in depth: if a future OS moves the status item out of reach the
      // panel would silently stay open on every selection, so make it loud.
      menuBarLogger.warning("Status item button not found; panel stays open on selection.")
      return
    }
    button.performClick(nil)
  }

  /// The menu bar extra's `NSStatusBarButton`, found by walking the app's
  /// windows. SwiftUI's `MenuBarExtra` never exposes its status item.
  private static func statusBarButton() -> NSStatusBarButton? {
    for window in NSApp.windows {
      if let button = statusBarButton(in: window.contentView) { return button }
    }
    return nil
  }

  private static func statusBarButton(in view: NSView?) -> NSStatusBarButton? {
    guard let view else { return nil }
    if let button = view as? NSStatusBarButton { return button }
    for subview in view.subviews {
      if let button = statusBarButton(in: subview) { return button }
    }
    return nil
  }
}

/// The agents, which scroll once they outgrow the screen, so the commands below stay in reach.
private struct MenuBarAgentList: View {
  @Environment(\.kitTheme) private var theme
  let store: StoreOf<AppFeature>
  let list: AgentList
  let onOpen: (AgentList.Entry) -> Void
  // The menu bar window proposes no height, so the list must carry an explicit
  // one: the rows' natural height until it hits the cap, then scroll. `nil`
  // (before the first measurement) falls back to the cap so rows always render
  // rather than collapsing to zero.
  @State private var contentHeight: CGFloat?

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
        group("Needs you", list.needsYou)
        group("Failed", list.failed)
      }
      .onGeometryChange(for: CGFloat.self, of: \.size.height) { contentHeight = $0 }
    }
    .kitScrollLine()
    .frame(height: min(contentHeight ?? .infinity, Self.maxHeight))
    // No rubber-banding while everything fits.
    .scrollBounceBehavior(.basedOnSize)
  }

  @ViewBuilder private func group(_ title: String, _ entries: [AgentList.Entry]) -> some View {
    if !entries.isEmpty {
      Section {
        ForEach(entries) { entry in
          let layout = entry.hasSiblings ? store.terminals.layouts[id: entry.worktreeID]?.layout : nil
          AgentListRow(entry: entry, tab: layout?.place(of: ContentID(rawValue: entry.surfaceID))) { onOpen(entry) }
        }
      } header: {
        KitHeading(title, count: entries.count, isOpaque: false).background(theme.raised)
      }
    }
  }

  /// Leaves the commands and a margin below the menu bar on screen.
  private static var maxHeight: CGFloat {
    let visibleHeight = NSScreen.main?.visibleFrame.height ?? 800
    return max(160, visibleHeight - 220)
  }
}

/// Status item label: the app icon's "SC" monogram plus the number in the Dock. A
/// status item renders only an image and text, so the count is text, not a
/// badge; the glyph is template-rendered so it tints to the menu bar.
struct MenuBarNotificationsLabel: View {
  let unreadCount: Int

  var body: some View {
    Label {
      Text(unreadCount > 0 ? "\(unreadCount)" : "")
        .monospacedDigit()
    } icon: {
      Image("MenuBarSC")
        .renderingMode(.template)
        .resizable()
        .aspectRatio(contentMode: .fit)
        .frame(maxHeight: .infinity)
    }
    .labelStyle(.titleAndIcon)
    .accessibilityLabel(
      unreadCount > 0
        ? "Supacode, \(unreadCount) \(unreadCount == 1 ? "agent needs" : "agents need") you or failed"
        : "Supacode"
    )
  }
}
