import SupacodeSettingsShared
import SwiftUI

/// "2 repositories differ" beside a global value; lists them, and each opens its page.
struct RepositoriesDifferView: View {
  struct Row: Equatable, Identifiable {
    let repository: SettingsRepositorySummary
    let value: String

    var id: String { repository.id }
  }

  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  @State private var isOpen = false
  /// The setting they differ in.
  let label: String
  let rows: [Row]
  let open: (SettingsSection) -> Void

  /// The repositories whose own value is not the global one.
  static func rows<Value: Equatable>(
    _ repositories: [SettingsRepositorySummary], settings: [String: RepositorySettings], global: Value,
    title: (Value) -> String, own: (RepositorySettings) -> Value?
  ) -> [Row] {
    repositories.filter(\.isGitRepository).compactMap { repository in
      guard let value = settings[repository.id].flatMap(own), value != global else { return nil }
      return Row(repository: repository, value: title(value))
    }
  }

  var body: some View {
    if !rows.isEmpty {
      KitButton(
        rows.count == 1 ? "1 repository differs" : "\(rows.count) repositories differ", kind: .plain,
        help: "Show these repositories"
      ) { isOpen = true }
      .popover(isPresented: $isOpen, arrowEdge: .bottom) { list }
    }
  }

  private var list: some View {
    let height = metrics.scaled(26)
    return VStack(alignment: .leading, spacing: 0) {
      Text(label).foregroundStyle(theme.text2)
        .padding(.horizontal, metrics.space2)
        .padding(.bottom, metrics.scaled(6))
      ScrollView {
        VStack(alignment: .leading, spacing: 0) { ForEach(rows) { button($0, height: height) } }
      }
      .kitScrollLine()
      .frame(height: height * CGFloat(min(rows.count, 12)))
    }
    .kitFont(.body)
    .foregroundStyle(theme.text)
    .padding(metrics.space3)
    .frame(width: metrics.scaled(300))
    .presentationBackground(theme.raised)
  }

  private func button(_ row: Row, height: CGFloat) -> some View {
    Button {
      isOpen = false
      open(row.repository.section)
    } label: {
      KitRow(.text(row.repository.name), mark: .stripe(row.repository.color), height: height) {
        Text(row.value).foregroundStyle(theme.text2).lineLimit(1)
        KitIcon(.right).foregroundStyle(theme.text2)
      }
    }
    .buttonStyle(.plain)
    .help("Open the settings of \(row.repository.name)")
  }
}
