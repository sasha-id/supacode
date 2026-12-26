import SwiftUI

/// A live, observable toolbar a content floats over the top trailing corner of
/// its tab's content region, like a terminal's find bar. Owned by the
/// content so content-specific state never leaks into the layout reducer; the
/// host reads it as an observable leaf, bounding invalidation to one tab. A
/// `nil` view shows nothing, so a transient bar can come and go.
@MainActor
protocol TabContentToolbar: AnyObject {
  /// The bar, or nil when the content shows none right now.
  var view: AnyView? { get }
}
