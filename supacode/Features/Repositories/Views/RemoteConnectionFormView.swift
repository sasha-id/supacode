import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// Add / edit form for a remote (SSH) repository connection. Renaming is handled in the sidebar, so there is no
/// display-name field.
struct RemoteConnectionFormView: View {
  private enum Field { case host, folder }

  @Bindable var store: StoreOf<RemoteConnectionFormFeature>
  @FocusState private var focus: Field?
  /// Set by the arrow keys. Return then picks the host instead of connecting.
  @State private var highlighted: Int?

  var body: some View {
    KitDialog(
      store.isEditing ? "Edit Connection" : "Connect to Remote Host",
      actions: [
        .cancel { store.send(.cancelButtonTapped) },
        .confirm(
          store.submitTitle, key: highlighted == nil ? .returnKey : .none, isDisabled: !store.canSubmit
        ) { store.send(.submitButtonTapped) },
      ]
    ) {
      KitForm {
        hostRows
        folderRows
        if store.showsAdvanced {
          KitDisclosure("Advanced", isExpanded: $store.showsAdvanced).gridCellColumns(2)
          RemoteConnectionAdvancedRows(store: store)
        }
      }
      .disabled(store.isValidating)
      if !store.showsAdvanced {
        KitDisclosure("Advanced", isExpanded: $store.showsAdvanced).disabled(store.isValidating)
      }
    } accessory: {
      if store.isValidating { RemoteConnectionProgress(host: store.trimmedServer) }
    }
    .task {
      focus = .host
      await store.send(.task).finish()
    }
    .onChange(of: store.server) { highlighted = nil }
    // Being disabled took the focus from the field.
    .onChange(of: store.isValidating) {
      if !store.isValidating { focus = store.problem == .noFolder ? .folder : .host }
    }
  }

  @ViewBuilder private var hostRows: some View {
    let suggestions = store.suggestions
    KitFormRow("Host") {
      KitTextField("Name or address", text: $store.server, isWrong: store.hostNote != nil)
        .focused($focus, equals: .host)
        .onKeyPress(.downArrow) { move(by: 1) }
        .onKeyPress(.upArrow) { move(by: -1) }
        .onKeyPress(.return) { pick() }
    }
    if let note = store.hostNote { KitFormNote(error: note.error, fix: note.fix) }
    if !suggestions.isEmpty {
      GridRow {
        Color.clear.frame(width: 0, height: 0)
        SSHConfigHostList(hosts: suggestions, highlighted: current) { pick($0) }
      }
    }
  }

  @ViewBuilder private var folderRows: some View {
    KitFormRow("Folder") {
      KitTextField("~", text: $store.remotePath, isWrong: store.folderNote != nil)
        .focused($focus, equals: .folder)
    }
    if let note = store.folderNote { KitFormNote(error: note.error, fix: note.fix) }
  }

  /// The first host is marked while nothing is typed.
  private var current: Int? {
    highlighted ?? (store.trimmedServer.isEmpty ? 0 : nil)
  }

  private func move(by step: Int) -> KeyPress.Result {
    let count = store.suggestions.count
    guard count > 0 else { return .ignored }
    highlighted = min(max((current ?? -1) + step, 0), count - 1)
    return .handled
  }

  private func pick() -> KeyPress.Result {
    let suggestions = store.suggestions
    guard let current, suggestions.indices.contains(current) else { return .ignored }
    pick(suggestions[current].alias)
    return .handled
  }

  private func pick(_ alias: String) {
    store.send(.set(\.server, alias))
  }
}

private struct RemoteConnectionProgress: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let host: String

  var body: some View {
    HStack(spacing: metrics.scaled(6)) {
      KitStatusMark(.working)
      Text("Connecting to \(host)…").lineLimit(1).truncationMode(.middle)
    }
    .foregroundStyle(theme.text2)
    .accessibilityElement(children: .combine)
  }
}

private struct RemoteConnectionAdvancedRows: View {
  @Environment(\.kitMetrics) private var metrics
  @Bindable var store: StoreOf<RemoteConnectionFormFeature>

  var body: some View {
    let config = store.configHost
    KitFormRow("User") {
      KitTextField(config?.user.map { "\($0), from your SSH config" } ?? "", text: $store.username)
    }
    KitFormRow("Port") {
      KitTextField(config?.port ?? "22", text: $store.port, isWrong: store.portNote != nil)
        .frame(width: metrics.scaled(90))
    }
    if let note = store.portNote { KitFormNote(error: note.error, fix: note.fix) }
  }
}

private struct SSHConfigHostList: View {
  private static let mostRows = 6

  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let hosts: [SSHConfigHost]
  let highlighted: Int?
  let onPick: (String) -> Void

  var body: some View {
    let current = highlighted.flatMap { hosts.indices.contains($0) ? hosts[$0].id : nil }
    VStack(alignment: .leading, spacing: 0) {
      KitHeading("From your SSH config", count: hosts.count, isOpaque: false)
      ScrollViewReader { proxy in
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(hosts) { host in
              KitMenuRow(
                host.alias, mark: .icon(.remote), isHighlighted: host.id == current, action: { onPick(host.alias) },
                end: { if let user = host.user { Text(user).lineLimit(1) } }
              )
              .help("Use \(host.alias)")
            }
          }
        }
        .scrollBounceBehavior(.basedOnSize)
        .kitScrollLine()
        .frame(height: metrics.menuRow * CGFloat(min(hosts.count, Self.mostRows)))
        .onChange(of: current) { if let current { proxy.scrollTo(current) } }
      }
    }
    .padding(metrics.space1)
    .overlay {
      RoundedRectangle(cornerRadius: KitMetrics.controlRadius).strokeBorder(theme.line).allowsHitTesting(false)
    }
    .padding(.top, -metrics.scaled(5))
  }
}
