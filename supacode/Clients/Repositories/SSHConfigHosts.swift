import ComposableArchitecture
import Darwin
import Foundation

/// A host that has a name in the SSH config, with what the config says about it.
nonisolated struct SSHConfigHost: Equatable, Identifiable, Sendable {
  let alias: String
  var user: String?
  var port: String?

  var id: String { alias }
}

/// The hosts of `~/.ssh/config`, to offer them.
nonisolated struct SSHConfigHosts: Sendable {
  var load: @Sendable () async -> [SSHConfigHost]

  @concurrent
  private static func loadFromHome() async -> [SSHConfigHost] {
    hosts(inFolder: URL.homeDirectory.appending(path: ".ssh", directoryHint: .isDirectory))
  }

  static func hosts(inFolder folder: URL) -> [SSHConfigHost] {
    let file = folder.appending(path: "config", directoryHint: .notDirectory)
    guard let config = try? String(contentsOf: file, encoding: .utf8) else { return [] }
    var seen: Set<String> = [file.resolvingSymlinksInPath().path(percentEncoded: false)]
    return hosts(in: config) { path in
      let isWhole = path.hasPrefix("/") || path.hasPrefix("~")
      let pattern = isWhole ? path : folder.appending(path: path).path(percentEncoded: false)
      return files(matching: pattern).compactMap { name in
        let file = URL(filePath: name).resolvingSymlinksInPath()
        guard !Task.isCancelled, seen.insert(file.path(percentEncoded: false)).inserted else { return nil }
        return try? String(contentsOf: file, encoding: .utf8)
      }
    }
  }

  private static func files(matching pattern: String) -> [String] {
    var result = glob_t()
    defer { globfree(&result) }
    guard glob(pattern, GLOB_TILDE, nil, &result) == 0 else { return [] }
    return (0..<Int(result.gl_matchc)).compactMap { index in
      result.gl_pathv[index].map { String(cString: $0) }
    }
  }

  // MARK: - Parsing

  private struct Setting {
    /// Of the block it stands in.
    let patterns: [String]
    let key: String
    let value: String
  }

  /// `include` returns the texts of the files an `Include` line names, each file once.
  static func hosts(in config: String, include: (String) -> [String] = { _ in [] }) -> [SSHConfigHost] {
    var aliases: [String] = []
    var settings: [Setting] = []

    func read(_ config: String, patterns outer: [String]) {
      var patterns = outer
      for line in config.split(whereSeparator: \.isNewline) {
        guard let (key, values) = words(of: line), let first = values.first else { continue }
        switch key {
        case "host":
          patterns = values
          for name in values where isName(name) && !aliases.contains(name) { aliases.append(name) }
        case "match":
          // Its conditions are not known here, so nothing in it counts.
          patterns = []
        case "include":
          for text in values.flatMap(include) { read(text, patterns: patterns) }
        case "user", "port":
          settings.append(Setting(patterns: patterns, key: key, value: first))
        default:
          break
        }
      }
    }
    read(config, patterns: ["*"])

    // As in ssh, the first value that applies wins.
    func value(_ key: String, for alias: String) -> String? {
      settings.first { $0.key == key && applies($0.patterns, to: alias) }?.value
    }
    return aliases.map { SSHConfigHost(alias: $0, user: value("user", for: $0), port: value("port", for: $0)) }
  }

  /// `Host *` and `Host !x` are rules and no hosts.
  private static func isName(_ word: String) -> Bool {
    !word.hasPrefix("-") && !word.contains { "*?!".contains($0) }
  }

  private static func applies(_ patterns: [String], to alias: String) -> Bool {
    let isExcluded = patterns.contains { $0.hasPrefix("!") && fnmatch(String($0.dropFirst()), alias, 0) == 0 }
    return !isExcluded && patterns.contains { fnmatch($0, alias, 0) == 0 }
  }

  /// "Key value", "Key=value" and quoted values; `nil` for a comment.
  private static func words(of line: Substring) -> (key: String, values: [String])? {
    let text = line.trimmingCharacters(in: .whitespaces)
    guard !text.hasPrefix("#"), let end = text.firstIndex(where: { $0 == "=" || $0.isWhitespace }) else { return nil }
    let rest = text[end...].drop { $0 == "=" || $0.isWhitespace }
    let parts = rest.split(separator: "\"", omittingEmptySubsequences: false)
    var values: [String] = []
    for (index, part) in parts.enumerated() {
      let isQuoted = !index.isMultiple(of: 2)
      values += isQuoted ? [String(part)] : part.split(whereSeparator: \.isWhitespace).map(String.init)
    }
    return (text[..<end].lowercased(), Array(values.prefix { !$0.hasPrefix("#") }))
  }
}

nonisolated extension SSHConfigHosts: DependencyKey {
  static let liveValue = SSHConfigHosts { await Self.loadFromHome() }
  static let testValue = SSHConfigHosts { [] }
}
