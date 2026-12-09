import Foundation

struct Country: Identifiable, Hashable, Sendable {
    let code: String
    let name: String

    var id: String { code }
    var flag: String { Countries.flag(for: code) }
}

enum Countries {
    /// Full-member cricket nations shown first in pickers.
    static let cricketNationCodes = ["IN", "AU", "GB", "PK", "ZA", "NZ", "LK", "BD", "AF", "IE", "ZW", "JM", "TT", "BB"]

    /// Every ISO 3166-1 alpha-2 region, cricket nations first, then alphabetical.
    static let all: [Country] = {
        let codes = Locale.Region.isoRegions
            .map(\.identifier)
            .filter { $0.count == 2 && $0.allSatisfy(\.isLetter) }
        let countries = codes.compactMap { code -> Country? in
            guard let name = Locale.current.localizedString(forRegionCode: code) else { return nil }
            return Country(code: code, name: name)
        }
        let priority = Set(cricketNationCodes)
        let featured = cricketNationCodes.compactMap { code in countries.first { $0.code == code } }
        let rest = countries.filter { !priority.contains($0.code) }.sorted { $0.name < $1.name }
        return featured + rest
    }()

    static func name(for code: String) -> String {
        Locale.current.localizedString(forRegionCode: code) ?? code
    }

    /// Emoji flag from a two-letter region code, e.g. "IN" → 🇮🇳.
    static func flag(for code: String) -> String {
        let base: UInt32 = 127_397
        let scalars = code.uppercased().unicodeScalars.compactMap { UnicodeScalar(base + $0.value) }
        guard scalars.count == 2 else { return "🏏" }
        return String(String.UnicodeScalarView(scalars))
    }

    /// The device's region, used as the default country for new profiles.
    static var deviceRegionCode: String {
        let code = Locale.current.region?.identifier ?? "IN"
        return code.count == 2 ? code : "IN"
    }
}
