import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

struct DeeplinkInputConfirmationView: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  @Environment(\.openWindow) private var openWindow
  @State private var read: DeeplinkQuestion?
  let store: StoreOf<DeeplinkInputConfirmationFeature>

  var body: some View {
    let question = store.question
    let actions = Self.actions(store, isRead: read == question) {
      store.send(.linkSettingsTapped)
      // Also brings a window forward that shows this page already.
      openWindow(id: WindowID.settings)
    }
    KitDialog(question.title, actions: actions) {
      // A name in it can be of any length, and is never cut.
      ShortList {
        HStack(alignment: .top, spacing: metrics.space2) {
          KitMarkView(.icon(store.responseFD == nil ? .link : .terminal))
          Text(store.text).kitFont(.large).foregroundStyle(theme.text2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
      if let command = question.command {
        CommandBox(command)
      }
      if let waiting = store.waitingText {
        Text(waiting).foregroundStyle(theme.text2)
      }
    }
    .pausesAnswer(to: question, read: $read)
  }

  /// Nothing but Esc has a key, so that typing cannot allow anything.
  static func actions(
    _ store: StoreOf<DeeplinkInputConfirmationFeature>, isRead: Bool = true, openSettings: @escaping () -> Void = {}
  ) -> [KitDialogAction] {
    let run = { _ = store.send(.runTapped) }
    let question = store.question
    let answer: KitDialogAction =
      question.isDestructive
      ? .destructive(question.button, hasKey: false, isDisabled: !isRead, action: run)
      : .confirm(question.button, key: .none, isDisabled: !isRead, action: run)
    return [
      .other("Link Settings…", isPlain: true, action: openSettings),
      .cancel { store.send(.cancelTapped) },
      answer,
    ]
  }
}

/// A command or path from outside, whole.
struct CommandBox: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  private let command: String

  init(_ command: String) { self.command = command }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: KitMetrics.controlRadius)
    VStack(alignment: .leading, spacing: metrics.space1) {
      ShortList {
        Text(command)
          .kitFont(.mono)
          .textSelection(.enabled)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.vertical, metrics.space2)
          .padding(.leading, metrics.scaled(10))
          .padding(.trailing, metrics.scaled(14))
      }
    }
    .background(theme.hover, in: shape)
    .overlay { shape.strokeBorder(theme.line).allowsHitTesting(false) }
  }
}
