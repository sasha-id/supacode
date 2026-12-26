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
    await store.receive(\.repositories.showMessage)
    #expect(store.state.repositories.messages == [.progress("Uploading image…", id: SidebarMessage.imageUploadID)])

    await store.send(.terminalEvent(.remoteImagePasteStatusChanged(.finished)))
    await store.receive(\.repositories.dismissMessage)
    #expect(store.state.repositories.messages.isEmpty)
  }

  @Test(.dependencies) func finishingLeavesOtherMessagesAlone() async {
    let store = makeStore(message: .success("Pull request merged"))

    await store.send(.terminalEvent(.remoteImagePasteStatusChanged(.finished)))
    await store.finish()
    #expect(store.state.repositories.messages == [.success("Pull request merged")])
  }

  @Test(.dependencies) func failureShowsItsMessage() async {
    let store = makeStore()

    await store.send(.terminalEvent(.remoteImagePasteStatusChanged(.failed("Upload failed"))))
    await store.receive(\.repositories.showMessage)
    #expect(store.state.repositories.messages == [.failure("Upload failed", id: SidebarMessage.imageUploadID)])
  }

  private func makeStore(message: SidebarMessage? = nil) -> TestStoreOf<AppFeature> {
    var repositories = RepositoriesFeature.State()
    if let message { repositories.messages = [message] }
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
