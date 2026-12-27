import Dependencies
import Foundation
import Sharing
import SupacodeSettingsShared

/// Stable identity for the sidebar `SharedKey`. Mirrors
/// `LayoutsKeyID`, a dummy struct so `SharedKey.id` can
/// discriminate this key from every other `SharedKey` in the app.
nonisolated struct SidebarKeyID: Hashable, Sendable {}

/// Custom `SharedKey` that persists `SidebarState` to `UserDefaults`. Sidebar
/// curation is internal state, not a user-editable file, so it lives in the
/// `\.defaultAppStorage` suite alongside the sidebar view toggles. The
/// relocation migrator seeds this key from a legacy `sidebar.json` once.
nonisolated struct SidebarKey: SharedKey {
  private static let logger = SupaLogger("Sidebar")

  /// UserDefaults key holding the encoded `SidebarState`.
  static let storageKey = "sidebarState"

  var id: SidebarKeyID { SidebarKeyID() }

  func load(
    context _: LoadContext<SidebarState>,
    continuation: LoadContinuation<SidebarState>
  ) {
    @Dependency(\.defaultAppStorage) var store
    PersistenceQueue.shared.flush()
    guard let data = store.data(forKey: Self.storageKey) else {
      // Absent on first run and on installs whose legacy state hasn't migrated.
      continuation.resumeReturningInitialValue()
      return
    }
    do {
      continuation.resume(returning: try JSONDecoder().decode(SidebarState.self, from: data))
    } catch {
      // Preserve the undecodable bytes under a recovery key before falling back to
      // empty, so a corrupt or newer-schema (downgrade) blob survives the next save.
      Self.logger.warning("Failed to decode sidebar state from UserDefaults: \(error)")
      store.set(data, forKey: Self.storageKey + ".corrupt")
      continuation.resumeReturningInitialValue()
    }
  }

  func subscribe(
    context _: LoadContext<SidebarState>,
    subscriber _: SharedSubscriber<SidebarState>
  ) -> SharedSubscription {
    SharedSubscription {}
  }

  func save(
    _ value: SidebarState,
    context: SaveContext,
    continuation: SaveContinuation
  ) {
    @Dependency(\.defaultAppStorage) var store
    let destination = Destination(defaults: store)
    let key = PersistenceQueue.CoalescingKey(owner: store, name: Self.storageKey)
    PersistenceQueue.shared.save(
      coalescing: context == .didSet ? key : nil,
      operation: {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        destination.defaults.set(try encoder.encode(value), forKey: Self.storageKey)
      },
      completion: { result in
        switch result {
        case .success: continuation.resume()
        case .failure(let error):
          Self.logger.error("Failed to persist sidebar state to UserDefaults: \(error)")
          continuation.resume(throwing: error)
        }
      })
  }

  // UserDefaults is thread-safe; preserve the dependency-selected suite when
  // the write outlives the mutation's dependency scope.
  private struct Destination: @unchecked Sendable {
    let defaults: UserDefaults
  }
}

nonisolated extension SharedReaderKey where Self == SidebarKey.Default {
  static var sidebar: Self {
    Self[SidebarKey(), default: SidebarState()]
  }
}

/// Typed AppStorage handle for the View menu's "Nest Worktrees by Branch"
/// toggle. Centralising the key + default here keeps the four read sites
/// (reducer State, View menu binding, sidebar view, bottom-card host) from
/// drifting on either the key string or the default value.
nonisolated extension SharedReaderKey where Self == AppStorageKey<Bool>.Default {
  static var sidebarNestWorktreesByBranch: Self {
    Self[.appStorage("sidebarNestWorktreesByBranch"), default: false]
  }

  /// Whether this group stands at the top of the sidebar. Pinned and Working keep the names of the earlier toggles.
  static func sidebarGroup(_ kind: SidebarStructure.HighlightKind) -> Self {
    switch kind {
    case .needsYou: Self[.appStorage("sidebarGroupNeedsYouRows"), default: groupsAgentsThatNeedYou]
    case .failed: Self[.appStorage("sidebarGroupFailedRows"), default: groupsAgentsThatNeedYou]
    case .finished: Self[.appStorage("sidebarGroupFinishedRows"), default: false]
    case .pinned: Self[.appStorage("sidebarGroupPinnedRows"), default: true]
    case .working: Self[.appStorage("sidebarGroupActiveRows"), default: true]
    }
  }

  /// The earlier single setting for both groups. The first read stores it under their own keys.
  private static var groupsAgentsThatNeedYou: Bool {
    @Shared(.settingsFile) var settingsFile
    return settingsFile.global.showAgentsThatNeedYouAtTop
  }
}

nonisolated extension SharedReaderKey
where Self == AppStorageKey<SidebarSectionSort>.Default {
  /// View-menu section sort. Raw values are the persistence tokens
  /// (`manual`, `alphabetical`); add a case rather than a new boolean.
  /// Defaults to `.manual` so an existing drag order is not rewritten
  /// on upgrade.
  static var sidebarSectionSort: Self {
    Self[.appStorage("sidebarSectionSort"), default: .default]
  }
}
