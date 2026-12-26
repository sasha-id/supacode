import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct AppFeatureSettingsRelocationTests {
  @Test(.dependencies) func didNotFinishShowsAMessage() async {
    let storage = SettingsTestStorage()
    let store = withDependencies {
      $0.settingsFileStorage = storage.storage
    } operation: {
      TestStore(initialState: AppFeature.State()) {
        AppFeature()
      }
    }
    store.exhaustivity = .off

    await store.send(.settingsRelocationDidNotFinish(problems: ["Your repository list could not be written."]))
    #expect(store.state.repositories.messages.first?.title == "Settings could not be moved to ~/.config/supacode")
  }

  @Test(.dependencies) func settingsStoreUnreadableShowsAMessage() async {
    let storage = SettingsTestStorage()
    let store = withDependencies {
      $0.settingsFileStorage = storage.storage
    } operation: {
      TestStore(initialState: AppFeature.State()) {
        AppFeature()
      }
    }
    store.exhaustivity = .off

    await store.send(.settingsStoreUnreadable)
    #expect(store.state.repositories.messages.first?.title.hasPrefix("Settings couldn't be read.") == true)
  }
}
