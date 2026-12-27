import Foundation
import SupacodeSettingsShared

/// Finds settings, shortcuts, pages and repositories by plain words.
public enum SettingsSearch {
  /// The heading above results.
  public enum Place: Hashable {
    case pages
    case page(SettingsSection)
    case repository(SettingsRepositorySummary)
    case repositories
  }

  public struct Result: Equatable, Identifiable {
    public let title: String
    public let section: SettingsSection
    /// The row to mark in the page; `nil` for a page or a repository.
    public let settingID: String?
    /// The keys of a shortcut.
    public var key: String?

    public var id: String { "\(section) \(settingID ?? "")" }
  }

  public struct Group: Equatable, Identifiable {
    public let place: Place
    public let results: [Result]

    public var id: Place { place }
  }

  public static func groups(
    for query: String, entries: [SettingsSearchEntry], shortcuts: ShortcutList,
    repositories: [SettingsRepositorySummary], repositorySettings: [String: RepositorySettings] = [:]
  ) -> [Group] {
    let typed = ShortcutRow.Query(query)
    let words = typed.words
    guard !words.isEmpty else { return [] }
    let found = entries.filter { matches(words, in: [$0.title] + $0.words) }

    let pages = SettingsSection.pages.filter { matches(words, in: [$0.title]) }
      .map { Result(title: $0.title, section: $0, settingID: nil) }
    var groups = [Group(place: .pages, results: pages)]
    for page in SettingsSection.pages {
      var results = found.filter { $0.section == page }.map { result(for: $0, in: page) }
      if page == .shortcuts {
        results += shortcuts.groups.flatMap(\.rows).filter { $0.matches(typed) }
          .map { Result(title: $0.title, section: page, settingID: $0.id, key: $0.isOn ? $0.keys : nil) }
      }
      groups.append(Group(place: .page(page), results: results))
    }
    for repository in repositories {
      guard let settings = repositorySettings[repository.id] else { continue }
      groups.append(Group(place: .repository(repository), results: results(for: words, in: repository, settings)))
    }
    let named = repositories.filter { matches(words, in: [$0.name]) }
      .map { Result(title: $0.name, section: $0.section, settingID: nil) }
    groups.append(Group(place: .repositories, results: named))
    return groups.filter { !$0.results.isEmpty }
  }

  public static func words(in query: String) -> [String] {
    query.split(whereSeparator: \.isWhitespace).map(String.init)
  }

  private static func matches(_ words: [String], in texts: [String]) -> Bool {
    words.allSatisfy { word in texts.contains { $0.localizedStandardContains(word) } }
  }

  /// What a repository has of its own. The rest follows the global value, which its page has.
  private static func results(
    for words: [String], in repository: SettingsRepositorySummary, _ settings: RepositorySettings
  ) -> [Result] {
    let isRemote = repository.host != nil
    var results: [Result] = []
    if repository.isGitRepository {
      results = SettingOverride.overridden(in: settings, isRemote: isRemote)
        .filter { matches(words, in: [$0.label] + $0.searchWords(in: settings)) }
        .map { Result(title: $0.label, section: .repository(repository.id), settingID: $0.settingID) }
    }
    let hooks = ScriptHook.all(isGitRepository: repository.isGitRepository, isRemote: isRemote).filter { hook in
      hook.runs && !settings[keyPath: hook.command].allSatisfy(\.isWhitespace)
        && matches(words, in: [hook.title, "script"] + hook.words)
    }
    return results
      + hooks.map { Result(title: $0.title, section: .repositoryScripts(repository.id), settingID: $0.settingID) }
  }

  private static func result(for entry: SettingsSearchEntry, in section: SettingsSection) -> Result {
    Result(title: entry.title, section: section, settingID: entry.id)
  }
}

extension SettingsRepositorySummary {
  /// Its first page: a folder without git has only scripts.
  @MainActor public var section: SettingsSection { isGitRepository ? .repository(id) : .repositoryScripts(id) }
}
