import Foundation

/// Launch page for previews, tests, `-useMockServices` and the DEBUG `-previewLaunchPage` argument. No page by default.
@MainActor
final class MockLaunchPageSource: LaunchPageSourceProtocol {
    var page: LaunchPage?
    var delay: Duration
    private(set) var fetchCount = 0

    init(page: LaunchPage? = nil, delay: Duration = .zero) {
        self.page = page
        self.delay = delay
    }

    func fetch() async -> LaunchPage? {
        fetchCount += 1
        if delay > .zero {
            try? await Task.sleep(for: delay)
        }
        return page
    }
}
