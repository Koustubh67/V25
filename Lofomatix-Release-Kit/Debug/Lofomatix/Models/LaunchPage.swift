import Foundation

/// An announcement page from the owner's own website, shown once after launch with a Continue button (PLAN.md §P.22).
/// Shown in every country. The domain is fixed in the app (`AppConfig.launchPageDomain`), so Remote Config can only
/// choose which page on it to show, never another site.
struct LaunchPage: Equatable, Identifiable, Sendable {
    /// Each player sees a page once; a new ID shows again.
    let id: String
    let url: URL

    /// The site's host. Pages on it (and its subdomains) open in the app; other links open in Safari.
    var domain: String {
        url.host()?.lowercased() ?? ""
    }

    /// Firebase Remote Config keys:
    /// - `page`: boolean toggle (`true` / `false`)
    /// - `id`: page identifier (e.g., `"Page"`)
    enum Key {
        static let enabled = "Page"
        static let id = "id"
    }

    /// Builds the page from Remote Config values. `nil` (the app opens normally) when it's switched off, the app has no
    /// domain set, the ID is empty, or the path isn't a plain path on the domain.
    nonisolated static func resolve(enabled: Bool, path: String, id: String, domain: String) -> LaunchPage? {
        let domain = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let path = path.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard enabled, isHostName(domain), !id.isEmpty, isPlainPath(path),
              let url = URL(string: "https://\(domain)\(path)"),
              url.host()?.lowercased() == domain,
              url.user() == nil, url.password() == nil, url.port == nil else { return nil }
        return LaunchPage(id: id, url: url)
    }

    /// `true` for `https` pages on the domain or its subdomains (`www.`). Everything else opens outside the app.
    nonisolated static func isOnDomain(_ url: URL, domain: String) -> Bool {
        let domain = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard isHostName(domain), url.scheme?.lowercased() == "https",
              let host = url.host()?.lowercased() else { return false }
        return host == domain || host.hasSuffix("." + domain)
    }

    /// A bare host name such as `globalcricket.app`: letters, digits, hyphens and dots, with at least one dot.
    nonisolated static func isHostName(_ text: String) -> Bool {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-.")
        let labels = text.split(separator: ".", omittingEmptySubsequences: false)
        return labels.count >= 2
            && text.unicodeScalars.allSatisfy(allowed.contains)
            && labels.allSatisfy { !$0.isEmpty && !$0.hasPrefix("-") && !$0.hasSuffix("-") }
    }

    /// `/news`, `/news?ref=app`, `/#top`. Not `//other.site`, `@other.site`, backslashes, spaces or control characters.
    nonisolated static func isPlainPath(_ path: String) -> Bool {
        guard path.hasPrefix("/"), !path.hasPrefix("//") else { return false }
        let banned = CharacterSet.whitespacesAndNewlines.union(.controlCharacters).union(CharacterSet(charactersIn: "\\@"))
        return path.unicodeScalars.allSatisfy { !banned.contains($0) }
    }
}
