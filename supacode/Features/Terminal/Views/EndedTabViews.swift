import AppKit
import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// The line below a terminal whose program ended, read from the content so that only this leaf follows it.
struct PaneEndingLine: View {
  let tab: TabItem
  let store: StoreOf<LayoutFeature>
  let runtime: ContentRuntime
  let services: PaneRenderServices?

  @Environment(\.kitMetrics) private var metrics

  var body: some View {
    if let ending = runtime.content(for: tab.content.id)?.chrome?.ending {
      Group {
        if case .connectionLost(let since) = ending {
          TimelineView(.periodic(from: since, by: 60)) { context in
            message(ending, now: context.date)
          }
        } else {
          message(ending, now: .now)
        }
      }
      .padding([.horizontal, .bottom], metrics.space2)
    }
  }

  private func message(_ ending: TabEnding, now: Date) -> some View {
    KitMessage(ending.title, note: ending.detail(now: now), mark: .status(ending.status), isInline: true) {
      if services?.canRunAgain(tab.id) == true {
        KitButton("Run Again", icon: .run, help: "Run this script again") {
          services?.runScriptAgain(in: tab.id)
        }
      } else if !tab.isLocked {
        KitButton("Restart", icon: .refresh, help: "Reconnect this tab, or start a new shell if its session ended") {
          services?.restartEndedTab(tab.id)
        }
      }
      PaneCloseTabButton(tab: tab, kind: .plain, store: store)
    }
  }
}

/// Stands in for a terminal that did not come back.
struct UnavailableTabView: View {
  let tab: TabItem
  let isPaneFocused: Bool
  let store: StoreOf<LayoutFeature>

  @FocusState private var hasKeyboard: Bool

  var body: some View {
    KitEmptyState("Could not reconnect", text: "The session may still be running.", icon: .offline) {
      KitButton("Retry", kind: .primary, icon: .refresh, key: "↩", action: retry)
      PaneCloseTabButton(tab: tab, kind: .regular, store: store)
    }
    .focusable()
    .focusEffectDisabled()
    .focused($hasKeyboard)
    .onKeyPress(.return) {
      retry()
      return .handled
    }
    .onAppear {
      // Only a keyboard nothing else holds.
      if isPaneFocused, NSApp.keyWindow?.firstResponder is NSWindow { hasKeyboard = true }
    }
  }

  private func retry() {
    store.send(.selectTab(id: tab.id))
    store.send(.wakeTab(id: tab.id))
  }
}

private struct PaneCloseTabButton: View {
  let tab: TabItem
  let kind: KitButtonKind
  let store: StoreOf<LayoutFeature>

  var body: some View {
    KitButton("Close Tab", kind: kind, key: AppShortcuts.closeTab.display) {
      store.send(.contentRequestedClose(content: tab.content.id, scope: .tab))
    }
  }
}
