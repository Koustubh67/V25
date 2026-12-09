import Foundation

/// Where the launch announcement page comes from (PLAN.md §P.22). `nil` = no page: the app opens normally.
@MainActor
protocol LaunchPageSourceProtocol: AnyObject {
    func fetch() async -> LaunchPage?
}
