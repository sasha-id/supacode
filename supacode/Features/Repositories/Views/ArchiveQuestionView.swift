import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

struct ArchiveQuestionView: View {
  let store: StoreOf<ArchiveQuestionFeature>

  var body: some View {
    KitDialog("", actions: [.cancel { store.send(.cancelTapped) }])
  }
}
