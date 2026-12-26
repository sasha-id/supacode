import ComposableArchitecture

extension RepositoriesFeature {
  /// Loading one unavailable repository again.
  var retryReducer: some Reducer<State, Action> {
    Reduce { _, action in
      switch action {
      case .retryRepository:
        return .none
      default:
        return .none
      }
    }
  }
}
