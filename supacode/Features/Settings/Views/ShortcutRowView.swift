import SupacodeSettingsFeature
import SupacodeSettingsShared
import SwiftUI

/// The one row that records, or that waits for an answer about keys that are taken.
enum ShortcutRecording: Equatable {
  case waiting(ShortcutRow.ID)
  case taken(ShortcutRow.ID, AppShortcutOverride, ShortcutConflict)
}

/// A shortcut with its keys. A click on the keys records new ones, also while the shortcut is off.
struct ShortcutRowView: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let row: ShortcutRow
  let warning: String?
  @Binding var recording: ShortcutRecording?
  let onRecorded: (AppShortcutOverride) -> Void
  let onUseHere: (AppShortcutOverride) -> Void
  let onReset: () -> Void
  let onToggle: (Bool) -> Void

  private var isWaiting: Bool { recording == .waiting(row.id) }

  private var conflict: (keys: AppShortcutOverride, conflict: ShortcutConflict)? {
    guard case .taken(row.id, let keys, let conflict) = recording else { return nil }
    return (keys, conflict)
  }

  var body: some View {
    let note = row.isOn ? "Esc cancels." : "Esc cancels. New keys turn it on."
    VStack(alignment: .leading, spacing: 0) {
      SettingsRow(row.title, id: row.id, note: isWaiting ? note : nil, error: conflict == nil ? warning : nil) {
        if row.isChanged {
          if !row.defaultKeys.isEmpty, row.keys != row.defaultKeys {
            Text("Changed, was \(row.defaultKeys)").kitFont(.small).foregroundStyle(theme.text2).lineLimit(1)
          }
          KitToolButton(
            .undo, label: row.defaultKeys.isEmpty ? "Remove Keys" : "Reset to \(row.defaultKeys)", action: onReset)
        }
        keys
        Toggle(isOn: Binding(get: { row.isOn }, set: { toggle($0) })) { EmptyView() }
          .toggleStyle(.kitCheckbox)
          .help("\(row.isOn ? "On" : "Off"): \(row.title)")
          .accessibilityLabel(row.title)
      }
      if let conflict { question(conflict.keys, conflict.conflict) }
    }
  }

  private var keys: some View {
    let ring: Color? = conflict != nil ? theme.red : isWaiting ? theme.text2 : nil
    let shown = conflict?.conflict.keys ?? (row.keys.isEmpty ? "None" : row.keys)
    return Button {
      recording = isWaiting ? nil : .waiting(row.id)
    } label: {
      Text(isWaiting ? "Press keys…" : shown)
        .kitFont(.mono)
        .tracking(1)
        .foregroundStyle(row.isOn || ring != nil ? theme.text : theme.text2)
        .frame(minWidth: metrics.scaled(56))
    }
    .buttonStyle(KitButtonStyle())
    .overlay {
      if let ring {
        RoundedRectangle(cornerRadius: KitMetrics.controlRadius).strokeBorder(ring).allowsHitTesting(false)
      }
    }
    .background {
      if isWaiting {
        HotkeyRecorder(
          onRecorded: { if isWaiting { onRecorded($0) } },
          onCancelled: { if isWaiting { recording = nil } }
        )
        .frame(width: 0, height: 0)
      }
    }
    .help("Click, then press the new keys")
    .accessibilityLabel("Keys for \(row.title)")
    .accessibilityValue(isWaiting ? "Recording" : shown)
  }

  private func question(_ keys: AppShortcutOverride, _ conflict: ShortcutConflict) -> some View {
    HStack(spacing: metrics.space2) {
      Text("\(conflict.keys) is used by \(conflict.users).")
        .kitFont(.body)
        .foregroundStyle(theme.redText)
        .frame(maxWidth: .infinity, alignment: .leading)
      KitButton("Cancel") { recording = nil }.keyboardShortcut(.cancelAction)
      if conflict.canTake { KitButton("Use Here Instead") { onUseHere(keys) } }
    }
    .padding(.bottom, metrics.space2)
  }

  /// Without keys there is nothing to turn on yet.
  private func toggle(_ isOn: Bool) {
    if isOn, row.keys.isEmpty { recording = .waiting(row.id) } else { onToggle(isOn) }
  }
}
