import SupacodeSettingsShared
import SwiftUI

/// The colours of the kit, side by side. Another one in use stands behind them.
struct ColorSwatchRow: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let selected: RepositoryColor
  let choose: (RepositoryColor) -> Void

  var body: some View {
    let predefined = RepositoryColor.predefined
    HStack(spacing: metrics.space1) {
      ForEach(predefined + (predefined.contains(selected) ? [] : [selected]), id: \.rawValue) { color in
        Button {
          choose(color)
        } label: {
          RoundedRectangle(cornerRadius: KitMetrics.rowRadius)
            .fill(theme.color(for: color))
            .frame(width: metrics.scaled(10), height: metrics.scaled(10))
            .frame(width: metrics.scaled(20), height: metrics.scaled(20))
            .overlay {
              if color == selected {
                RoundedRectangle(cornerRadius: KitMetrics.controlRadius).strokeBorder(theme.text2)
              }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(color.displayName)
        .accessibilityLabel(color.displayName)
        .accessibilityAddTraits(color == selected ? .isSelected : [])
      }
    }
  }
}
