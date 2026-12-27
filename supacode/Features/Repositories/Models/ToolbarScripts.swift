import Foundation
import SupacodeSettingsShared

/// The scripts of the selected worktree, as the Run button and its list show them.
struct ToolbarScripts: Equatable {
  typealias Running = SidebarItemFeature.State.RunningScript

  enum Button: Equatable {
    /// There are no scripts yet.
    case setUp
    /// The first script of kind "Run".
    case run(ScriptDefinition)
    /// The only one that runs.
    case stop(Running)
    /// Several run, or none is the main one.
    case list(running: Int)
  }

  /// An entry the arrow keys can be on.
  enum Entry: Hashable {
    case stop(UUID)
    case stopAll
    case run(UUID)
    case edit
  }

  /// The one started first is first.
  let running: [Running]
  let repository: [ScriptDefinition]
  let everywhere: [ScriptDefinition]
  let button: Button

  /// `repository` is nil while its settings are still being read: a script in them can replace one of `global`.
  init(running: some Sequence<Running>, repository: [ScriptDefinition]?, global: [ScriptDefinition]) {
    let running = running.sorted {
      ($0.startedAt ?? .distantPast, $0.id.uuidString) < ($1.startedAt ?? .distantPast, $1.id.uuidString)
    }
    let all: [ScriptDefinition] = repository.map { [ScriptDefinition].merged(repo: $0, global: global) } ?? []
    let runningIDs = Set(running.map(\.id))
    let repositoryIDs = Set((repository ?? []).map(\.id))
    self.running = running
    self.repository = all.filter { repositoryIDs.contains($0.id) && !runningIDs.contains($0.id) }
    everywhere = all.filter { !repositoryIDs.contains($0.id) && !runningIDs.contains($0.id) }
    if let first = running.first {
      button = running.count == 1 ? .stop(first) : .list(running: running.count)
    } else if let primary = all.primaryScript {
      button = .run(primary)
    } else {
      button = repository != nil && all.isEmpty ? .setUp : .list(running: 0)
    }
  }

  var entries: [Entry] {
    var entries: [Entry] = running.map { .stop($0.id) }
    if running.count > 1 { entries.append(.stopAll) }
    for script in repository + everywhere where script.hasCommand { entries.append(.run(script.id)) }
    entries.append(.edit)
    return entries
  }

  /// The entry an arrow key goes to; it stays at the ends.
  func entry(after entry: Entry?, by step: Int) -> Entry? {
    let entries = entries
    guard let entry, let index = entries.firstIndex(of: entry) else {
      return step > 0 ? entries.first : entries.last
    }
    return entries[min(max(index + step, 0), entries.count - 1)]
  }

  /// A name short enough for the toolbar.
  static func short(_ name: String) -> String {
    let line = name.prefix { !$0.isNewline }
    return line.count > 18 ? "\(line.prefix(17))…" : String(line)
  }

  /// How long a script runs; to the second in its first minute.
  static func age(since: Date, now: Date) -> String {
    let seconds = max(0, Int(now.timeIntervalSince(since)))
    return seconds < 60 ? "\(seconds)s" : SidebarRowText.age(since: since, now: now)
  }
}

extension ToolbarScripts.Button {
  /// About how wide the words on the button are, in drawn points.
  var labelWidth: CGFloat {
    switch self {
    case .setUp: 95
    case .run, .list(running: 0): 0
    case .stop(let script): 7 + 7 * CGFloat(ToolbarScripts.short(script.title).count)
    case .list: 75
    }
  }

  /// What a click runs or stops.
  var scriptID: UUID? {
    switch self {
    case .run(let script): script.id
    case .stop(let script): script.id
    case .setUp, .list: nil
    }
  }

  /// What a click does, for the tooltip and the menu of a narrow toolbar.
  var title: String {
    switch self {
    case .setUp: "Set Up Scripts…"
    // Scripts of this kind have no name of their own.
    case .run: "Run Script"
    case .stop(let script): "Stop \(script.title)"
    case .list(let running): running == 0 ? "Scripts…" : "\(running) Scripts Running…"
    }
  }
}

extension ToolbarScripts.Running {
  var title: String { name ?? "Script" }
}

nonisolated extension ScriptDefinition {
  var hasCommand: Bool { !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
