import Foundation
import SupacodeSettingsShared

/// Finds settings, shortcuts, pages and repositories by plain words.
public enum SettingsSearch {
  /// The heading above results.
  public enum Place: Hashable {
    case pages
    case page(SettingsSection)
    case repositories
    case repository(SettingsRepositorySummary)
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

  /// An entry with a `.repository` or `.repositoryScripts` section, whatever the ID in it, stands for that row in every
  /// repository, and is found where the repository has a value of its own. Its `id` is the key in `supacode.json`.
  public static func groups(
    for query: String, entries: [SettingsSearchEntry], shortcutOverrides: [AppShortcutID: AppShortcutOverride],
    repositories: [SettingsRepositorySummary], repositorySettings: [String: RepositorySettings]
  ) -> [Group] {
    let words = words(in: query)
    guard !words.isEmpty else { return [] }
    let found = entries.filter { matches(words, in: [$0.title] + $0.words) }

    let pages = SettingsSection.pages.filter { matches(words, in: [$0.title]) }
      .map { Result(title: $0.title, section: $0, settingID: nil) }
    var groups = [Group(place: .pages, results: pages)]
    for page in SettingsSection.pages {
      var results = found.filter { $0.section == page }.map { result(for: $0, in: page) }
      if page == .shortcuts { results += shortcuts(matching: words, overrides: shortcutOverrides) }
      groups.append(Group(place: .page(page), results: results))
    }
    let named = repositories.filter { matches(words, in: [$0.name]) }
      .map { Result(title: $0.name, section: $0.section, settingID: nil) }
    groups.append(Group(place: .repositories, results: named))

    let repositoryEntries = found.filter { $0.section.repositoryID != nil }
    if !repositoryEntries.isEmpty {
      for repository in repositories {
        let own = repositorySettings[repository.id].map(ownKeys) ?? []
        let results = repositoryEntries.filter { own.contains($0.id) }
          .map { result(for: $0, in: $0.section.moved(to: repository)) }
        groups.append(Group(place: .repository(repository), results: results))
      }
    }
    return groups.filter { !$0.results.isEmpty }
  }

  public static func words(in query: String) -> [String] {
    query.split(whereSeparator: \.isWhitespace).map(String.init)
  }

  private static func matches(_ words: [String], in texts: [String]) -> Bool {
    words.allSatisfy { word in texts.contains { $0.localizedStandardContains(word) } }
  }

  private static func result(for entry: SettingsSearchEntry, in section: SettingsSection) -> Result {
    Result(title: entry.title, section: section, settingID: entry.id)
  }

  private static func shortcuts(
    matching words: [String], overrides: [AppShortcutID: AppShortcutOverride]
  ) -> [Result] {
    AppShortcuts.all.filter(\.isCustomizable).compactMap { shortcut in
      let key = shortcut.effective(from: overrides)?.display
      guard matches(words, in: [shortcut.displayName, key ?? ""]) else { return nil }
      let id = "shortcut.\(shortcut.id.codingKey.stringValue)"
      return Result(title: shortcut.displayName, section: .shortcuts, settingID: id, key: key)
    }
  }

  private static func ownKeys(of settings: RepositorySettings) -> Set<String> {
    let standard = RepositorySettings.default.storedFields
    return Set(settings.storedFields.filter { $0.value != standard[$0.key] }.keys)
  }
}

extension SettingsRepositorySummary {
  /// Its first page: a folder without git has only scripts.
  @MainActor public var section: SettingsSection { isGitRepository ? .repository(id) : .repositoryScripts(id) }
}

extension SettingsSection {
  fileprivate func moved(to repository: SettingsRepositorySummary) -> SettingsSection {
    if case .repository = self { return .repository(repository.id) }
    return .repositoryScripts(repository.id)
  }
}
