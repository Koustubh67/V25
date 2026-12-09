import SwiftUI
import UIKit

/// Kit colours per nation. Keep in step with `tools/avatars/make_avatars.swift`, which paints the avatar images.
enum TeamKit {
    static func colors(_ code: String) -> (shirt: Color, trim: Color) {
        switch code {
        case "IN": (Theme.hex(0x2A5BD7), Theme.hex(0xF2C230))
        case "PK": (Theme.hex(0x0F7A3D), Theme.hex(0x9FE070))
        case "AU": (Theme.hex(0xF2C200), Theme.hex(0x0B6B3A))
        case "EN": (Theme.hex(0x203F8C), Theme.hex(0xD7263D))
        case "ZA": (Theme.hex(0x00684A), Theme.hex(0xFFC20E))
        case "NZ": (Theme.hex(0x202124), Theme.hex(0x9AA4AE))
        case "LK": (Theme.hex(0x14327E), Theme.hex(0xFFB81C))
        case "BD": (Theme.hex(0x006A4E), Theme.hex(0xE03A3E))
        case "AF": (Theme.hex(0x2257A8), Theme.hex(0xD32011))
        case "WI": (Theme.hex(0x7B1E3A), Theme.hex(0xF2B705))
        case "ZW": (Theme.hex(0xC8102E), Theme.hex(0xFFD200))
        case "IE": (Theme.hex(0x3FAE5A), Theme.hex(0x1B365D))
        case "SC": (Theme.hex(0x2B2B6E), Theme.hex(0xA7A9F0))
        case "NL": (Theme.hex(0xF36C21), Theme.hex(0x1B3A8A))
        case "NP": (Theme.hex(0x1D3E9E), Theme.hex(0xDC143C))
        case "AE": (Theme.hex(0xB22234), Theme.hex(0x00843D))
        case "US": (Theme.hex(0x1B2A5B), Theme.hex(0xC8102E))
        case "OM": (Theme.hex(0xD2232A), Theme.hex(0x2E7D32))
        case "NA": (Theme.hex(0x0B3D91), Theme.hex(0xE03C31))
        case "CA": (Theme.hex(0xD52B1E), Theme.hex(0xF4F4F4))
        default: (Theme.primary, Theme.gold)
        }
    }
}

/// The player avatar in a nation's kit (images in Assets.xcassets/Avatars, made by tools/avatars).
struct PlayerAvatar: View {
    enum Style {
        /// Head to toe (transparent background).
        case full
        /// Head and shoulders (transparent background).
        case head
    }

    let code: String
    var style: Style = .head

    var body: some View {
        if let image = Self.image(code: code, style: style) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .accessibilityHidden(true)
        } else {
            // Nations without an avatar: a kit-coloured silhouette.
            Image(systemName: style == .full ? "figure.cricket" : "person.crop.circle.fill")
                .resizable()
                .scaledToFit()
                .foregroundStyle(TeamKit.colors(code).shirt)
                .padding(style == .full ? 0 : 8)
                .accessibilityHidden(true)
        }
    }

    static func image(code: String, style: Style) -> UIImage? {
        UIImage(named: "\(style == .full ? "Avatar" : "AvatarHead")-\(code)")
    }
}

/// Round head-and-shoulders badge with a kit-coloured ring (cards, headers, the batter-vs-bowler row).
struct AvatarBadge: View {
    let code: String
    var size: CGFloat = 56

    var body: some View {
        let kit = TeamKit.colors(code)
        PlayerAvatar(code: code, style: .head)
            .frame(width: size, height: size)
            .background(
                LinearGradient(colors: [kit.shirt.opacity(0.18), kit.trim.opacity(0.22)], startPoint: .top, endPoint: .bottom)
            )
            .clipShape(Circle())
            .overlay(Circle().stroke(kit.shirt, lineWidth: max(2, size / 22)))
            .overlay(alignment: .bottomTrailing) {
                if let nation = CricketNation.catalog.first(where: { $0.code == code }), size >= 44 {
                    Text(nation.flag)
                        .font(.system(size: size * 0.26))
                        .padding(2)
                        .background(Circle().fill(.white))
                        .offset(x: 2, y: 2)
                }
            }
    }
}
