import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Testing

@testable import SupacodeSettingsFeature
@testable import supacode

@MainActor
struct AppFeatureRemoteImagePasteTests {
  @Test(.dependencies) func uploadShowsProgressUntilItFinishes() async {
    let store = makeStore()

    await store.send(.terminalEvent(.remoteImagePasteStatusChanged(.uploading)))
    await store.receive(\.repositories.showToast)
    #expect(store.state.repositories.statusToast == .inProgress("Uploading image…"))

    await store.send(.terminalEvent(.remoteImagePasteStatusChanged(.finished)))
    await store.receive(\.repositories.dismissToast)
    #expect(store.state.repositories.statusToast == nil)
  }

  @Test(.dependencies) func finishingLeavesANewerToastAlone() async {
    let store = makeStore(toast: .success("Pull request merged"))

    await store.send(.terminalEvent(.remoteImagePasteStatusChanged(.finished)))
    await store.finish()
    #expect(store.state.repositories.statusToast == .success("Pull request merged"))
  }

  @Test(.dependencies) func failureShowsItsMessage() async {
    let store = makeStore()

    await store.send(.terminalEvent(.remoteImagePasteStatusChanged(.failed("Upload failed"))))
    await store.receive(\.repositories.showToast)
    #expect(store.state.repositories.statusToast == .info("Upload failed"))
  }

  private func makeStore(toast: RepositoriesFeature.StatusToast? = nil) -> TestStoreOf<AppFeature> {
    var repositories = RepositoriesFeature.State()
    repositories.statusToast = toast
    let store = TestStore(
      initialState: AppFeature.State(repositories: repositories, settings: SettingsFeature.State())
    ) {
      AppFeature()
    } withDependencies: {
      $0.continuousClock = TestClock()
    }
    store.exhaustivity = .off
    return store
  }
}
