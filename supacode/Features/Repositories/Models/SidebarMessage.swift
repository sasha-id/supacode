import ComposableArchitecture
import Foundation

/// A message at the foot of the sidebar. A success leaves by itself; a failure stays until it is closed.
struct SidebarMessage: Equatable, Identifiable {
  enum Kind: Equatable {
    case progress, success, failure
  }

  /// What the message's button does.
  enum Action: Equatable {
    case showTab(Worktree.ID, TabID?)
    case showWorktree(Worktree.ID)
    case showFailed
    case editCreation(Worktree.ID)
    case undoArchive([RepositoriesFeature.ArchiveWorktreeTarget])
    case undoUnarchive([RepositoriesFeature.ArchiveWorktreeTarget])
  }

  let id: UUID
  var kind: Kind
  var title: String
  var subject: String?
  var detail: String?
  var action: Action?

  init(
    id: UUID, kind: Kind, title: String, subject: String? = nil, detail: String? = nil,
    action: Action? = nil
  ) {
    self.id = id
    self.kind = kind
    self.title = title
    self.subject = subject
    self.detail = detail
    self.action = action
  }

  /// Shared by the pull request and forge commands, so that a result replaces its own progress.
  static let operationID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1))
  static let archiveID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 4))
  static let imageUploadID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2))

  static func progress(_ title: String, id: UUID = operationID) -> Self {
    Self(id: id, kind: .progress, title: title)
  }

  static func success(_ title: String, id: UUID = operationID) -> Self {
    Self(id: id, kind: .success, title: title)
  }

  static func failure(_ title: String, id: UUID = operationID) -> Self {
    Self(id: id, kind: .failure, title: title)
  }
}

/// Why a row is marked failed, until it is opened or runs again.
struct RowFailure: Equatable, Sendable {
  var title: String
  var tabID: TabID?
  var since: Date
}

enum SidebarRenameTarget: Hashable {
  case worktree(Worktree.ID, Repository.ID)
  case repository(Repository.ID)
}

/// Which list the sidebar shows.
enum SidebarPane: Equatable {
  case worktrees, notifications
}
