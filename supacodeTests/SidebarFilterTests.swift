import ComposableArchitecture
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

/// The bar above the sidebar and the filter line below it.
@MainActor
struct SidebarFilterTests {
  @Test func filterIsNotSaved() async {
    let store = TestStore(initialState: RepositoriesFeature.State()) { RepositoriesFeature() }
    store.exhaustivity = .off

    await store.send(.setStatusFilter(.finished))
    #expect(store.state.statusFilter == .finished)
    #expect(RepositoriesFeature.State().statusFilter == .all)
  }

  @Test func oneButtonOfTheBarIsOn() {
    var state = RepositoriesFeature.State()
    #expect(SidebarSection(state) == .worktrees)

    state.selection = .archivedWorktrees
    #expect(SidebarSection(state) == .archive)

    // The notifications cover the list, also when it was opened from the archive.
    state.sidebarPane = .notifications
    #expect(SidebarSection(state) == .notifications)
  }
}
