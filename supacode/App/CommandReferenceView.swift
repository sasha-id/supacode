import AppKit
import ComposableArchitecture
import SupacodeSettingsFeature
import SupacodeSettingsShared
import SwiftUI

/// The window that says what the command line and links can do.
struct CommandReferenceView: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  @State private var query = ""
  @State private var form = CommandReference.Form.commands
  @State private var showsOutdated = false
  /// The topic at the top of the page. Scrolling changes it, and changing it scrolls.
  @State private var topic: CommandReference.Topic?
  /// Kept, so that scrolling does not search again.
  @State private var words: [String] = []
  @State private var sections = CommandReference.sections(matching: "", as: .commands, withOutdated: false)

  var body: some View {
    HStack(spacing: 0) {
      sidebar.frame(width: metrics.scaled(210))
      page
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .kitPanel()
        .padding([.vertical, .trailing], 6)
    }
    .background(theme.frame)
    .ignoresSafeArea(.container, edges: .top)
    .toolbar {
      // Puts the window's buttons where the settings window has them.
      ToolbarItem(placement: .principal) { Color.clear.frame(width: 0, height: 0) }
    }
    .frame(minWidth: 640, minHeight: 360)
    .onChange(of: query) {
      search()
      topic = sections.first?.topic
    }
    .onChange(of: form) { search() }
    .onChange(of: showsOutdated) { search() }
  }

  private func search() {
    words = SettingsSearch.words(in: query)
    sections = CommandReference.sections(matching: query, as: form, withOutdated: showsOutdated)
  }

  private var sidebar: some View {
    let isSearching = !words.isEmpty
    let selected = sections.first { $0.topic == topic } ?? sections.first
    return VStack(alignment: .leading, spacing: 1) {
      KitSearchField("Search", text: $query).padding(.bottom, metrics.scaled(7))
      ForEach(sections) { section in
        Button {
          topic = section.topic
        } label: {
          KitRow(
            .text(section.topic.rawValue), height: metrics.settingsSidebarRow,
            isSelected: !isSearching && section.topic == selected?.topic
          ) {
            if isSearching {
              Text(section.entries.count, format: .number).kitFont(.mono).foregroundStyle(theme.text2)
            }
          }
        }
        .buttonStyle(.plain)
      }
      Spacer(minLength: metrics.space2)
      Toggle("Show outdated ones", isOn: $showsOutdated)
        .toggleStyle(.kitCheckbox)
        .help("Also show commands and links that will be removed")
        .padding(.horizontal, metrics.space2)
    }
    .padding([.horizontal, .bottom], metrics.scaled(10))
    // The window's buttons lie on top of it.
    .padding(.top, metrics.toolbar)
  }

  private var page: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: metrics.space3) {
        Text("Command and Link Reference").kitFont(.page).lineLimit(1).accessibilityAddTraits(.isHeader)
        Spacer(minLength: 0)
        KitSegmented("Show as", selection: $form, options: CommandReference.Form.allCases, title: \.rawValue)
      }
      .padding(.top, metrics.scaled(18))
      .padding(.leading, metrics.scaled(28))
      .padding(.trailing, metrics.scaled(20))
      if sections.isEmpty {
        KitEmptyState("No results for “\(shownQuery)”", text: "Try another word, such as “tab” or “archive”.")
      } else {
        list
      }
    }
    .foregroundStyle(theme.text)
  }

  private var list: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        if words.isEmpty {
          Text(hint).kitFont(.body).foregroundStyle(theme.text2).padding(.top, metrics.space2)
        }
        VStack(alignment: .leading, spacing: 0) {
          ForEach(sections) { section in
            KitSettingsSection(section.topic.rawValue) {
              ForEach(section.entries) { ReferenceRow(entry: $0, form: form, words: words) }
            }
          }
        }
        .scrollTargetLayout()
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, metrics.scaled(28))
      .padding(.bottom, metrics.space5)
    }
    .scrollPosition(id: $topic, anchor: .top)
    .kitScrollLine()
  }

  private var hint: String {
    switch form {
    case .commands:
      "Parts in [brackets] can be left out. Worktree and repository commands then use those of their terminal, "
        + "tab and pane commands whatever has the focus in Supacode. "
        + "Agents and scripts should always name them with -w, -t and -p."
    case .links:
      "Links need the IDs that the List commands print. Other text has to be encoded: a space is %20. "
        + "Parts in [brackets] can be left out."
    }
  }

  private var shownQuery: String { query.count <= 30 ? query : "\(query.prefix(30))…" }
}

private struct ReferenceRow: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let entry: CommandReference.Entry
  let form: CommandReference.Form
  let words: [String]
  @State private var copied: String?

  var body: some View {
    let text = entry.text(as: form) ?? ""
    HStack(spacing: metrics.space3) {
      VStack(alignment: .leading, spacing: metrics.scaled(3)) {
        HStack(alignment: .firstTextBaseline, spacing: metrics.space2) {
          Text(marked(AttributedString(entry.title))).kitFont(.large)
          if form == .links, entry.linkAsksFirst { note("Asks first") }
          if let replacement = entry.replacement { note("Outdated, use “\(replacement)”") }
        }
        Text(marked(code(text))).kitFont(.body).monospaced().textSelection(.enabled)
      }
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
      if copied == text {
        HStack(spacing: metrics.scaled(6)) {
          KitIcon(.check)
          Text("Copied").kitFont(.body)
        }
        .foregroundStyle(theme.text2)
      } else {
        KitToolButton(.copy, label: form == .links ? "Copy link" : "Copy command") {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(text, forType: .string)
          copied = text
        }
      }
    }
    .padding(.vertical, metrics.scaled(7))
    .frame(minHeight: metrics.scaled(48))
    .overlay(alignment: .top) { theme.line.frame(height: 1) }
    .task(id: copied) {
      guard copied != nil, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
      copied = nil
    }
  }

  private func note(_ text: String) -> some View {
    Text(text).kitFont(.small).foregroundStyle(theme.text2)
  }

  /// What can be left out is dimmed.
  private func code(_ text: String) -> AttributedString {
    var result = AttributedString()
    var rest = Substring(text)
    while let start = rest.firstIndex(of: "["), let end = rest[start...].firstIndex(of: "]") {
      result += AttributedString(String(rest[..<start]))
      var optional = AttributedString(String(rest[start...end]))
      optional.swiftUI.foregroundColor = theme.text2
      result += optional
      rest = rest[rest.index(after: end)...]
    }
    return result + AttributedString(String(rest))
  }

  /// What was typed is bold and underlined.
  private func marked(_ text: AttributedString) -> AttributedString {
    var text = text
    for word in words {
      guard let range = text.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }
      text[range].inlinePresentationIntent = .stronglyEmphasized
      text[range].swiftUI.underlineStyle = .single
    }
    return text
  }
}

// MARK: - Link to window

/// Opens the reference when the reducer sets `isDeeplinkReferenceRequested`.
private struct OpenReferenceBridge: ViewModifier {
  @Environment(\.openWindow) private var openWindow
  let store: StoreOf<AppFeature>

  func body(content: Content) -> some View {
    content
      .onChange(of: store.isDeeplinkReferenceRequested, initial: true) { _, requested in
        guard requested else { return }
        openWindow(id: WindowID.reference)
        store.send(.deeplinkReferenceOpened)
      }
  }
}

extension View {
  func openReferenceOnRequest(store: StoreOf<AppFeature>) -> some View {
    modifier(OpenReferenceBridge(store: store))
  }
}
