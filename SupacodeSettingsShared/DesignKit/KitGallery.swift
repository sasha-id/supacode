#if DEBUG
  import SwiftUI

  /// Every part of the kit on one page, to compare with the drawings.
  struct KitGallery: View {
    @Environment(\.kitTheme) private var theme
    @State private var filter = StatusFilter.all
    @State private var isOn = true
    @State private var isOff = false
    @State private var isExpanded = false
    @State private var search = ""
    @State private var branch = "feature/print..view"
    @State private var size = "Regular"

    private let counts = StatusCounts([.waiting, .waiting, .failed, .working, .working, .finished, .idle])
    private static let tails = KitNameShortener.tailLengths(in: names)
    private static let names = [
      "bugfix/stop-map-tiles-reloading-when-the-window-resizes",
      "bugfix/stop-map-tiles-reloading-when-the-language-changes",
      "bugfix/marker-labels-overlap-on-small-screens",
      "feature/legend-panel",
      "main",
    ]

    var body: some View {
      HStack(alignment: .top, spacing: 16) {
        VStack(alignment: .leading, spacing: 12) {
          sidebar
          marks
        }
        .frame(width: 344)
        VStack(alignment: .leading, spacing: 12) {
          controls
          tabs
          settings
          messages
        }
        .frame(width: 420)
        VStack(alignment: .leading, spacing: 16) {
          deleteDialog.kitSurface(.dialog)
          formDialog.kitSurface(.dialog)
          menu
        }
      }
      .padding(16)
      .background(theme.frame)
    }

    private var sidebar: some View {
      VStack(alignment: .leading, spacing: 0) {
        KitSearchField("Go to worktree", text: $search, key: "⌘P")
        KitFilterBar(counts: counts, selection: $filter).padding(.top, 4)
        KitHeading("Needs you", count: 1) { KitKeyHint("⇧⌘U") }
        KitRow(.name(Self.names[1]), mark: .status(.waiting), repository: "atlas-web", age: "6m", isSelected: true)
        KitRow(
          .name("feature/monthly-statements"), mark: .status(.waiting), subtitle: "ledger-api, Codex",
          note: "Which rounding rule should statements use?", age: "9m")
        KitDivider()
        KitRow(
          .repository("status-page", color: .yellow, branch: "main"), mark: .status(.idle), age: "4d")
        KitHeading(
          repository: "ledger-api", color: .orange, count: 8, isExpanded: $isExpanded
        ) {
          KitStatusCounts(counts)
        }
        KitHeading(repository: "atlas-web", color: .blue, count: 24, isExpanded: $isOn)
        ForEach(Self.names, id: \.self) { name in
          KitRow(.name(name, tail: Self.tails[name]), mark: .status(.working), age: "now", level: 1)
        }
        KitRow(.name("two-levels-down"), mark: .status(.idle), age: "2d", level: 2)
        KitRow(.text("ledger-api"), mark: .stripe(.orange))
        KitRow(.name("docs/getting-started"), mark: .status(.finished), age: "4d", isDimmed: true, isFocused: true)
      }
    }

    private var marks: some View {
      VStack(alignment: .leading, spacing: 8) {
        HStack { ForEach(ActivityStatus.allCases, id: \.self) { KitStatusMark($0) } }
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(20), spacing: 4), count: 13), alignment: .leading) {
          ForEach(KitIcon.Name.allCases, id: \.self) { KitIcon($0) }
        }
        HStack {
          KitLineCounts(added: 412, removed: 96)
          KitPullRequestNumber(318, sigil: "#")
          KitPullRequestNumber(27, sigil: "!")
        }
        ScrollView {
          VStack(alignment: .leading, spacing: 0) {
            ForEach(1..<40, id: \.self) { KitRow(.text("Row \($0)"), mark: .blank) }
          }
        }
        .frame(height: 120)
        .kitScrollLine(marks: [KitScrollMark(position: 0.6), KitScrollMark(position: 0.8, status: .failed)])
      }
    }

    private var controls: some View {
      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 8) {
          KitButton("Archive Instead") {}
          KitButton("Create", kind: .primary, key: "↩") {}
          KitButton("Delete", kind: .destructive, icon: .trash) {}
          KitButton("Settings…", kind: .plain) {}
        }
        HStack(spacing: 8) {
          KitToolButton(.bell, label: "Notifications", key: "⌥⌘N", count: 5, isOn: true) {}
          KitToolButton(.gear, label: "Settings", key: "⌘,") {}
          KitToolMenu(.more, label: "More") { Button("Reveal in Finder") {} }
          Button {
          } label: {
            KitLineCounts(added: 31, removed: 9)
          }
          .buttonStyle(KitChipButtonStyle())
          KitPicker("Text size", selection: $size, options: ["Regular", "Large"]) { $0 }
          KitSegmented("Text size", selection: $size, options: ["Regular", "Large"]) { $0 }
        }
        HStack(spacing: 12) {
          Toggle("On", isOn: $isOn).toggleStyle(.kitSwitch)
          Toggle("Off", isOn: $isOff).toggleStyle(.kitSwitch)
          Toggle("Ignored files", isOn: $isOn).toggleStyle(.kitCheckbox)
          Toggle("Untracked files", isOn: $isOff).toggleStyle(.kitCheckbox)
          Toggle("Banner", isOn: $isOn).toggleStyle(.kitRadio)
        }
      }
    }

    private var tabs: some View {
      HStack(spacing: 2) {
        KitTab("Offline map tiles", number: 1, status: .waiting, isSelected: true)
        KitTab("npm run dev", number: 2, status: .working, isSelected: false)
        KitTab("zsh", number: 3, status: .idle, isSelected: false)
        KitToolButton(.plus, label: "New Tab", key: "⌘T") {}
      }
      .padding(5)
      .frame(maxWidth: .infinity, alignment: .leading)
      .kitPanel(isFocused: true)
    }

    private var settings: some View {
      KitSettingsSection("Cleaning up") {
        KitSettingsRow("Fetch first", error: "The server did not answer.") {
          Toggle("Fetch first", isOn: $isOn).toggleStyle(.kitSwitch)
        }
        KitSettingsRow("Delete archived worktrees", note: "Changes never committed are lost.", isMarked: true) {
          KitPopup("Delete archived worktrees", value: "After 7 days") {}
        }
      }
      .padding(.horizontal, 20)
      .padding(.bottom, 12)
      .kitPanel()
    }

    private var messages: some View {
      VStack(spacing: 12) {
        KitMessage("Archived", detail: "chore/remove-legacy-export", mark: .icon(.archive), isInline: true) {
          KitButton("Undo", icon: .undo) {}
        } onDismiss: {
        }
        KitMessage("The connection was lost", mark: .status(.failed), onDismiss: {})
        KitEmptyState("No repositories yet", text: "Drop a folder here, or add one.", icon: .folder) {
          KitButton("Add Repository…", key: "⇧⌘O") {}
        }
      }
    }

    private var deleteDialog: some View {
      KitDialog(
        "Delete feature/offline-map-tiles?",
        text: "This cannot be undone. These exist only in this worktree and will be lost:", width: 460,
        actions: [.other("Archive Instead") {}, .cancel {}, .destructive("Delete Worktree") {}]
      ) {
        KitFactList([
          KitFact(
            "3 changed files", mark: .icon(.diff), detail: "src/tiles/TileStore.ts, package.json", isMonospaced: true),
          KitFact("Claude Code needs you", mark: .status(.waiting), detail: "It will be stopped"),
        ])
      }
    }

    private var formDialog: some View {
      KitDialog("New Worktree", actions: [.cancel {}, .confirm("Create", isDisabled: true) {}]) {
        KitForm {
          KitFormRow("Repository") { KitPopup("Repository", value: "atlas-web") {} }
          KitFormRow("Name") { KitTextField("swift-heron", text: $branch, isWrong: true) }
          KitFormNote(error: "A branch name cannot contain two dots in a row.")
        }
        KitDisclosure("Advanced", isExpanded: $isExpanded)
      } accessory: {
        Toggle("Add another", isOn: $isOff).toggleStyle(.kitCheckbox)
      }
    }

    private var menu: some View {
      VStack(alignment: .leading, spacing: 0) {
        KitMenuHeading("Not in view")
        KitMenuRow("Upgrade map library", mark: .status(.waiting), key: "⌘9", isHighlighted: true) {}
        KitMenuRow("Benchmark zoom", mark: .status(.working)) {
        } end: {
          Text("Kimi Code")
        }
        KitMenuDivider()
        KitMenuRow("Rename", mark: .icon(.edit)) {}.disabled(true)
        KitMenuRow("Close", mark: .icon(.close), isDestructive: true) {}
      }
      .frame(width: 300)
      .kitSurface(.menu)
    }
  }

  #Preview("Dark") {
    KitGallery()
      .kitTheme(
        KitTheme(
          background: NSColor(srgbRed: 35 / 255, green: 35 / 255, blue: 49 / 255, alpha: 1),
          foreground: NSColor(srgbRed: 205 / 255, green: 209 / 255, blue: 227 / 255, alpha: 1)))
  }

  #Preview("Light") {
    KitGallery()
      .kitTheme(
        KitTheme(
          background: NSColor(srgbRed: 251 / 255, green: 251 / 255, blue: 254 / 255, alpha: 1),
          foreground: NSColor(srgbRed: 43 / 255, green: 43 / 255, blue: 61 / 255, alpha: 1)))
  }

  #Preview("System colours, extra large") {
    KitGallery().kitTheme(nil).appChromeTextSize(.extraLarge)
  }
#endif
