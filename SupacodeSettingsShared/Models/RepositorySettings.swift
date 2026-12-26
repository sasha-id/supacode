import Foundation

public nonisolated struct RepositorySettings: Codable, Equatable, Sendable {
  public var setupScript: String
  public var archiveScript: String
  public var deleteScript: String
  /// Runs when a File Explorer file is opened, with its path in `SUPACODE_FILE_PATH`. Empty
  /// inherits the global script, then the system default app. A hook, never in the script menu.
  public var openFileScript: String
  /// Legacy field kept for backward-compatible JSON serialization.
  /// New code should use `scripts` instead. On encode, this is
  /// derived from the first `.run`-kind script's command.
  public private(set) var runScript: String
  public var scripts: [ScriptDefinition]
  public var openActionID: String
  public var worktreeBaseRef: String?
  public var worktreeBaseDirectoryPath: String?
  public var copyIgnoredOnWorktreeCreate: Bool?
  public var copyUntrackedOnWorktreeCreate: Bool?
  public var pullRequestMergeStrategy: PullRequestMergeStrategy?
  /// Action when a worktree's pull request is merged. `nil` inherits the global setting.
  public var mergedWorktreeAction: MergedWorktreeAction?
  /// Forge for this repository. `nil` resolves automatically from the remote;
  /// `"none"` disables forge integration for the repository.
  public var forgeID: String?

  private enum CodingKeys: String, CodingKey {
    case setupScript
    case archiveScript
    case deleteScript
    case openFileScript
    case runScript
    case scripts
    case openActionID
    case worktreeBaseRef
    case worktreeBaseDirectoryPath
    case copyIgnoredOnWorktreeCreate
    case copyUntrackedOnWorktreeCreate
    case pullRequestMergeStrategy
    case mergedWorktreeAction
    case forgeID
  }

  /// The same with every read, so that the script of an old file stays the same script.
  private static let legacyScriptID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 1))

  public static let `default` = RepositorySettings(
    setupScript: "",
    archiveScript: "",
    deleteScript: "",
    openFileScript: "",
    runScript: "",
    scripts: [],
    openActionID: OpenWorktreeAction.automaticSettingsID,
    worktreeBaseRef: nil,
    worktreeBaseDirectoryPath: nil,
    copyIgnoredOnWorktreeCreate: nil,
    copyUntrackedOnWorktreeCreate: nil,
    pullRequestMergeStrategy: nil,
    mergedWorktreeAction: nil,
    forgeID: nil,
  )

  public init(
    setupScript: String,
    archiveScript: String,
    deleteScript: String,
    openFileScript: String = "",
    runScript: String,
    scripts: [ScriptDefinition] = [],
    openActionID: String,
    worktreeBaseRef: String?,
    worktreeBaseDirectoryPath: String? = nil,
    copyIgnoredOnWorktreeCreate: Bool? = nil,
    copyUntrackedOnWorktreeCreate: Bool? = nil,
    pullRequestMergeStrategy: PullRequestMergeStrategy? = nil,
    mergedWorktreeAction: MergedWorktreeAction? = nil,
    forgeID: String? = nil
  ) {
    self.setupScript = setupScript
    self.archiveScript = archiveScript
    self.deleteScript = deleteScript
    self.openFileScript = openFileScript
    self.runScript = runScript
    self.scripts = scripts
    self.openActionID = openActionID
    self.worktreeBaseRef = worktreeBaseRef
    self.worktreeBaseDirectoryPath = worktreeBaseDirectoryPath
    self.copyIgnoredOnWorktreeCreate = copyIgnoredOnWorktreeCreate
    self.copyUntrackedOnWorktreeCreate = copyUntrackedOnWorktreeCreate
    self.pullRequestMergeStrategy = pullRequestMergeStrategy
    self.mergedWorktreeAction = mergedWorktreeAction
    self.forgeID = forgeID
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    setupScript =
      try container.decodeIfPresent(String.self, forKey: .setupScript)
      ?? Self.default.setupScript
    archiveScript =
      try container.decodeIfPresent(String.self, forKey: .archiveScript)
      ?? Self.default.archiveScript
    deleteScript =
      try container.decodeIfPresent(String.self, forKey: .deleteScript)
      ?? Self.default.deleteScript
    openFileScript =
      try container.decodeIfPresent(String.self, forKey: .openFileScript)
      ?? Self.default.openFileScript
    runScript =
      try container.decodeIfPresent(String.self, forKey: .runScript)
      ?? Self.default.runScript
    // Missing `scripts` triggers legacy `runScript` migration; corrupt array is `[]`.
    let decodedScripts: [ScriptDefinition]? = container.decodeLossyArrayIfPresent(forKey: .scripts)
    if let decodedScripts {
      scripts = decodedScripts
    } else if !runScript.isEmpty {
      scripts = [ScriptDefinition(id: Self.legacyScriptID, kind: .run, command: runScript)]
    } else {
      scripts = Self.default.scripts
    }
    openActionID =
      try container.decodeIfPresent(String.self, forKey: .openActionID)
      ?? Self.default.openActionID
    worktreeBaseRef =
      try container.decodeIfPresent(String.self, forKey: .worktreeBaseRef)
    worktreeBaseDirectoryPath =
      try container.decodeIfPresent(String.self, forKey: .worktreeBaseDirectoryPath)
    copyIgnoredOnWorktreeCreate =
      try container.decodeIfPresent(Bool.self, forKey: .copyIgnoredOnWorktreeCreate)
      ?? Self.default.copyIgnoredOnWorktreeCreate
    copyUntrackedOnWorktreeCreate =
      try container.decodeIfPresent(Bool.self, forKey: .copyUntrackedOnWorktreeCreate)
      ?? Self.default.copyUntrackedOnWorktreeCreate
    pullRequestMergeStrategy =
      try container.decodeIfPresent(PullRequestMergeStrategy.self, forKey: .pullRequestMergeStrategy)
      ?? Self.default.pullRequestMergeStrategy
    mergedWorktreeAction =
      try container.decodeIfPresent(MergedWorktreeAction.self, forKey: .mergedWorktreeAction)
      ?? Self.default.mergedWorktreeAction
    forgeID =
      try container.decodeIfPresent(String.self, forKey: .forgeID)
      ?? Self.default.forgeID
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(setupScript, forKey: .setupScript)
    try container.encode(archiveScript, forKey: .archiveScript)
    try container.encode(deleteScript, forKey: .deleteScript)
    try container.encode(openFileScript, forKey: .openFileScript)
    // Derive `runScript` from the first `.run`-kind script's command
    // so older clients can still read the value.
    // Fall back to empty string (not the legacy `runScript` property)
    // so removing all `.run` scripts correctly signals removal to
    // older clients instead of leaking the stale legacy value.
    let derivedRunScript = scripts.first(where: { $0.kind == .run })?.command ?? ""
    try container.encode(derivedRunScript, forKey: .runScript)
    try container.encode(scripts, forKey: .scripts)
    try container.encode(openActionID, forKey: .openActionID)
    try container.encodeIfPresent(worktreeBaseRef, forKey: .worktreeBaseRef)
    try container.encodeIfPresent(worktreeBaseDirectoryPath, forKey: .worktreeBaseDirectoryPath)
    try container.encodeIfPresent(copyIgnoredOnWorktreeCreate, forKey: .copyIgnoredOnWorktreeCreate)
    try container.encodeIfPresent(copyUntrackedOnWorktreeCreate, forKey: .copyUntrackedOnWorktreeCreate)
    try container.encodeIfPresent(pullRequestMergeStrategy, forKey: .pullRequestMergeStrategy)
    try container.encodeIfPresent(mergedWorktreeAction, forKey: .mergedWorktreeAction)
    try container.encodeIfPresent(forgeID, forKey: .forgeID)
  }
}

