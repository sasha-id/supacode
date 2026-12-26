import AppKit
import CoreImage
import IOSurface
import SupacodeSettingsShared
import SwiftUI

/// CPU-owned previews never keep a render target resident after the copy finishes.
/// NSCache may discard them under pressure; a missing preview uses the same cover.
@MainActor
final class TerminalPreviewCache {
  static let shared = TerminalPreviewCache()
  private let images = NSCache<NSUUID, NSImage>()
  private var pending: Set<UUID> = []
  private static let copyQueue = DispatchQueue(label: "app.supabit.supacode.terminal-previews", qos: .utility)
  private nonisolated static let imageContext = CIContext(options: [.cacheIntermediates: false])

  private init() {
    images.totalCostLimit = 64 * 1024 * 1024
    images.countLimit = 32
  }

  func image(for id: UUID) -> NSImage? { images.object(forKey: id as NSUUID) }

  func capture(id: UUID, contents: Any?) {
    guard pending.count < 2, !pending.contains(id), let surface = contents as? IOSurface else { return }
    pending.insert(id)
    let pinned = PinnedSurface(surface)
    Self.copyQueue.async { [weak self] in
      let image = pinned.copyImage()
      Task { @MainActor in
        guard let self else { return }
        self.pending.remove(id)
        guard let image else { return }
        let preview = NSImage(cgImage: image, size: .zero)
        self.images.setObject(preview, forKey: id as NSUUID, cost: image.bytesPerRow * image.height)
      }
    }
  }

  /// The renderer respects IOSurface use counts. The pin protects pixels during
  /// the asynchronous copy, including a concurrent hibernation teardown.
  private nonisolated final class PinnedSurface: @unchecked Sendable {
    let surface: IOSurface

    init(_ surface: IOSurface) {
      self.surface = surface
      surface.incrementUseCount()
    }

    deinit { surface.decrementUseCount() }

    func copyImage() -> CGImage? {
      // IOSurface and IOSurfaceRef are toll-free bridged; Core Image's imported
      // initializer uses the CF spelling with the app's explicit-module build.
      let input = CIImage(ioSurface: unsafeBitCast(surface, to: IOSurfaceRef.self))
      // Downsample before blurring: the preview is deliberately not live text.
      let scale = min(1, 1200 / max(input.extent.width, input.extent.height))
      let scaled = input.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
      let blurred = scaled.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 3])
      return TerminalPreviewCache.imageContext.createCGImage(
        blurred, from: scaled.extent, format: .BGRA8,
        colorSpace: CGColorSpace(name: CGColorSpace.displayP3), deferred: false)
    }
  }
}

/// The drawn sizes of a terminal that comes back.
private nonisolated enum RestoringLine {
  static let height: CGFloat = 2
  static let share: CGFloat = 0.38
  static let pictureOpacity: Double = 0.6
}

/// A known dormant terminal shows its last picture before synchronous surface
/// construction begins. Resident terminals never enter this branch.
struct TerminalLoadingView: View {
  let contentID: UUID

  @Environment(\.kitTheme) private var theme
  @State private var isSlow = false

  var body: some View {
    ZStack {
      theme.terminal
      if let image = TerminalPreviewCache.shared.image(for: contentID) {
        Image(nsImage: image).resizable().scaledToFill().opacity(RestoringLine.pictureOpacity)
      }
    }
    .clipped()
    .overlay(alignment: .top) {
      if isSlow {
        Rectangle().fill(theme.line)
          .overlay {
            Rectangle().fill(theme.text2).scaleEffect(x: RestoringLine.share, anchor: .leading)
          }
          .frame(height: RestoringLine.height)
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Restoring terminal")
    .task {
      try? await ContinuousClock().sleep(for: .milliseconds(300))
      if !Task.isCancelled { isSlow = true }
    }
  }
}

/// A sibling of the surface, so the covered renderer stays unoccluded and can
/// produce the frame that removes the cover. Input still reaches its own surface.
@MainActor
final class TerminalPresentationCover: NSView {
  private let imageLayer = CALayer()
  private let track = CALayer()
  private let bar = CALayer()

  init() {
    super.init(frame: .zero)
    wantsLayer = true
    layer?.addSublayer(imageLayer)
    layer?.addSublayer(track)
    track.addSublayer(bar)
    imageLayer.opacity = Float(RestoringLine.pictureOpacity)
    imageLayer.contentsGravity = .resizeAspect
    track.isHidden = true
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityLabel("Restoring terminal")
    isHidden = true
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func update(_ presentation: TerminalPresentation, contentID: UUID, theme: KitTheme?) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    isHidden = !presentation.isCovered
    if presentation.isCovered {
      let theme = theme ?? .system(.dark)
      layer?.backgroundColor = NSColor(theme.terminal).cgColor
      track.backgroundColor = NSColor(theme.line).cgColor
      bar.backgroundColor = NSColor(theme.text2).cgColor
      imageLayer.contents = TerminalPreviewCache.shared.image(for: contentID)?.cgImage(
        forProposedRect: nil, context: nil, hints: nil)
    } else {
      imageLayer.contents = nil
    }
    track.isHidden = !presentation.showsProgress
    CATransaction.commit()
  }

  override func layout() {
    super.layout()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    imageLayer.frame = bounds
    let height = RestoringLine.height
    track.frame = CGRect(x: 0, y: bounds.height - height, width: bounds.width, height: height)
    bar.frame = CGRect(x: 0, y: 0, width: bounds.width * RestoringLine.share, height: height)
    CATransaction.commit()
  }
}
