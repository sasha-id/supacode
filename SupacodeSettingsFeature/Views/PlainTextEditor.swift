import AppKit
import SwiftUI

/// A monospaced editor with line numbers.
struct PlainTextEditor: NSViewRepresentable {
  static let inset: CGFloat = 7

  @Binding var text: String
  let fontSize: CGFloat
  let color: Color
  let numberColor: Color

  func makeCoordinator() -> Coordinator {
    Coordinator(text: $text)
  }

  func makeNSView(context: Context) -> NSScrollView {
    // TextKit 1, for the place of each line.
    let textView = NumberedTextView(usingTextLayoutManager: false)
    textView.delegate = context.coordinator
    textView.drawsBackground = false
    textView.isRichText = false
    textView.importsGraphics = false
    textView.allowsUndo = true
    textView.isAutomaticDashSubstitutionEnabled = false
    textView.isAutomaticQuoteSubstitutionEnabled = false
    textView.isAutomaticTextReplacementEnabled = false
    textView.minSize = NSSize(width: 0, height: 0)
    textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    textView.isVerticallyResizable = true
    textView.isHorizontallyResizable = false
    textView.autoresizingMask = [.width]
    textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
    textView.textContainer?.widthTracksTextView = true
    textView.string = text

    let scrollView = NSScrollView(frame: .zero)
    scrollView.drawsBackground = false
    scrollView.borderType = .noBorder
    scrollView.hasVerticalScroller = true
    scrollView.hasHorizontalScroller = false
    scrollView.autohidesScrollers = true
    scrollView.documentView = textView
    return scrollView
  }

  func updateNSView(_ nsView: NSScrollView, context: Context) {
    guard let textView = nsView.documentView as? NumberedTextView else { return }
    context.coordinator.text = $text
    if textView.string != text {
      textView.string = text
      // They are for the text before.
      textView.undoManager?.removeAllActions()
    }
    let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
    if textView.font != font {
      textView.font = font
      textView.textContainerInset = NSSize(width: fontSize * 2.5, height: Self.inset)
    }
    textView.textColor = NSColor(color)
    textView.insertionPointColor = NSColor(color)
    textView.numberColor = NSColor(numberColor)
  }

  final class Coordinator: NSObject, NSTextViewDelegate {
    var text: Binding<String>

    init(text: Binding<String>) {
      self.text = text
    }

    func textDidChange(_ notification: Notification) {
      guard let textView = notification.object as? NSTextView else { return }
      text.wrappedValue = textView.string
      // The numbers below a new line move too.
      textView.needsDisplay = true
    }
  }
}

/// Draws the number of each line in the margin at its left.
private final class NumberedTextView: NSTextView {
  var numberColor = NSColor.secondaryLabelColor {
    didSet { if numberColor != oldValue { needsDisplay = true } }
  }

  // What `draw(_:)` paints itself never reaches the screen; this does, also without a background colour.
  override func drawBackground(in dirtyRect: NSRect) {
    super.drawBackground(in: dirtyRect)
    guard let layoutManager, let font else { return }
    let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: numberColor]
    let text = string as NSString
    var start = 0
    var number = 1
    while true {
      let isLast = start >= text.length
      let line =
        isLast
        ? layoutManager.extraLineFragmentRect
        : layoutManager.lineFragmentRect(
          forGlyphAt: layoutManager.glyphIndexForCharacter(at: start), effectiveRange: nil)
      let top = line.minY + textContainerOrigin.y
      if top > dirtyRect.maxY { return }
      if top + line.height >= dirtyRect.minY {
        let label = "\(number)" as NSString
        let width = label.size(withAttributes: attributes).width
        label.draw(at: NSPoint(x: textContainerInset.width - width - 4, y: top), withAttributes: attributes)
      }
      guard !isLast else { return }
      start = NSMaxRange(text.lineRange(for: NSRange(location: start, length: 0)))
      // A line break at the end starts one more line.
      guard start < text.length || text.hasSuffix("\n") else { return }
      number += 1
    }
  }
}
