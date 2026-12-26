import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

public struct NotificationsSettingsView: View {
  public static let searchEntries: [SettingsSearchEntry] = [
    entry("alertChoice", "Alert me with", ["notifications", "banner", "sound", "mute", "permission"]),
    entry("notificationSound", "Sound", ["chime", "volume", "play"]),
    entry(
      "muteNotificationsForActiveSurface", "Stay quiet for the terminal I am looking at", ["mute", "active", "focus"]),
    entry("richAgentNotificationsEnabled", "Show the agent’s last message", ["rich", "text", "question", "preview"]),
    entry("testAlert", "Try it", ["test alert", "send"]),
    entry("inAppNotificationsEnabled", "Keep a list of unread notifications", ["bell", "badge", "inbox", "dock"]),
    entry(
      "showAgentsThatNeedYouAtTop", "Show agents that need you at the top of the sidebar",
      ["order", "sort", "first", "failed", "unread", "worktrees"]),
  ]

  private static func entry(_ id: String, _ title: String, _ words: [String]) -> SettingsSearchEntry {
    SettingsSearchEntry(id: id, title: title, words: words, section: .notifications)
  }

  @Environment(\.appearsActive) private var appearsActive
  @Environment(\.kitMetrics) private var metrics
  @Bindable var store: StoreOf<SettingsFeature>

  public init(store: StoreOf<SettingsFeature>) {
    self.store = store
  }

  public var body: some View {
    SettingsPage {
      if store.alertChoice == .notifications, store.areNotificationsBlocked { blocked }
      alerts
      KitSettingsSection("Unread list") {
        SettingsSwitchRow(
          label: "Keep a list of unread notifications", id: "inAppNotificationsEnabled",
          note: "Off: the bell stays empty and nothing is marked as unread.", isOn: $store.inAppNotificationsEnabled)
        SettingsSwitchRow(
          label: "Show agents that need you at the top of the sidebar", id: "showAgentsThatNeedYouAtTop",
          note: "Also agents that failed. Off: their worktrees stay in their normal place.",
          isOn: $store.showAgentsThatNeedYouAtTop)
      }
    }
    // Also after he was in System Settings.
    .onChange(of: appearsActive, initial: true) {
      if appearsActive { store.send(.notificationPermissionCheckRequested) }
    }
  }

  private var blocked: some View {
    KitMessage(
      store.notificationSound == .never
        ? "macOS blocks notifications." : "macOS blocks notifications. Supacode plays a sound instead.",
      mark: .icon(.mute), isInline: true
    ) {
      KitButton("Open Settings", help: "Open System Settings") { store.send(.notificationSettingsTapped) }
    }
    .padding(.top, metrics.space3)
  }

  private var alerts: some View {
    let choice = store.alertChoice
    return KitSettingsSection("Alerts") {
      SettingsRow("Alert me with", id: "alertChoice") {
        KitSegmented(
          "Alert me with", selection: $store.alertChoice, options: SettingsFeature.AlertChoice.allCases, title: \.title)
      }
      SettingsRow(
        "Sound", id: "notificationSound",
        note: choice == .notifications ? "Only when macOS blocks notifications." : nil
      ) {
        KitPopup("Sound", value: Self.title(of: store.notificationSound)) {
          Picker("Sound", selection: $store.notificationSound) {
            if choice == .notifications { Text(Self.title(of: .never)).tag(NotificationSound.never) }
            ForEach(NotificationSound.systemCases + [.supacodeClassic]) { Text(Self.title(of: $0)).tag($0) }
          }
          .pickerStyle(.inline)
          .labelsHidden()
        }
        KitToolButton(.sound, label: "Play") { store.send(.playSoundTapped) }
          .disabled(store.notificationSound == .never)
      }
      .disabled(choice == .nothing)
      SettingsSwitchRow(
        label: "Stay quiet for the terminal I am looking at", id: "muteNotificationsForActiveSurface",
        isOn: $store.muteNotificationsForActiveSurface
      )
      .disabled(choice == .nothing)
      SettingsSwitchRow(
        label: "Show the agent’s last message", id: "richAgentNotificationsEnabled",
        note: "Off: only the agent, the worktree and its state.", isOn: $store.richAgentNotificationsEnabled)
      SettingsRow("Try it", id: "testAlert") {
        KitButton("Send Test Alert") { store.send(.testAlertTapped) }.disabled(choice == .nothing)
      }
    }
  }

  private static func title(of sound: NotificationSound) -> String {
    sound == .never ? "None" : sound.displayName
  }
}

extension SettingsFeature.AlertChoice {
  var title: String {
    switch self {
    case .notifications: "macOS Notifications"
    case .sound: "Sound Only"
    case .nothing: "Nothing"
    }
  }
}
