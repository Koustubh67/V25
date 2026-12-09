import Foundation

/// Generic loading state for screens that fetch data.
enum ViewState: Equatable {
    case idle
    case loading
    case loaded
    case error(String)

    var isLoading: Bool { self == .loading }

    var errorMessage: String? {
        if case .error(let message) = self { return message }
        return nil
    }
}
