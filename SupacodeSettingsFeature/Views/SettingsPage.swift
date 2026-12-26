import SupacodeSettingsShared
import SwiftUI

extension EnvironmentValues {
  /// The `SettingsSearchEntry.id` of the row a search led to.
  @Entry public var markedSettingID: String?
}

/// The scrolling content of a page, made of `KitSettingsSection`s. Goes to the row a search led to.
public struct SettingsPage<Content: View>: View {
  @Environment(\.kitMetrics) private var metrics
  @Environment(\.markedSettingID) private var markedSettingID
  private let content: Content

  public init(@ViewBuilder content: () -> Content) { self.content = content() }

  public var body: some View {
    ScrollViewReader { proxy in
      ScrollView {
        VStack(alignment: .leading, spacing: 0) { content }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, metrics.scaled(28))
          .padding(.bottom, metrics.space5)
      }
      .kitScrollLine()
      .onChange(of: markedSettingID, initial: true) {
        if let markedSettingID { proxy.scrollTo(markedSettingID, anchor: .center) }
      }
    }
  }
}

/// A `KitSettingsRow` that search can find and mark. `id` is that of its `SettingsSearchEntry`.
public struct SettingsRow<Control: View>: View {
  @Environment(\.markedSettingID) private var markedSettingID
  private let settingID: String
  private let label: String
  private let note: String?
  private let error: String?
  private let control: Control

  public init(
    _ label: String, id: String, note: String? = nil, error: String? = nil,
    @ViewBuilder control: () -> Control
  ) {
    self.label = label
    settingID = id
    self.note = note
    self.error = error
    self.control = control()
  }

  public var body: some View {
    KitSettingsRow(label, note: note, error: error, isMarked: markedSettingID == settingID) { control }
      .id(settingID)
  }
}

/// A row with a switch.
struct SettingsSwitchRow: View {
  let label: String
  let id: String
  var note: String?
  @Binding var isOn: Bool

  var body: some View {
    SettingsRow(label, id: id, note: note) {
      Toggle(label, isOn: $isOn).toggleStyle(.kitSwitch)
    }
  }
}
