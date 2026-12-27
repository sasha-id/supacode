import AppKit
import SupacodeSettingsShared
import SwiftUI

struct SplitView<L: View, R: View>: View {
  let direction: SplitDirection
  let resizeIncrements: CGSize
  let left: L
  let right: R
  let onResize: (Double) -> Void
  let onEqualize: () -> Void
  let minSize: CGFloat = 10
  // Fraction of the container the left/top child occupies, matching
  // `SplitTree.Split.ratio`; a plain value, not a closure binding, so the
  // children re-evaluate only when the ratio actually changes.
  let ratio: Double
  // The gap between two panes, and the whole of it can be dragged.
  private let splitterVisibleSize: CGFloat = 6
  private let splitterInvisibleSize: CGFloat = 0

  var body: some View {
    GeometryReader { geo in
      let leftRect = leftRect(for: geo.size)
      let rightRect = rightRect(for: geo.size, leftRect: leftRect)
      let splitterPoint = splitterPoint(for: geo.size, leftRect: leftRect)

      ZStack(alignment: .topLeading) {
        left
          .frame(width: leftRect.size.width, height: leftRect.size.height)
          .offset(x: leftRect.origin.x, y: leftRect.origin.y)
        right
          .frame(width: rightRect.size.width, height: rightRect.size.height)
          .offset(x: rightRect.origin.x, y: rightRect.origin.y)
        SplitDivider(
          direction: direction,
          visibleSize: splitterVisibleSize,
          invisibleSize: splitterInvisibleSize
        )
        .position(splitterPoint)
        .gesture(dragGesture(geo.size))
        .onTapGesture(count: 2) {
          onEqualize()
        }
      }
    }
  }

  init(
    _ direction: SplitDirection,
    ratio: Double,
    resizeIncrements: CGSize = .init(width: 1, height: 1),
    @ViewBuilder left: (() -> L),
    @ViewBuilder right: (() -> R),
    onResize: @escaping (Double) -> Void,
    onEqualize: @escaping () -> Void
  ) {
    self.direction = direction
    self.ratio = ratio
    self.resizeIncrements = resizeIncrements
    self.left = left()
    self.right = right()
    self.onResize = onResize
    self.onEqualize = onEqualize
  }

  private func dragGesture(_ size: CGSize) -> some Gesture {
    DragGesture()
      .onChanged { gesture in
        switch direction {
        case .horizontal:
          let new = min(max(minSize, gesture.location.x), size.width - minSize)
          onResize(Double(new / size.width))
        case .vertical:
          let new = min(max(minSize, gesture.location.y), size.height - minSize)
          onResize(Double(new / size.height))
        }
      }
  }

  func leftRect(for size: CGSize) -> CGRect {
    var result = CGRect(x: 0, y: 0, width: size.width, height: size.height)
    switch direction {
    case .horizontal:
      result.size.width *= CGFloat(ratio)
      result.size.width = max(0, result.size.width - splitterVisibleSize / 2)
      result.size.width -= result.size.width.truncatingRemainder(dividingBy: resizeIncrements.width)
    case .vertical:
      result.size.height *= CGFloat(ratio)
      result.size.height = max(0, result.size.height - splitterVisibleSize / 2)
      result.size.height -= result.size.height.truncatingRemainder(
        dividingBy: resizeIncrements.height)
    }
    return result
  }

  func rightRect(for size: CGSize, leftRect: CGRect) -> CGRect {
    var result = CGRect(x: 0, y: 0, width: size.width, height: size.height)
    switch direction {
    case .horizontal:
      result.origin.x += leftRect.size.width
      result.origin.x += splitterVisibleSize
      result.size.width = max(0, size.width - result.origin.x)
    case .vertical:
      result.origin.y += leftRect.size.height
      result.origin.y += splitterVisibleSize
      result.size.height = max(0, size.height - result.origin.y)
    }
    return result
  }

  func splitterPoint(for size: CGSize, leftRect: CGRect) -> CGPoint {
    switch direction {
    case .horizontal:
      return CGPoint(x: leftRect.size.width + splitterVisibleSize / 2, y: size.height / 2)
    case .vertical:
      return CGPoint(x: size.width / 2, y: leftRect.size.height + splitterVisibleSize / 2)
    }
  }

  private struct SplitDivider: View {
    let direction: SplitDirection
    let visibleSize: CGFloat
    let invisibleSize: CGFloat
    @Environment(\.kitTheme) private var theme
    @State private var isHovered = false
    var body: some View {
      ZStack {
        Rectangle()
          .fill(theme.frame)
          .frame(width: visibleWidth, height: visibleHeight)
        if isHovered {
          Rectangle()
            .fill(theme.text2)
            .frame(width: direction == .horizontal ? 2 : nil, height: direction == .vertical ? 2 : nil)
        }
      }
      .frame(width: hitboxWidth, height: hitboxHeight)
      .contentShape(.rect)
      .onHover { hovering in
        guard hovering != isHovered else { return }
        isHovered = hovering
        if hovering {
          hoverCursor.push()
        } else {
          NSCursor.pop()
        }
      }
      .onDisappear {
        if isHovered {
          isHovered = false
          NSCursor.pop()
        }
      }
    }

    private var hoverCursor: NSCursor {
      switch direction {
      case .horizontal:
        return .resizeLeftRight
      case .vertical:
        return .resizeUpDown
      }
    }

    private var visibleWidth: CGFloat? {
      switch direction {
      case .horizontal:
        return visibleSize
      case .vertical:
        return nil
      }
    }

    private var visibleHeight: CGFloat? {
      switch direction {
      case .horizontal:
        return nil
      case .vertical:
        return visibleSize
      }
    }

    private var hitboxWidth: CGFloat? {
      switch direction {
      case .horizontal:
        return visibleSize + invisibleSize
      case .vertical:
        return nil
      }
    }

    private var hitboxHeight: CGFloat? {
      switch direction {
      case .horizontal:
        return nil
      case .vertical:
        return visibleSize + invisibleSize
      }
    }
  }
}
