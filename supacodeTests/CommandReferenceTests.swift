import Foundation
import Testing

@testable import supacode

@MainActor
struct CommandReferenceTests {
  private static let entries = CommandReference.Topic.allCases.flatMap { CommandReference.entries(of: $0) }

  private func titles(
    _ query: String, as form: CommandReference.Form = .commands, withOutdated: Bool = false
  ) -> [CommandReference.Topic: [String]] {
    let sections = CommandReference.sections(matching: query, as: form, withOutdated: withOutdated)
    return Dictionary(uniqueKeysWithValues: sections.map { ($0.topic, $0.entries.map(\.title)) })
  }

  // MARK: - List

  @Test func everyEntryHasItsOwnTitle() {
    #expect(Set(Self.entries.map(\.id)).count == Self.entries.count)
    #expect(Self.entries.allSatisfy { $0.command != nil || $0.link != nil })
  }

  @Test func everyLinkParses() throws {
    for entry in Self.entries {
      guard let link = entry.link else { continue }
      for text in [Self.shortest(link), Self.longest(link)] {
        #expect(try Self.parse(text) != nil, "\(entry.title): \(text)")
      }
    }
  }

  @Test func changingLinksSayAsksFirst() throws {
    for entry in Self.entries {
      guard let link = entry.link else { continue }
      let deeplink = try #require(try Self.parse(Self.shortest(link)))
      #expect(entry.linkAsksFirst == Self.asksFirst(deeplink), "\(entry.title)")
    }
  }

  @Test func onlyTheCommandInALinkAsks() {
    let asks = Dictionary(uniqueKeysWithValues: Self.entries.map { ($0.title, $0.linkAsksFirst) })
    #expect(asks["Open a tab"] == false)
    #expect(asks["Run a command in a new tab"] == true)
    #expect(asks["Split a pane"] == false)
    #expect(asks["Split a pane and run a command in it"] == true)
  }

  @Test(.timeLimit(.minutes(15))) func everyCommandExists() async throws {
    let tool = try await Self.commandLineTool()
    for entry in Self.entries {
      guard let command = entry.command, command.hasPrefix("supacode ") else { continue }
      var words = Self.words(in: Self.sample(command))[1...]
      var found = tool
      while let word = words.first, let next = found.subcommands?.first(where: { $0.commandName == word }) {
        found = next
        words.removeFirst()
      }
      #expect(words.first.map { "<-".contains($0.prefix(1)) } ?? true, "\(command)")
      let options = Set(words.filter { $0.hasPrefix("-") })
      #expect(options.subtracting(found.optionNames).isEmpty, "\(command)")
    }
  }

  @Test(.timeLimit(.minutes(15))) func noCommandIsMissing() async throws {
    let commands = Self.entries.compactMap(\.command).map(Self.words(in:))
    for path in try await Self.commandLineTool().paths where path.last != "help" {
      let parent = path.dropLast()
      let isListed = commands.contains { words in
        words.starts(with: parent) && words.dropFirst(parent.count).contains(path[path.count - 1])
      }
      #expect(isListed, "\(path.joined(separator: " "))")
    }
  }

  // MARK: - Search

  @Test func searchMovesFindsTabs() {
    #expect(titles("move", as: .links)[.tabs] == ["Move a tab into a new split"])
    #expect(titles("MOVE split")[.tabs] == ["Move a tab into a new split"])
    #expect(titles("split", as: .links).keys.sorted { $0.rawValue < $1.rawValue } == [.panes, .tabs])
    #expect(titles("teleport").isEmpty)
  }

  @Test func searchLooksAtWhatIsShown() {
    #expect(titles("reuse-existing")[.repositories] == ["Create a worktree from an existing branch"])
    #expect(titles("destroy").isEmpty)
    #expect(titles("destroy", as: .links)[.tabs] == ["Close a tab"])
  }

  @Test func entriesWithoutLinkAreNotAmongLinks() {
    #expect(titles("")[.tabs]?.contains("List tabs") == true)
    #expect(titles("", as: .links)[.tabs]?.contains("List tabs") == false)
  }

