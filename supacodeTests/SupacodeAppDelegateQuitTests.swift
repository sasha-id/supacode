import AppKit
import ComposableArchitecture
import DependenciesTestSupport
import Testing

@testable import SupacodeSettingsFeature
@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct SupacodeAppDelegateQuitTests {
  private static let reasonKey = AEKeyword(kAEQuitReason)

  private static func event(id: UInt32 = kAEQuitApplication) -> NSAppleEventDescriptor {
    NSAppleEventDescriptor(
      eventClass: AEEventClass(kCoreEventClass),
      eventID: id,
      targetDescriptor: nil,
      returnID: AEReturnID(kAutoGenerateReturnID),
      transactionID: AETransactionID(kAnyTransactionID)
    )
  }

  /// A delegate over a store that asks before every quit, so a question proves
  /// the quit went through the Cmd-Q rules.
  private func makeDelegate(
    confirmQuitMode: ConfirmQuitMode = .always,
    terminateSessionsOnQuit: Bool = false,
    onQuit: @escaping @MainActor @Sendable (String) -> Void = { _ in }
  ) -> SupacodeAppDelegate {
    var settings = GlobalSettings.default
    settings.confirmQuitMode = confirmQuitMode
    settings.terminateSessionsOnQuit = terminateSessionsOnQuit
    let delegate = SupacodeAppDelegate()
    delegate.appStore = Store(
      initialState: AppFeature.State(settings: SettingsFeature.State(settings: settings))
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.hasInflightBlockingScripts = { false }
      $0.terminalClient.terminateAllSessions = { onQuit("sessions") }
      $0.appLifecycleClient.terminate = { onQuit("app") }
    }
    return delegate
  }

  @Test(.dependencies) func dockQuitAsksLikeCommandQ() {
    let delegate = makeDelegate()

    #expect(delegate.terminateReply(to: Self.event()) == .terminateCancel)
    #expect(delegate.appStore?.withState { $0.quitQuestion != nil } == true)
  }

  @Test(.dependencies) func dockQuitHonorsTerminateOnQuit() async {
    let (steps, continuation) = AsyncStream.makeStream(of: String.self)
    let delegate = makeDelegate(confirmQuitMode: .never, terminateSessionsOnQuit: true) { step in
      continuation.yield(step)
      if step == "app" { continuation.finish() }
    }

    #expect(delegate.terminateReply(to: Self.event()) == .terminateCancel)

    var order: [String] = []
    for await step in steps { order.append(step) }
    #expect(order == ["sessions", "app"])
  }

  @Test(.dependencies, arguments: [kAEReallyLogOut, kAERestart, kAEShutDown, kAEQuitAll])
  func systemQuitNeverWaitsForAnAnswer(reason: UInt32) {
    let delegate = makeDelegate()
    let stamped = NSAppleEventDescriptor(typeCode: reason)
    let asAttribute = Self.event()
    asAttribute.setAttribute(stamped, forKeyword: Self.reasonKey)
    let asParameter = Self.event()
    asParameter.setParam(stamped, forKeyword: Self.reasonKey)

    #expect(delegate.terminateReply(to: asAttribute) == .terminateNow)
    #expect(delegate.terminateReply(to: asParameter) == .terminateNow)
    #expect(delegate.appStore?.withState { $0.quitQuestion == nil } == true)
  }

  @Test(.dependencies) func ownTerminateIsNotAskedAgain() {
    let delegate = makeDelegate()

    #expect(delegate.terminateReply(to: nil) == .terminateNow)
    #expect(delegate.terminateReply(to: Self.event(id: kAEReopenApplication)) == .terminateNow)
    #expect(delegate.appStore?.withState { $0.quitQuestion == nil } == true)
  }
}
