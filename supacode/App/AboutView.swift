import AppKit
import ComposableArchitecture
import SupacodeSettingsFeature
import SupacodeSettingsShared
import SwiftUI

struct AboutView: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  private let build = BuildIdentity(info: Bundle.main.infoDictionary ?? [:])

  var body: some View {
    VStack(spacing: metrics.scaled(5)) {
      Image(nsImage: NSApplication.shared.applicationIconImage)
        .resizable()
        .frame(width: metrics.scaled(56), height: metrics.scaled(56))
        .padding(.bottom, metrics.space2)
        .accessibilityHidden(true)
      Text("Supacode")
        .kitFont(.title)
        .foregroundStyle(theme.text)
      if let version = build.version {
        Text(version)
      }
      if let commit = build.commit {
        Text("Commit \(commit)").kitFont(.mono)
      }
      Text("An independent version.")
        .padding(.top, metrics.scaled(10))
    }
    .kitFont(.body)
    .foregroundStyle(theme.text2)
    .multilineTextAlignment(.center)
    .padding(.horizontal, metrics.scaled(28))
    .padding(.top, metrics.scaled(18))
    .padding(.bottom, metrics.space5)
    .frame(width: metrics.scaled(300))
    .background(theme.raised, ignoresSafeAreaEdges: .all)
  }
}

/// What the app was built from, as far as the build wrote it down.
nonisolated struct BuildIdentity: Equatable {
  /// "Version 0.12.6 (164)".
  let version: String?
  /// Nil in a build that did not come from `make`.
  let commit: String?

  init(info: [String: Any]) {
    let number = info["CFBundleVersion"] as? String
    version = (info["CFBundleShortVersionString"] as? String).map { short in
      "Version \(short)" + (number.map { " (\($0))" } ?? "")
    }
    commit = (info["SupacodeCommit"] as? String).flatMap { $0.isEmpty ? nil : $0 }
  }
}

struct AboutMenuButton: View {
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    Button("About Supacode") { openWindow(id: WindowID.about) }
      .help("Show the version of this app")
  }
}

struct HelpMenuItems: View {
  let store: StoreOf<AppFeature>
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    Button("Keyboard Shortcuts") {
      store.send(.settings(.setSelection(.shortcuts)))
      openWindow(id: WindowID.settings)
    }
    .help("Show and change the keyboard shortcuts")
    Button("Command and Link Reference") { openWindow(id: WindowID.cliReference) }
      .help("Show what the command line and links can do")
  }
}
