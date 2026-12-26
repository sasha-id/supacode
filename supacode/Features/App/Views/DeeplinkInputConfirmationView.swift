import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

struct DeeplinkInputConfirmationView: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let store: StoreOf<DeeplinkInputConfirmationFeature>

  var body: some View {
    let question = store.question
    KitDialog(question.title, actions: Self.actions(store)) {
      HStack(alignment: .top, spacing: metrics.space2) {
        KitMarkView(.icon(store.responseFD == nil ? .link : .terminal))
        Text(store.text).kitFont(.large).foregroundStyle(theme.text2)
          .fixedSize(horizontal: false, vertical: true)
      }
      if let command = question.command {
        let shape = RoundedRectangle(cornerRadius: KitMetrics.controlRadius)
        ShortList(maxHeight: 96) {
          Text(command)
            .kitFont(.mono)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, metrics.space2)
            .padding(.leading, metrics.scaled(10))
            .padding(.trailing, metrics.scaled(14))
        }
        .background(theme.hover, in: shape)
        .overlay { shape.strokeBorder(theme.line).allowsHitTesting(false) }
      }
      if let waiting = store.waitingText {
        Text(waiting).foregroundStyle(theme.text2)
      }
    }
  }

  /// Nothing but Esc has a key, so that typing cannot allow anything.
  static func actions(_ store: StoreOf<DeeplinkInputConfirmationFeature>) -> [KitDialogAction] {
    let run = { _ = store.send(.runTapped) }
    let question = store.question
    let answer: KitDialogAction =
      question.isDestructive
      ? .destructive(question.button, hasKey: false, action: run)
      : .confirm(question.button, key: .none, action: run)
    return [
      .other("Link Settings…", isPlain: true) { store.send(.linkSettingsTapped) },
      .cancel { store.send(.cancelTapped) },
      answer,
    ]
  }
}