// MARK: - supacode.json

nonisolated extension RepositorySettings {
  private nonisolated struct RawScripts: Decodable {
    enum CodingKeys: String, CodingKey { case scripts }
    let scripts: [JSONValue]?
  }

  /// Unlike decoding, refuses a file with a script that would be left out, as saving would delete it.
  static func checkScripts(in file: Data, readAs settings: RepositorySettings) throws {
    guard let scripts = try JSONDecoder().decode(RawScripts.self, from: file).scripts,
      scripts.count != settings.scripts.count
    else { return }
    throw DecodingError.dataCorrupted(
      .init(codingPath: [RawScripts.CodingKeys.scripts], debugDescription: "A script cannot be read."))
  }

  /// `file` with only those keys changed whose value differs. What the app does not know stays; a default is no key.
  func written(over file: Data) throws -> Data {
    let old = try Self.object(JSONDecoder().decode(RepositorySettings.self, from: file))
    let new = try Self.object(self)
    let defaults = try Self.object(Self.default)
    guard case .object(var json) = try JSONDecoder().decode(JSONValue.self, from: file) else { return file }
    for (key, value) in new where value != old[key] && key != "scripts" {
      // Only for older versions of the app, so it is kept up to date but not added.
      if key == "runScript", !json.keys.contains(key) { continue }
      if value == defaults[key] { json.removeValue(forKey: key) } else { json[key] = value }
    }
    for key in Set(old.keys).subtracting(new.keys) { json.removeValue(forKey: key) }
    if new["scripts"] != old["scripts"] {
      let scripts = Self.merge(new["scripts"], over: json["scripts"], readAs: old["scripts"])
      if scripts.isEmpty { json.removeValue(forKey: "scripts") } else { json["scripts"] = .array(scripts) }
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    // Slashes and the last line break stay as they were, too.
    if file.range(of: Data(#"\/"#.utf8)) == nil { encoder.outputFormatting.insert(.withoutEscapingSlashes) }
    let data = try encoder.encode(JSONValue.object(json))
    return file.last == UInt8(ascii: "\n") ? data + Data("\n".utf8) : data
  }

  private static func object(_ settings: RepositorySettings) throws -> [String: JSONValue] {
    let value = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(settings))
    guard case .object(let object) = value else { return [:] }
    return object
  }

  private static func merge(_ new: JSONValue?, over file: JSONValue?, readAs old: JSONValue?) -> [JSONValue] {
    let old = objects(in: old)
    let file = objects(in: file)
    return objects(in: new).map { script in
      guard let index = old.firstIndex(where: { $0["id"] == script["id"] }), file.indices.contains(index) else {
        return .object(script)
      }
      var json = file[index]
      for key in Set(script.keys).union(old[index].keys) where script[key] != old[index][key] {
        json[key] = script[key]
      }
      return .object(json)
    }
  }

  private static func objects(in value: JSONValue?) -> [[String: JSONValue]] {
    guard case .array(let values) = value else { return [] }
    return values.map { if case .object(let object) = $0 { object } else { [:] } }
  }
}
