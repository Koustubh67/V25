// Frames raw iPhone screenshots (1206x2622, captured on an iPhone 16 Pro simulator) into App Store images for every locale in captions.json:
// a translated caption above the unchanged UI. CoreText picks each script's system font and handles RTL.
//
//   swift scripts/make-store-screenshots.swift docs/app-store/raw docs/app-store/captions.json asc/screenshots [WxH]
//
// WxH defaults to 1206x2622 (6.3", user rule); 1179x2556 is the other accepted size, 1260x2736 the 6.9" set.
// The layout is designed at 1260 wide and scales with W. Writes <out>/<locale>/NN-<shot>.png, opaque RGB.
import AppKit
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count == 4 || args.count == 5 else { fail("usage: make-store-screenshots.swift <raw-dir> <captions.json> <out-dir> [WxH]") }
let size = (args.count == 5 ? args[4] : "1206x2622").split(separator: "x").compactMap { Int($0) }
guard size.count == 2 else { fail("size must look like 1206x2622") }
let W = size[0], H = size[1]
let s = CGFloat(W) / 1260 // layout scale; the constants below are in 1260-wide design pixels
let top = CGColor(srgbRed: 18 / 255, green: 59 / 255, blue: 121 / 255, alpha: 1)    // #123B79 Theme.primary (scoreboard top)
let bottom = CGColor(srgbRed: 23 / 255, green: 36 / 255, blue: 58 / 255, alpha: 1)  // #17243A pavilion ink (scoreboard bottom)
let gold = CGColor(srgbRed: 242 / 255, green: 194 / 255, blue: 123 / 255, alpha: 1) // #F2C27B honours-board gold leaf
let captionTop = 150 * s, captionBandHeight = 248 * s, captionMaxWidth = 1140 * s
let shotWidth = 1000 * s, shotTop = 470 * s, shotRadius = 96 * s

struct Captions: Decodable {
    let shots: [String]
    let locales: [String: [String]]
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(1)
}

/// Bold system font tagged with the locale, so the cascade picks e.g. PingFang TC for zh-Hant and Hiragino for ja.
func lines(_ caption: String, size: CGFloat, locale: String) -> [CTLine] {
    let font = NSFont.systemFont(ofSize: size, weight: .bold)
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: NSColor(cgColor: gold)!,
        NSAttributedString.Key(kCTLanguageAttributeName as String): locale,
    ]
    return caption.components(separatedBy: "\n").map {
        CTLineCreateWithAttributedString(NSAttributedString(string: $0, attributes: attrs))
    }
}

func width(_ line: CTLine) -> CGFloat { CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) }

func render(raw: CGImage, caption: String, locale: String, to url: URL) {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { fail("could not create a bitmap") }
    ctx.interpolationQuality = .high
    // CG's origin is bottom-left: the gradient runs from `top` at the top edge to `bottom` at the bottom edge.
    let gradient = CGGradient(colorsSpace: space, colors: [top, bottom] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: H), end: .zero, options: [])

    // Caption: the English design is 104 pt with 124 pt steps; shrink until every line fits the width.
    var size = 104 * s
    var set = lines(caption, size: size, locale: locale)
    while set.contains(where: { width($0) > captionMaxWidth }) || CGFloat(set.count) * size * 1.19 > captionBandHeight * 1.25 {
        size -= 2
        if size < 56 * s { fail("\(locale): caption too long: \(caption)") }
        set = lines(caption, size: size, locale: locale)
    }
    let step = size * 1.19
    let blockTop = captionTop + max(0, (captionBandHeight - CGFloat(set.count) * step) / 2)
    let ascent = NSFont.systemFont(ofSize: size, weight: .bold).ascender
    for (i, line) in set.enumerated() {
        let baseline = CGFloat(H) - (blockTop + CGFloat(i) * step + ascent)
        ctx.textPosition = CGPoint(x: (CGFloat(W) - width(line)) / 2, y: baseline)
        CTLineDraw(line, ctx)
    }

    // The captured UI, scaled to 1000 pt wide with rounded corners, unchanged otherwise.
    let shotHeight = (CGFloat(raw.height) * shotWidth / CGFloat(raw.width)).rounded()
    let rect = CGRect(x: (CGFloat(W) - shotWidth) / 2, y: CGFloat(H) - shotTop - shotHeight, width: shotWidth, height: shotHeight)
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: rect, cornerWidth: shotRadius, cornerHeight: shotRadius, transform: nil))
    ctx.clip()
    ctx.draw(raw, in: rect)
    ctx.restoreGState()

    guard let image = ctx.makeImage(),
          let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { fail("could not write \(url.path)") }
    CGImageDestinationAddImage(dest, image, nil)
    if !CGImageDestinationFinalize(dest) { fail("could not write \(url.path)") }
}

let rawDir = URL(fileURLWithPath: args[1]), outDir = URL(fileURLWithPath: args[3])
guard let data = FileManager.default.contents(atPath: args[2]),
      let captions = try? JSONDecoder().decode(Captions.self, from: data)
else { fail("could not read \(args[2])") }

var raws: [String: CGImage] = [:]
for shot in captions.shots {
    let url = rawDir.appendingPathComponent(shot + ".png")
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { fail("missing raw screenshot \(url.path)") }
    raws[shot] = image
}

try? FileManager.default.removeItem(at: outDir)
for (locale, texts) in captions.locales.sorted(by: { $0.key < $1.key }) {
    guard texts.count == captions.shots.count else { fail("\(locale): \(texts.count) captions for \(captions.shots.count) shots") }
    let dir = outDir.appendingPathComponent(locale)
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for (i, shot) in captions.shots.enumerated() {
        render(raw: raws[shot]!, caption: texts[i], locale: locale,
               to: dir.appendingPathComponent(String(format: "%02d-%@.png", i + 1, shot)))
    }
}
print("wrote \(captions.locales.count) locales × \(captions.shots.count) screenshots to \(outDir.path)")
