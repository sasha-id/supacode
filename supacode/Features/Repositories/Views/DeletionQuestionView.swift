import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

struct DeletionQuestionView: View {
  let store: StoreOf<DeletionQuestionFeature>

  var body: some View {
    KitDialog("", actions: [.cancel { store.send(.cancelTapped) }])
  }
}
