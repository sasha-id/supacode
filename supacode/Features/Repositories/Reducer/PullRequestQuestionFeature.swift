import ComposableArchitecture

/// The question before merging or closing a pull request. Nothing presents it yet.
@Reducer
struct PullRequestQuestionFeature {
  @ObservableState
  struct State: Equatable {}

  enum Action: Equatable {
    case cancelTapped
  }

  @Dependency(\.dismiss) private var dismiss

  var body: some Reducer<State, Action> {
    Reduce { _, action in
      switch action {
      case .cancelTapped:
        return .run { _ in await dismiss() }
      }
    }
  }
}
