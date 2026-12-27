import ComposableArchitecture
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
    /// Asks first where something runs, as from the menu. Only while `mergedBranch` is checked out there.
    case archive(RepositoriesFeature.ArchiveWorktreeTarget, mergedBranch: String)
    case delete(RepositoriesFeature.DeleteWorktreeTarget)
    case undoArchive([RepositoriesFeature.ArchiveWorktreeTarget])
    case undoUnarchive([RepositoriesFeature.ArchiveWorktreeTarget])

    /// The row it is about.
    var worktreeID: Worktree.ID? {
      switch self {
      case .showTab(let id, _), .showWorktree(let id), .editCreation(let id): id
      case .archive(let target, _): target.worktreeID
      case .delete(let target): target.worktreeID
      case .showFailed, .undoArchive, .undoUnarchive: nil
      }
    }
  }

  /// The worktree it is about, as its row calls it.
  struct Subject: Equatable {
    let name: String
    /// Only where the name alone does not say which one.
    let repository: String?

    init(_ name: String, in repository: String? = nil) {
      self.name = name
      self.repository = repository
    }
  }

  /// Which work on what. The same work on the same target has one message: the latest result replaces the one before.
  nonisolated struct Identity: Hashable, Sendable {
    let work: String
    /// A worktree or a repository, where there is one.
    let target: String?
    private var isRunning = false

    init(_ work: String, _ target: String? = nil) {
      self.work = work
      self.target = target
    }

    init(_ work: String, _ target: Worktree.ID) {
      self.init(work, target.rawValue)
    }

    var worktreeID: Worktree.ID? { target.map { WorktreeID($0) } }

    /// Of its progress, which has a place of its own: a new try hides no failure.
    var running: Self {
      var id = self
      id.isRunning = true
      return id
    }
  }

  let id: Identity
  var kind: Kind
  var title: String
  var subject: Subject?
  var detail: String?
  var action: Action?

  init(
    id: Identity, kind: Kind, title: String, subject: Subject? = nil, detail: String? = nil,
    action: Action? = nil
  ) {
    self.id = id
    self.kind = kind
    self.title = title
    self.subject = subject
    self.detail = detail
    self.action = action
  }

  static let archiveID = Identity("archived")
  static let failedWorktreesID = Identity("failed worktrees")
  static let imageUploadID = Identity("image upload")

  static func progress(_ title: String, id: Identity = Identity("command")) -> Self {
    Self(id: id.running, kind: .progress, title: title)
  }

  static func success(_ title: String, id: Identity = Identity("command")) -> Self {
    Self(id: id, kind: .success, title: title)
  }

  /// Without an `id` the title says which work it was. So a title with a changing part needs one.
  static func failure(
    _ title: String, id: Identity? = nil, subject: Subject? = nil, detail: String? = nil, action: Action? = nil
  ) -> Self {
    Self(
      id: id ?? Identity(title, action?.worktreeID?.rawValue), kind: .failure, title: title, subject: subject,
      detail: detail, action: action)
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
  /// The work on the code host that failed; a new try ends the failure.
  var work: SidebarMessage.ID?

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
