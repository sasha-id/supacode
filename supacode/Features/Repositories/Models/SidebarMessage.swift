import ComposableArchitecture
import CryptoKit
import Foundation
import SupacodeSettingsShared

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
    /// Asks first where something runs, as from the menu.
    case archive(RepositoriesFeature.ArchiveWorktreeTarget)
    case delete(RepositoriesFeature.DeleteWorktreeTarget)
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
  static let failedWorktreesID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 5))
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

  /// A failure with a place of its own: no other one replaces it, and the same one is told once.
  static func failure(_ title: String, subject: String? = nil, detail: String?, action: Action? = nil) -> Self {
    Self(
      id: id(for: [title, subject ?? "", detail ?? "", String(describing: action)]),
      kind: .failure, title: title, subject: subject, detail: detail, action: action)
  }

  static func id(for parts: [String]) -> UUID {
    Insecure.MD5.hash(data: Data(parts.joined(separator: "\u{0}").utf8)).withUnsafeBytes {
      UUID(uuid: $0.load(as: uuid_t.self))
    }
  }
}

/// Why a row is marked failed, until it is opened or runs again.
struct RowFailure: Equatable, Sendable {
  /// What failed, when it can be asked for again.
  enum Retry: Equatable, Sendable {
    case archive, delete
  }

  var title: String
  var tabID: TabID?
  var since: Date
  var retry: Retry?
  /// The script that failed; a new run of it ends the failure.
  var scriptID: UUID?

  /// Git can answer with a page; a row has room for a line.
  var firstLine: String {
    let line = title.split(whereSeparator: \.isNewline).first { !$0.allSatisfy(\.isWhitespace) }
    return String((line ?? "").prefix(200))
  }
}

enum SidebarRenameTarget: Hashable {
  case worktree(Worktree.ID, Repository.ID)
  case repository(Repository.ID)
}

/// A name being edited in place, as it was when the editing began.
struct SidebarRenaming: Equatable {
  let target: SidebarRenameTarget
  /// The row that shows the field; nil for a repository with a heading.
  let rowID: Worktree.ID?
  let name: String
  /// What a blank field gives back.
  let placeholder: String
  /// The row stays where this puts it, so that an agent's new status does not take the field away.
  var activity: ActivityState?

  func ofHeading(_ repositoryID: Repository.ID) -> Self? {
    rowID == nil && target == .repository(repositoryID) ? self : nil
  }
}

/// Which list the sidebar shows.
enum SidebarPane: Equatable {
  case worktrees, notifications
}