  @Test func outdatedHidden() {
    #expect(titles("surface").isEmpty)
    #expect(titles("surface", as: .links).isEmpty)
    let expected = ["Go to a surface", "List surfaces", "Split a surface", "Close a surface"]
    #expect(titles("surface", withOutdated: true)[.panes] == expected)
  }

  // MARK: - Links

  private static func parse(_ link: String) throws -> Deeplink? {
    DeeplinkClient.liveValue.parse(try #require(URL(string: link), "\(link)"))
  }

  /// Without a default, so a new link has to be decided here.
  private static func asksFirst(_ link: Deeplink) -> Bool {
    switch link {
    case .open, .help, .settings, .settingsRepo, .settingsRepoScripts: false
    case .repoOpen, .repoWorktreeNew: true
    case .worktree(_, let action, _):
      switch action {
      case .run, .stop, .runScript, .stopScript, .archive, .delete, .tabSend, .tabDestroy, .paneDestroy,
        .surfaceDestroy:
        true
      case .tabNew(let input, _, _, _), .paneSplit(_, _, let input, _), .surface(_, _, let input),
        .surfaceSplit(_, _, _, let input, _):
        input != nil
      case .select, .unarchive, .pin, .unpin, .appearance, .tab, .tabRename, .tabMove, .paneFocus,
        .paneFocusDirection, .paneZoom, .paneWindow, .paneEqualize:
        false
      }
    }
  }

  /// Without the parts that can be left out.
  private static func shortest(_ text: String) -> String { sample(text.replacing(/\[[^\]]*\]/, with: "")) }

  private static func longest(_ text: String) -> String {
    sample(text.replacing("[", with: "").replacing("]", with: ""))
  }

  /// The first of several choices, and in links real values.
  private static func sample(_ text: String) -> String {
    let chosen = text.replacing(/([a-z]+)(\|[a-z]+)+/) { String($0.output.1) }
    guard chosen.hasPrefix("supacode://") else { return chosen }
    return
      chosen
      .replacing(/<(tab|pane|surface|script|uuid)>/, with: "6E1A2F0C-6B0C-4B55-9E58-0A3D5A8E9B11")
      .replacing(/<(id|repository)>/, with: "%2Ftmp%2Fatlas")
      .replacing("<path>", with: "/tmp/atlas")
      .replacing(/<[a-z]+>/, with: "sample")
  }

  // MARK: - Commands

  private static func words(in command: String) -> [String] {
    command.split { " []|".contains($0) }.map(String.init)
  }

  private struct OptionName: Decodable {
    let kind: String
    let name: String
  }

  private struct Argument: Decodable {
    let names: [OptionName]?
  }

  private struct Tool: Decodable {
    let commandName: String
    let shouldDisplay: Bool
    let subcommands: [Tool]?
    let arguments: [Argument]?

    var optionNames: Set<String> {
      let names = (arguments ?? []).flatMap { $0.names ?? [] }
      return Set(names.map { $0.kind == "long" ? "--\($0.name)" : "-\($0.name)" })
    }

    /// Every command that is shown and has none below it.
    var paths: [[String]] {
      guard shouldDisplay else { return [] }
      guard let subcommands, !subcommands.isEmpty else { return [[commandName]] }
      return subcommands.flatMap(\.paths).map { [commandName] + $0 }
    }
  }

  /// What the bundled command line tool says about itself. It has no test target, so it has to be run.
  private static func commandLineTool() async throws -> Tool {
    struct Description: Decodable { let command: Tool }

    let output = FileManager.default.temporaryDirectory.appending(path: "supacode-help-\(UUID().uuidString).json")
    try Data().write(to: output)
    defer { try? FileManager.default.removeItem(at: output) }
    let process = Process()
    process.executableURL = try #require(Bundle.main.resourceURL?.appending(path: "bin/supacode"))
    process.arguments = ["--experimental-dump-help"]
    // A file: the text is longer than a pipe holds before somebody reads it.
    process.standardOutput = try FileHandle(forWritingTo: output)
    try await process.runToExit()
    return try JSONDecoder().decode(Description.self, from: Data(contentsOf: output)).command
  }
}
