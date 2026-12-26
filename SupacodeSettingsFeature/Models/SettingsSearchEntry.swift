/// One setting the search in the settings window can find.
public struct SettingsSearchEntry: Identifiable, Equatable {
  public let id: String
  public let title: String
  /// Further words that find it.
  public let words: [String]
  public let section: SettingsSection

  public init(id: String, title: String, words: [String] = [], section: SettingsSection) {
    self.id = id
    self.title = title
    self.words = words
    self.section = section
  }
}
