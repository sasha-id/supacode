import Foundation
import OSLog

/// Opt-in Instruments intervals. No terminal text, paths, or session data is recorded.
nonisolated enum TerminalPerformance {
  static let enabled = ProcessInfo.processInfo.environment["SUPACODE_PROFILE_TERMINAL"] == "1"
  private static let signposter = OSSignposter(subsystem: "app.supabit.supacode", category: "TerminalPerformance")

  static func begin(_ name: StaticString) -> OSSignpostIntervalState? {
    guard enabled else { return nil }
    return signposter.beginInterval(name, id: signposter.makeSignpostID())
  }

  static func end(_ name: StaticString, _ interval: OSSignpostIntervalState?) {
    guard let interval else { return }
    signposter.endInterval(name, interval)
  }

  /// Reports how long after the hardware event a key reached the terminal core.
  static func keyHandled(eventTimestamp: TimeInterval) {
    guard enabled else { return }
    let milliseconds = (ProcessInfo.processInfo.systemUptime - eventTimestamp) * 1000
    signposter.emitEvent("Key handled", "\(milliseconds, format: .fixed(precision: 3), privacy: .public)")
  }

  /// Reports every main run loop turn that keeps the thread busy long enough to
  /// miss a 120 Hz frame. A turn runs from wake to the next sleep.
  @MainActor
  static func startMainThreadMonitor() {
    guard enabled else { return }
    let threshold = 1.0 / 120
    var wokeAt = ProcessInfo.processInfo.systemUptime
    let activities: CFRunLoopActivity = [.afterWaiting, .beforeWaiting]
    let observer = CFRunLoopObserverCreateWithHandler(nil, activities.rawValue, true, 0) { _, activity in
      let now = ProcessInfo.processInfo.systemUptime
      guard activity == .beforeWaiting else {
        wokeAt = now
        return
      }
      let busy = now - wokeAt
      guard busy >= threshold else { return }
      signposter.emitEvent("Main thread busy", "\(busy * 1000, format: .fixed(precision: 3), privacy: .public)")
    }
    CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
  }
}
