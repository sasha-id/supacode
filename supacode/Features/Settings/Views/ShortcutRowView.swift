import SupacodeSettingsFeature
import SupacodeSettingsShared
import SwiftUI

/// The one row that records, or that waits for an answer about keys that are taken.
enum ShortcutRecording: Equatable {
  case waiting(ShortcutRow.ID)
  case taken(ShortcutRow.ID, ShortcutKeys.Change, ShortcutConflict)
}

/// A shortcut with its keys. A click on the keys records new ones, also while the shortcut is off.
struct ShortcutRowView: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let row: ShortcutRow
  let warning: String?
  @Binding var recording: ShortcutRecording?
  let onChange: (ShortcutKeys.Change) -> Void
  /// He said that the keys may be taken from what uses them.
  let onUseHere: (ShortcutKeys.Change, ShortcutConflict) -> Void

  private var isWaiting: Bool { recording == .waiting(row.id) }

  private var question: (change: ShortcutKeys.Change, conflict: ShortcutConflict)? {
    guard case .taken(row.id, let change, let conflict) = recording else { return nil }
    return (change, conflict)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      SettingsRow(
        row.title, id: row.id, note: isWaiting ? recordingNote : row.exceptions,
        error: question == nil ? warning : nil
      ) {
        if row.isChanged {
          if !row.defaultKeys.isEmpty, row.keys != row.defaultKeys {
            Text("Changed, was \(row.defaultKeys)").kitFont(.small).foregroundStyle(theme.text2).lineLimit(1)
          }
          KitToolButton(
            .undo,
            label: row.defaultKeys.isEmpty ? "Remove Keys" : "Reset to \(row.defaultKeys)"
          ) { onChange(row.resetChange) }
        }
        keys
        Toggle(isOn: Binding(get: { row.isOn }, set: { toggle($0) })) { EmptyView() }
          .toggleStyle(.kitCheckbox)
          .help("\(row.isOn ? "On" : "Off"): \(row.title)")
          .accessibilityLabel(row.title)
      }
      if let question { answers(to: question.conflict, change: question.change) }
    }
  }

  private var recordingNote: String {
    let isOneToNine = row.shortcutIDs.count > 1
    let start = isOneToNine ? "Press any number from 1 to 9 with ⌃, ⌥ or ⌘. Esc cancels." : "Esc cancels."
    return row.isOn ? start : "\(start) New keys turn it on."
  }

  private var keys: some View {
    let ring: Color? = question != nil ? theme.red : isWaiting ? theme.text2 : nil
    let shown = question?.conflict.keys ?? (row.keys.isEmpty ? "None" : row.keys)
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
          onRecorded: { if isWaiting, let change = row.change(recording: $0) { onChange(change) } },
          onCancelled: { if isWaiting { recording = nil } }
        )
        .frame(width: 0, height: 0)
      }
    }
    .help("Click, then press the new keys")
    .accessibilityLabel("Keys for \(row.title)")
    .accessibilityValue(isWaiting ? "Recording" : shown)
  }

  private func answers(to conflict: ShortcutConflict, change: ShortcutKeys.Change) -> some View {
    HStack(spacing: metrics.space2) {
      Text("\(conflict.keys) is used by \(conflict.users).")
        .kitFont(.body)
        .foregroundStyle(theme.redText)
        .frame(maxWidth: .infinity, alignment: .leading)
      KitButton("Cancel") { recording = nil }.keyboardShortcut(.cancelAction)
      if conflict.canTake { KitButton("Use Here Instead") { onUseHere(change, conflict) } }
    }
    .padding(.bottom, metrics.space2)
  }

  /// Without keys there is nothing to turn on yet.
  private func toggle(_ isOn: Bool) {
    if isOn, row.keys.isEmpty { recording = .waiting(row.id) } else { onChange(row.change(isOn: isOn)) }
  }
}
