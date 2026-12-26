import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

struct PullRequestQuestionView: View {
  let store: StoreOf<PullRequestQuestionFeature>

  var body: some View {
    KitDialog("", actions: [.cancel { store.send(.cancelTapped) }])
  }
}
