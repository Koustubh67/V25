// Builds the per-team player avatars from one 3D render (the owner's India-kit render).
//
//   cd tools/avatars && swiftc -O -o /tmp/make_avatars make_avatars.swift
//   /tmp/make_avatars cutout          # source-render.png → cutout.png (Vision foreground mask)
//   /tmp/make_avatars kits [XX …]     # cutout.png → Lofomatix/Resources/Assets.xcassets/Avatars/Avatar(Head)-XX
//                                     #   (all nations, or only the codes given; AVATAR_OUT=/some/dir writes elsewhere)
//   /tmp/make_avatars sheet           # contact sheet of the exported avatars → /tmp/avatar-sheet.png
//   /tmp/make_avatars masks           # debug: skin / hair / brow masks → /tmp/avatar-masks(-body).png
//   /tmp/make_avatars landmarks       # debug: Vision face landmarks of the render
//   /tmp/make_avatars crop x y w h out.png   # debug: crop of cutout.png
//
// Stage `kits` runs per nation (`teamKits`), all from the same cut-out:
//  1. Kit: the blue shirt + trousers are recoloured, keeping the render's shading; the yellow trim becomes the nation's
//     trim colour. The chest print ("TEAM INDIA™" + flag) is painted out and replaced by the country name + flag.
//  2. Look (`teamLooks`, one `Look` per nation, so each team reads as a different player even in a 46 pt badge):
//     - skin: the face, neck, arms and hands get one of a natural range of tones (`SkinTone`), swapping the albedo in
//       linear light so the render's shading and rim light stay; eyes, teeth and shoes are never touched;
//     - hair: recoloured with a gradient map on the strands' lightness (`HairColour`); brows follow the hair;
//       `.short` squashes the tall quiff into a short cut (India keeps the quiff);
//     - facial hair (`FacialHair`): stubble, moustache, short or full beard, drawn as strands along Vision's jaw line and
//       lit by the face's own shading;
//     - headwear (`Headwear`) in team colours (`GearColour`: kit shirt / trim / hex): cricket cap (seams, button, logo
//       dot, stitched brim), batting helmet (glossy shell, ear guards, stripe, peak, metal grille), floppy sun hat or
//       terry headband. Gear is shaded per pixel (dome / cylinder / "pillow" normals, key light from the upper left as
//       in the render, the render's blue rim light, sky reflections on gloss) and casts contact and brim shadows; the
//       quiff is erased under it so nothing pokes through.
//     Face geometry (`Face`): jaw, lips and nose from VNDetectFaceLandmarksRequest; brows and eyes measured on crops.
//  3. Export: full body (`bodyCrop`, 760 px tall) and head & shoulders (`headCrop`, 320²).
//
// To tweak a team, edit its line in `teamLooks` (and keep `TeamKit` in PlayerAvatar.swift in step with `teamKits`),
// then rebuild and run `kits` and `sheet` and check the sheet. Run on macOS 14+ (Vision foreground instance masks).

import AppKit
import CoreImage
import Foundation
import Vision

/// tools/avatars (works for `swift make_avatars.swift` and for a compiled binary run from that folder).
let root: URL = {
    let scriptDir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    if FileManager.default.fileExists(atPath: scriptDir.appendingPathComponent("source-render.png").path) { return scriptDir }
    return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
}()
let sourceURL = root.appendingPathComponent("source-render.png")
let cutoutURL = root.appendingPathComponent("cutout.png")

// MARK: - RGBA buffer helpers

struct Bitmap {
    var width: Int
    var height: Int
    var pixels: [UInt8] // RGBA, straight (non-premultiplied) alpha

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        pixels = [UInt8](repeating: 0, count: width * height * 4)
    }

    init(cgImage: CGImage) {
        width = cgImage.width
        height = cgImage.height
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(data: &buffer, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        // Un-premultiply.
        for i in stride(from: 0, to: buffer.count, by: 4) {
            let a = Double(buffer[i + 3])
            if a > 0 && a < 255 {
                for c in 0..<3 { buffer[i + c] = UInt8(min(255, Double(buffer[i + c]) * 255 / a)) }
            }
        }
        pixels = buffer
    }

    func cgImage() -> CGImage {
        var premultiplied = pixels
        for i in stride(from: 0, to: premultiplied.count, by: 4) {
            let a = Double(premultiplied[i + 3]) / 255
            for c in 0..<3 { premultiplied[i + c] = UInt8(Double(premultiplied[i + c]) * a) }
        }
        let provider = CGDataProvider(data: Data(premultiplied) as CFData)!
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }

    subscript(x: Int, y: Int) -> (r: Double, g: Double, b: Double, a: Double) {
        get {
            let i = (y * width + x) * 4
            return (Double(pixels[i]) / 255, Double(pixels[i + 1]) / 255, Double(pixels[i + 2]) / 255, Double(pixels[i + 3]) / 255)
        }
        set {
            let i = (y * width + x) * 4
            pixels[i] = UInt8(max(0, min(255, (newValue.r * 255).rounded())))
            pixels[i + 1] = UInt8(max(0, min(255, (newValue.g * 255).rounded())))
            pixels[i + 2] = UInt8(max(0, min(255, (newValue.b * 255).rounded())))
            pixels[i + 3] = UInt8(max(0, min(255, (newValue.a * 255).rounded())))
        }
    }
}

func loadCGImage(_ url: URL) -> CGImage {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { fatalError("Can't read \(url.path)") }
    return image
}

func writePNG(_ image: CGImage, to url: URL) {
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
        fatalError("Can't write \(url.path)")
    }
    CGImageDestinationAddImage(destination, image, nil)
    CGImageDestinationFinalize(destination)
}

/// HSV with h in degrees.
func hsv(_ r: Double, _ g: Double, _ b: Double) -> (h: Double, s: Double, v: Double) {
    let maxV = max(r, g, b), minV = min(r, g, b), d = maxV - minV
    var h = 0.0
    if d > 0 {
        if maxV == r { h = 60 * (((g - b) / d).truncatingRemainder(dividingBy: 6)) }
        else if maxV == g { h = 60 * ((b - r) / d + 2) }
        else { h = 60 * ((r - g) / d + 4) }
    }
    if h < 0 { h += 360 }
    return (h, maxV == 0 ? 0 : d / maxV, maxV)
}

func luminance(_ r: Double, _ g: Double, _ b: Double) -> Double { 0.299 * r + 0.587 * g + 0.114 * b }

// MARK: - Stage 1: cut-out

func cutout() {
    let image = loadCGImage(sourceURL)
    let request = VNGenerateForegroundInstanceMaskRequest()
    let handler = VNImageRequestHandler(cgImage: image)
    try! handler.perform([request])
    guard let result = request.results?.first else { fatalError("No foreground found") }
    let mask = try! result.generateScaledMaskForImage(forInstances: result.allInstances, from: handler)

    CVPixelBufferLockBaseAddress(mask, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
    let maskWidth = CVPixelBufferGetWidth(mask), maskHeight = CVPixelBufferGetHeight(mask)
    let rowBytes = CVPixelBufferGetBytesPerRow(mask)
    let base = CVPixelBufferGetBaseAddress(mask)!

    var bitmap = Bitmap(cgImage: image)
    precondition(maskWidth == bitmap.width && maskHeight == bitmap.height, "mask \(maskWidth)x\(maskHeight)")
    for y in 0..<bitmap.height {
        let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: Float32.self)
        for x in 0..<bitmap.width {
            var p = bitmap[x, y]
            p.a = Double(max(0, min(1, row[x])))
            bitmap[x, y] = p
        }
    }
    writePNG(bitmap.cgImage(), to: cutoutURL)
    print("cutout.png written (\(bitmap.width)x\(bitmap.height))")
}

func crop(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ out: String) {
    let image = loadCGImage(cutoutURL)
    let cropped = image.cropping(to: CGRect(x: x, y: y, width: w, height: h))!
    // Over a checkerboard-ish grey so the alpha is visible.
    let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(red: 0.85, green: 0.85, blue: 0.85, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: w, height: h))
    context.draw(cropped, in: CGRect(x: 0, y: 0, width: w, height: h))
    writePNG(context.makeImage()!, to: URL(fileURLWithPath: out))
}

// MARK: - Stage 2: kits

struct Kit {
    let code: String
    let name: String
    let flag: String?
    /// nil = keep the render's own colours (India).
    let shirt: (Double, Double, Double)?
    let trim: (Double, Double, Double)?
}

func rgb(_ hex: UInt32) -> (Double, Double, Double) {
    (Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255)
}

let teamKits: [Kit] = [
    Kit(code: "IN", name: "INDIA", flag: "🇮🇳", shirt: nil, trim: nil),
    Kit(code: "PK", name: "PAKISTAN", flag: "🇵🇰", shirt: rgb(0x0F7A3D), trim: rgb(0x9FE070)),
    Kit(code: "AU", name: "AUSTRALIA", flag: "🇦🇺", shirt: rgb(0xF2C200), trim: rgb(0x0B6B3A)),
    Kit(code: "EN", name: "ENGLAND", flag: "🏴󠁧󠁢󠁥󠁮󠁧󠁿", shirt: rgb(0x203F8C), trim: rgb(0xD7263D)),
    Kit(code: "ZA", name: "SOUTH AFRICA", flag: "🇿🇦", shirt: rgb(0x00684A), trim: rgb(0xFFC20E)),
    Kit(code: "NZ", name: "NEW ZEALAND", flag: "🇳🇿", shirt: rgb(0x202124), trim: rgb(0x9AA4AE)),
    Kit(code: "LK", name: "SRI LANKA", flag: "🇱🇰", shirt: rgb(0x14327E), trim: rgb(0xFFB81C)),
    Kit(code: "BD", name: "BANGLADESH", flag: "🇧🇩", shirt: rgb(0x006A4E), trim: rgb(0xE03A3E)),
    Kit(code: "AF", name: "AFGHANISTAN", flag: "🇦🇫", shirt: rgb(0x2257A8), trim: rgb(0xD32011)),
    Kit(code: "WI", name: "WEST INDIES", flag: nil, shirt: rgb(0x7B1E3A), trim: rgb(0xF2B705)),
    Kit(code: "ZW", name: "ZIMBABWE", flag: "🇿🇼", shirt: rgb(0xC8102E), trim: rgb(0xFFD200)),
    Kit(code: "IE", name: "IRELAND", flag: "🇮🇪", shirt: rgb(0x3FAE5A), trim: rgb(0x1B365D)),
    Kit(code: "SC", name: "SCOTLAND", flag: "🏴󠁧󠁢󠁳󠁣󠁴󠁿", shirt: rgb(0x2B2B6E), trim: rgb(0xA7A9F0)),
    Kit(code: "NL", name: "NETHERLANDS", flag: "🇳🇱", shirt: rgb(0xF36C21), trim: rgb(0x1B3A8A)),
    Kit(code: "NP", name: "NEPAL", flag: "🇳🇵", shirt: rgb(0x1D3E9E), trim: rgb(0xDC143C)),
    Kit(code: "AE", name: "UAE", flag: "🇦🇪", shirt: rgb(0xB22234), trim: rgb(0x00843D)),
    Kit(code: "US", name: "USA", flag: "🇺🇸", shirt: rgb(0x1B2A5B), trim: rgb(0xC8102E)),
    Kit(code: "OM", name: "OMAN", flag: "🇴🇲", shirt: rgb(0xD2232A), trim: rgb(0x2E7D32)),
    Kit(code: "NA", name: "NAMIBIA", flag: "🇳🇦", shirt: rgb(0x0B3D91), trim: rgb(0xE03C31)),
    Kit(code: "CA", name: "CANADA", flag: "🇨🇦", shirt: rgb(0xD52B1E), trim: rgb(0xF4F4F4)),
]

// Regions in source pixels (top-left origin), measured on the 2048² render.
let kitTop = 545                                   // above this is the face (blue eyes must not change)
let textBox = (x0: 944, y0: 614, x1: 1064, y1: 670) // "TEAM INDIA™"
let flagBox = (x0: 1080, y0: 610, x1: 1168, y1: 666)
/// Hands: the render's blue rim light on the fingers is turned back into skin, never recoloured as kit.
let handBoxes = [(x0: 590, y0: 630, x1: 798, y1: 895), (x0: 1203, y0: 885, x1: 1345, y1: 1075)]
/// Arms and hands, where the rim light also turns skin purple.
let armBoxes = [(x0: 590, y0: 600, x1: 870, y1: 910), (x0: 1180, y0: 600, x1: 1360, y1: 1085)]
let bodyCrop = CGRect(x: 590, y: 100, width: 770, height: 1750)
let headCrop = CGRect(x: 735, y: 140, width: 530, height: 530)

func hsl(_ r: Double, _ g: Double, _ b: Double) -> (h: Double, s: Double, l: Double) {
    let maxV = max(r, g, b), minV = min(r, g, b)
    let l = (maxV + minV) / 2
    let d = maxV - minV
    guard d > 0 else { return (0, 0, l) }
    let s = l > 0.5 ? d / (2 - maxV - minV) : d / (maxV + minV)
    return (hsv(r, g, b).h, s, l)
}

func rgbFromHSL(_ h: Double, _ s: Double, _ l: Double) -> (Double, Double, Double) {
    let c = (1 - abs(2 * l - 1)) * s
    let hp = h / 60
    let x = c * (1 - abs(hp.truncatingRemainder(dividingBy: 2) - 1))
    let (r1, g1, b1): (Double, Double, Double)
    switch hp {
    case 0..<1: (r1, g1, b1) = (c, x, 0)
    case 1..<2: (r1, g1, b1) = (x, c, 0)
    case 2..<3: (r1, g1, b1) = (0, c, x)
    case 3..<4: (r1, g1, b1) = (0, x, c)
    case 4..<5: (r1, g1, b1) = (x, 0, c)
    default: (r1, g1, b1) = (c, 0, x)
    }
    let m = l - c / 2
    return (r1 + m, g1 + m, b1 + m)
}

enum Part { case shirt, trim, other }

func part(_ p: (r: Double, g: Double, b: Double, a: Double), y: Int) -> Part {
    guard y >= kitTop, p.a > 0.02 else { return .other }
    let c = hsv(p.r, p.g, p.b)
    if c.h >= 185 && c.h <= 255 && c.s > 0.28 && c.v > 0.08 { return .shirt }
    if c.h >= 38 && c.h <= 72 && c.s > 0.42 && c.v > 0.45 { return .trim }
    return .other
}

/// Paints a box with colours interpolated from its border (mostly top↔bottom, keeping the shirt's vertical stripes).
func inpaint(_ bmp: inout Bitmap, _ box: (x0: Int, y0: Int, x1: Int, y1: Int)) {
    let source = bmp
    for y in box.y0...box.y1 {
        let ty = Double(y - box.y0) / Double(box.y1 - box.y0)
        for x in box.x0...box.x1 {
            let tx = Double(x - box.x0) / Double(box.x1 - box.x0)
            let top = source[x, box.y0], bottom = source[x, box.y1]
            let left = source[box.x0, y], right = source[box.x1, y]
            func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
            let vr = mix(top.r, bottom.r, ty), vg = mix(top.g, bottom.g, ty), vb = mix(top.b, bottom.b, ty)
            let hr = mix(left.r, right.r, tx), hg = mix(left.g, right.g, tx), hb = mix(left.b, right.b, tx)
            bmp[x, y] = (0.75 * vr + 0.25 * hr, 0.75 * vg + 0.25 * hg, 0.75 * vb + 0.25 * hb, 1)
        }
    }
}

/// cutout.png with the mask edge tightened, the chest print painted out and the hands' blue rim light turned to skin.
func preparedBase() -> Bitmap {
    var base = Bitmap(cgImage: loadCGImage(cutoutURL))

    // Tighten the mask edge (drops the blue background fringe).
    for y in 0..<base.height {
        for x in 0..<base.width {
            var p = base[x, y]
            guard p.a < 1 else { continue }
            p.a = max(0, min(1, (p.a - 0.3) / 0.6))
            base[x, y] = p
        }
    }
    inpaint(&base, textBox)
    inpaint(&base, flagBox)

    for box in handBoxes {
        for y in box.y0...box.y1 {
            for x in box.x0...box.x1 {
                let p = base[x, y]
                let c = hsv(p.r, p.g, p.b)
                guard p.a > 0.02, c.h >= 170, c.h <= 260, c.s > 0.12 else { continue }
                let l = hsl(p.r, p.g, p.b).l
                let skin = rgbFromHSL(20, 0.42, max(0.12, min(0.7, l * 0.95)))
                base[x, y] = (skin.0, skin.1, skin.2, p.a)
            }
        }
    }
    return base
}

/// `only`: optional nation codes to rebuild (all when empty).
func kits(only: Set<String> = []) {
    let base = preparedBase()
    let masks = renderMasks(base)

    // Reference lightness of the render's shirt and trim.
    var shirtL = 0.0, shirtN = 0.0, trimL = 0.0, trimN = 0.0
    for y in stride(from: kitTop, to: base.height, by: 2) {
        for x in stride(from: 0, to: base.width, by: 2) {
            let p = base[x, y]
            switch part(p, y: y) {
            case .shirt: shirtL += hsl(p.r, p.g, p.b).l; shirtN += 1
            case .trim: trimL += hsl(p.r, p.g, p.b).l; trimN += 1
            case .other: break
            }
        }
    }
    shirtL /= max(1, shirtN)
    trimL /= max(1, trimN)
    print(String(format: "shirt L %.3f (%d px), trim L %.3f (%d px)", shirtL, Int(shirtN), trimL, Int(trimN)))

    let assets = avatarsFolder()
    try? FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
    try! #"{"info":{"author":"xcode","version":1},"properties":{"provides-namespace":false}}"#
        .write(to: assets.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)

    for kit in teamKits where only.isEmpty || only.contains(kit.code) {
        var bmp = base
        if let shirt = kit.shirt, let trim = kit.trim {
            let ts = hsl(shirt.0, shirt.1, shirt.2), tt = hsl(trim.0, trim.1, trim.2)
            for y in kitTop..<bmp.height {
                for x in 0..<bmp.width {
                    let p = bmp[x, y]
                    let which = part(p, y: y)
                    guard which != .other else { continue }
                    let target = which == .shirt ? ts : tt
                    let reference = which == .shirt ? shirtL : trimL
                    let l = hsl(p.r, p.g, p.b).l
                    // Keep the render's shading: shift the target lightness by the pixel's offset from the average.
                    let contrast = target.l < 0.2 ? 1.25 : 0.95
                    let newL = max(0.03, min(0.97, target.l + (l - reference) * contrast))
                    let out = rgbFromHSL(target.h, target.s, newL)
                    bmp[x, y] = (out.0, out.1, out.2, p.a)
                }
            }
        }

        if let look = teamLooks[kit.code] { applyLook(&bmp, base: base, masks: masks, look: look, kit: kit) }

        // Chest print: country name + flag.
        let image = bmp.cgImage()
        let context = CGContext(data: nil, width: bmp.width, height: bmp.height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: bmp.width, height: bmp.height))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let shirtColour = kit.shirt ?? rgb(0x2A5BD7)
        let light = luminance(shirtColour.0, shirtColour.1, shirtColour.2) > 0.55
        let ink = light ? NSColor(red: 0.05, green: 0.16, blue: 0.12, alpha: 0.92) : NSColor(white: 0.97, alpha: 0.95)
        let boxWidth = Double(textBox.x1 - textBox.x0) - 6
        var size = 30.0
        var text = NSAttributedString()
        repeat {
            let font = NSFont.systemFont(ofSize: size, weight: .heavy)
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            text = NSAttributedString(string: kit.name, attributes: [.font: font, .foregroundColor: ink, .kern: size * 0.04, .paragraphStyle: paragraph])
            size -= 1
        } while text.size().width > boxWidth && size > 12
        let textSize = text.size()
        // Flip y: CG origin is bottom-left.
        let centerX = Double(textBox.x0 + textBox.x1) / 2
        let centerY = Double(bmp.height) - Double(textBox.y0 + textBox.y1) / 2
        text.draw(at: CGPoint(x: centerX - textSize.width / 2, y: centerY - textSize.height / 2))
        if let flag = kit.flag {
            let flagText = NSAttributedString(string: flag, attributes: [.font: NSFont.systemFont(ofSize: 50)])
            let flagSize = flagText.size()
            let fx = Double(flagBox.x0 + flagBox.x1) / 2 - flagSize.width / 2
            let fy = Double(bmp.height) - Double(flagBox.y0 + flagBox.y1) / 2 - flagSize.height / 2
            flagText.draw(at: CGPoint(x: fx, y: fy))
        }
        NSGraphicsContext.restoreGraphicsState()
        let printed = context.makeImage()!

        export(printed.cropping(to: bodyCrop)!, maxHeight: 760, to: assets.appendingPathComponent("Avatar-\(kit.code).imageset"), name: "Avatar-\(kit.code)")
        export(printed.cropping(to: headCrop)!, maxHeight: 320, to: assets.appendingPathComponent("AvatarHead-\(kit.code).imageset"), name: "AvatarHead-\(kit.code)")
        print("✓ \(kit.code)")
    }
}

// MARK: - Stage 3: looks (headwear, hair, facial hair, skin per team)

/// What sits on (or replaces) the render's tall quiff.
enum Headwear { case bare, cap, helmet, sunHat, headband }
/// Hair where it shows: `.quiff` is the render's own; `.short` squashes it into a short brushed-up cut.
enum HairStyle { case quiff, short }
enum HairColour { case black, darkBrown, brown, sandy, blond, auburn }
enum FacialHair { case none, stubble, moustache, shortBeard, beard }
/// Mid-tones of a natural range of skin colours; `.render` keeps the render's own.
enum SkinTone { case render, deep, darkBrown, brown, medium, light, tan, fair }
/// Gear colours come from the kit unless a hex is given.
enum GearColour { case shirt, trim, hex(UInt32) }

struct Look {
    var headwear: Headwear
    var gear: GearColour = .shirt
    /// Logo dot / stripe / hat band.
    var accent: GearColour = .trim
    /// Cap brim / helmet peak colour (nil = same as the gear).
    var brim: GearColour? = nil
    /// Only shows on bare heads and under headbands (caps, helmets and hats cover the quiff).
    var hairStyle: HairStyle = .short
    var hair: HairColour
    var facialHair: FacialHair = .none
    var skin: SkinTone
}

/// One look per nation, spread so likely opponents differ at badge size (IN/PK, AU/EN, ZA/NZ, IN/SL, PK/AF, WI/EN,
/// IE/SC/NL, NP/OM/AE, US/CA, NA/ZW): headwear type first, then gear colour, skin, hair and facial hair.
let teamLooks: [String: Look] = [
    "IN": Look(headwear: .bare, hairStyle: .quiff, hair: .black, skin: .render),
    "PK": Look(headwear: .cap, hair: .black, facialHair: .shortBeard, skin: .light),
    "AU": Look(headwear: .cap, gear: .trim, accent: .shirt, hair: .sandy, facialHair: .stubble, skin: .fair),
    "EN": Look(headwear: .helmet, hair: .brown, skin: .fair),
    "ZA": Look(headwear: .helmet, hair: .black, skin: .deep),
    "NZ": Look(headwear: .sunHat, hair: .brown, facialHair: .beard, skin: .fair),
    "LK": Look(headwear: .cap, hair: .black, facialHair: .moustache, skin: .darkBrown),
    "BD": Look(headwear: .helmet, hair: .black, facialHair: .stubble, skin: .brown),
    "AF": Look(headwear: .headband, gear: .trim, accent: .shirt, hair: .black, facialHair: .beard, skin: .light),
    "WI": Look(headwear: .sunHat, hair: .black, facialHair: .shortBeard, skin: .deep),
    "ZW": Look(headwear: .cap, hair: .black, skin: .deep),
    "IE": Look(headwear: .bare, hair: .auburn, skin: .fair),
    "SC": Look(headwear: .cap, hair: .sandy, facialHair: .shortBeard, skin: .fair),
    "NL": Look(headwear: .helmet, hair: .blond, skin: .fair),
    "NP": Look(headwear: .headband, hair: .black, skin: .light),
    "AE": Look(headwear: .cap, hair: .black, facialHair: .moustache, skin: .brown),
    "US": Look(headwear: .cap, brim: .trim, hair: .darkBrown, facialHair: .shortBeard, skin: .medium),
    "OM": Look(headwear: .helmet, hair: .black, facialHair: .beard, skin: .brown),
    "NA": Look(headwear: .bare, hair: .blond, facialHair: .stubble, skin: .tan),
    "CA": Look(headwear: .headband, hair: .black, facialHair: .stubble, skin: .medium),
]

/// Face geometry in source pixels (top-left origin). Jaw, lips and nose from VNDetectFaceLandmarksRequest on the render
/// (`make_avatars landmarks` prints them; the jaw's right side is nudged out to the measured cheek edge); brows and eyes
/// measured on crops (Vision puts them ~8 px low on this stylised face).
enum Face {
    static let midX = 1053.0
    static let jaw: [CGPoint] = [(951, 376), (952, 400), (954, 425), (959, 449), (969, 471), (985, 489), (1006, 503), (1029, 513),
                                 (1053, 518), (1078, 513), (1100, 502), (1119, 486), (1134, 467), (1143, 442), (1149, 418),
                                 (1152, 393), (1152, 369)].map { CGPoint(x: $0.0, y: $0.1) }
    static let browBoxes = [(x0: 964, y0: 318, x1: 1047, y1: 364), (x0: 1059, y0: 314, x1: 1145, y1: 356)]
    static let eyeBoxes = [(x0: 968, y0: 358, x1: 1030, y1: 393), (x0: 1076, y0: 356, x1: 1138, y1: 393)]
    /// Where hair can be (the quiff and the side hair down to the ears).
    static let hairBox = (x0: 880, y0: 95, x1: 1230, y1: 430)
    /// Mouth line and the bottom of the nose (moustache band).
    static let mouthY = 448.0, noseBottomY = 437.0
}

/// Gear is drawn in this window around the head (source pixels).
enum Region {
    static let x0 = 735, y0 = 80, w = 530, h = 520
}

struct V3 {
    var x, y, z: Double
    init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }
    static func + (a: V3, b: V3) -> V3 { V3(a.x + b.x, a.y + b.y, a.z + b.z) }
    static func * (a: V3, s: Double) -> V3 { V3(a.x * s, a.y * s, a.z * s) }
    func dot(_ b: V3) -> Double { x * b.x + y * b.y + z * b.z }
    var normalized: V3 { let l = max(1e-9, (x * x + y * y + z * z).squareRoot()); return V3(x / l, y / l, z / l) }
}

typealias RGB = (r: Double, g: Double, b: Double)

func clamp01(_ v: Double) -> Double { max(0, min(1, v)) }
func smoothstep(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
    let t = clamp01((x - e0) / (e1 - e0))
    return t * t * (3 - 2 * t)
}
func mix(_ a: RGB, _ b: RGB, _ t: Double) -> RGB { (a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t) }
func scale(_ a: RGB, _ s: Double) -> RGB { (a.r * s, a.g * s, a.b * s) }

/// Deterministic hash noise in 0...1.
func hash2(_ x: Int, _ y: Int, _ seed: Int = 0) -> Double {
    var h = UInt64(bitPattern: Int64(x &* 374_761_393 &+ y &* 668_265_263 &+ seed &* 1_442_695_041))
    h = (h ^ (h >> 13)) &* 1_274_126_177
    h ^= h >> 16
    return Double(h & 0xFFFF) / 65535
}

/// Smooth value noise in 0...1 with the given cell size.
func valueNoise(_ x: Double, _ y: Double, cell: Double, seed: Int = 0) -> Double {
    let fx = x / cell, fy = y / cell
    let ix = Int(floor(fx)), iy = Int(floor(fy))
    let tx = fx - floor(fx), ty = fy - floor(fy)
    let sx = tx * tx * (3 - 2 * tx), sy = ty * ty * (3 - 2 * ty)
    let a = hash2(ix, iy, seed), b = hash2(ix + 1, iy, seed), c = hash2(ix, iy + 1, seed), d = hash2(ix + 1, iy + 1, seed)
    return (a + (b - a) * sx) + ((c + (d - c) * sx) - (a + (b - a) * sx)) * sy
}

/// Seeded generator so every run paints the same strands.
struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        var z = state
        z = (z ^ (z >> 33)) &* 0xFF51AFD7ED558CCD
        return z ^ (z >> 33)
    }
}

/// A soft 0...1 mask over `Region`, addressed in source pixels.
struct Mask {
    var v: [Double]
    init(_ value: Double = 0) { v = [Double](repeating: value, count: Region.w * Region.h) }
    subscript(x: Int, y: Int) -> Double {
        get {
            let lx = x - Region.x0, ly = y - Region.y0
            guard lx >= 0, ly >= 0, lx < Region.w, ly < Region.h else { return 0 }
            return v[ly * Region.w + lx]
        }
        set {
            let lx = x - Region.x0, ly = y - Region.y0
            guard lx >= 0, ly >= 0, lx < Region.w, ly < Region.h else { return }
            v[ly * Region.w + lx] = newValue
        }
    }
    static func * (a: Mask, b: Mask) -> Mask { var m = a; for i in m.v.indices { m.v[i] *= b.v[i] }; return m }
    func union(_ b: Mask) -> Mask { var m = self; for i in m.v.indices { m.v[i] = max(m.v[i], b.v[i]) }; return m }
    var inverted: Mask { var m = self; for i in m.v.indices { m.v[i] = 1 - m.v[i] }; return m }
    func shifted(dx: Int, dy: Int) -> Mask {
        var m = Mask()
        for ly in 0..<Region.h {
            for lx in 0..<Region.w {
                let sx = lx - dx, sy = ly - dy
                guard sx >= 0, sy >= 0, sx < Region.w, sy < Region.h else { continue }
                m.v[ly * Region.w + lx] = v[sy * Region.w + sx]
            }
        }
        return m
    }
    /// Three box passes ≈ Gaussian.
    func blurred(_ radius: Int) -> Mask {
        guard radius > 0 else { return self }
        var a = v, b = v
        let w = Region.w, h = Region.h, n = Double(2 * radius + 1)
        for _ in 0..<3 {
            for y in 0..<h {
                var acc = 0.0
                for i in -radius...radius { acc += a[y * w + max(0, min(w - 1, i))] }
                for x in 0..<w {
                    b[y * w + x] = acc / n
                    acc += a[y * w + min(w - 1, x + radius + 1)] - a[y * w + max(0, x - radius)]
                }
            }
            for x in 0..<w {
                var acc = 0.0
                for i in -radius...radius { acc += b[max(0, min(h - 1, i)) * w + x] }
                for y in 0..<h {
                    a[y * w + x] = acc / n
                    acc += b[min(h - 1, y + radius + 1) * w + x] - b[max(0, y - radius) * w + x]
                }
            }
        }
        var m = Mask()
        m.v = a
        return m
    }
    /// Surface normal of the mask treated as a height field (a "pillow" that rounds the shape's edges).
    func normal(x: Int, y: Int, strength: Double) -> V3 {
        let dx = (self[x + 1, y] - self[x - 1, y]) / 2, dy = (self[x, y + 1] - self[x, y - 1]) / 2
        return V3(-dx * strength, -dy * strength, 1).normalized
    }
}

/// Rasterises CoreGraphics drawing (white on black, source coordinates, y down) into a mask.
func rasterize(_ draw: (CGContext) -> Void) -> Mask {
    let ctx = CGContext(data: nil, width: Region.w, height: Region.h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    ctx.translateBy(x: 0, y: CGFloat(Region.h))
    ctx.scaleBy(x: 1, y: -1)
    ctx.translateBy(x: -CGFloat(Region.x0), y: -CGFloat(Region.y0))
    ctx.setFillColor(gray: 1, alpha: 1)
    ctx.setStrokeColor(gray: 1, alpha: 1)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    draw(ctx)
    let data = ctx.data!.assumingMemoryBound(to: UInt8.self)
    var m = Mask()
    for y in 0..<Region.h {
        for x in 0..<Region.w { m.v[y * Region.w + x] = Double(data[y * ctx.bytesPerRow + x]) / 255 }
    }
    return m
}

/// Closed path through points sampled from a curve.
func polygon(_ points: [CGPoint]) -> CGPath {
    let path = CGMutablePath()
    path.addLines(between: points)
    path.closeSubpath()
    return path
}

func sample(_ from: Double, _ to: Double, steps: Int = 80, _ f: (Double) -> CGPoint) -> [CGPoint] {
    (0...steps).map { f(from + (to - from) * Double($0) / Double(steps)) }
}

func ellipseMask(cx: Double, cy: Double, rx: Double, ry: Double) -> Mask {
    rasterize { $0.fillEllipse(in: CGRect(x: cx - rx, y: cy - ry, width: 2 * rx, height: 2 * ry)) }
}

/// Everything above (or below) a curve y = f(x) between x0 and x1, extended sideways with the end values.
func regionAbove(_ f: (Double) -> Double, x0: Double = Double(Region.x0) - 5, x1: Double = Double(Region.x0 + Region.w) + 5) -> Mask {
    var points = sample(x0, x1) { CGPoint(x: $0, y: f($0)) }
    points.append(CGPoint(x: x1, y: Double(Region.y0) - 5))
    points.append(CGPoint(x: x0, y: Double(Region.y0) - 5))
    return rasterize { $0.addPath(polygon(points)); $0.fillPath() }
}

func regionBelow(_ f: (Double) -> Double) -> Mask { regionAbove(f).inverted }

// MARK: Masks on the render

struct RenderMasks {
    /// Skin weight over the whole image (face, neck, arms, hands).
    var skin: [Double]
    /// Hair weight (0 outside Face.hairBox) and eyebrow weight.
    var hair: [Double]
    var brows: [Double]
    /// Mean HSL of the face skin.
    var skinRef: (h: Double, s: Double, l: Double)
    /// Hair luminance percentiles (for the hair gradient map).
    var hairLow: Double, hairHigh: Double
}

func inBox(_ x: Int, _ y: Int, _ b: (x0: Int, y0: Int, x1: Int, y1: Int)) -> Bool { x >= b.x0 && x <= b.x1 && y >= b.y0 && y <= b.y1 }

func renderMasks(_ bmp: Bitmap) -> RenderMasks {
    let n = bmp.width * bmp.height
    var skin = [Double](repeating: 0, count: n), hair = skin, brows = skin
    var sumH = 0.0, sumS = 0.0, sumL = 0.0, count = 0.0
    var hairLums: [Double] = []
    for y in 0..<bmp.height {
        for x in 0..<bmp.width {
            let p = bmp[x, y]
            guard p.a > 0.02 else { continue }
            let i = y * bmp.width + x
            let c = hsv(p.r, p.g, p.b)
            let inEye = Face.eyeBoxes.contains { inBox(x, y, $0) }
            // Brows: the dark strokes inside the brow boxes.
            var brow = 0.0
            if Face.browBoxes.contains(where: { inBox(x, y, $0) }) { brow = smoothstep(0.27, 0.14, c.v) }
            brows[i] = brow
            // Skin: warm hue, clearly saturated, not too dark.
            let hue = c.h > 180 ? c.h - 360 : c.h // skin ≈ 0...20
            var w = smoothstep(40, 32, hue) * smoothstep(-30, -18, hue)
            w *= smoothstep(0.26, 0.38, c.s) * smoothstep(0.05, 0.12, c.v)
            // The render's blue rim light turns the shadow side of the face and neck purple (hair rim stays blue, ~225°).
            let inArms = armBoxes.contains { inBox(x, y, $0) }
            if (x > 900 && x < 1200 && y > 285 && y < 660) || inArms {
                w = max(w, smoothstep(248, 262, c.h) * smoothstep(0.1, 0.18, c.s) * smoothstep(0.08, 0.14, c.v))
            }
            if y >= kitTop && part(p, y: y) != .other { w = 0 }
            w *= 1 - brow
            skin[i] = w
            if w > 0.9 && y > 290 && y < kitTop && x > 940 && x < 1165 {
                let l = hsl(p.r, p.g, p.b)
                sumH += l.h > 180 ? l.h - 360 : l.h; sumS += l.s; sumL += l.l; count += 1
            }
            // Hair: everything else in the hair box (dark strands, warm-grey highlights, blue rim light, fringe).
            if inBox(x, y, Face.hairBox) && !inEye {
                let hw = (1 - w) * (1 - brow) * smoothstep(0.92, 0.8, c.v)
                hair[i] = hw
                if hw > 0.9 && p.a > 0.9 { hairLums.append(luminance(p.r, p.g, p.b)) }
            }
        }
    }
    hairLums.sort()
    let low = hairLums.isEmpty ? 0.05 : hairLums[hairLums.count / 10]
    let high = hairLums.isEmpty ? 0.6 : hairLums[hairLums.count * 97 / 100]
    let ref = (h: sumH / max(1, count), s: sumS / max(1, count), l: sumL / max(1, count))
    print(String(format: "skin ref h %.1f s %.3f l %.3f (%d px); hair lum p10 %.3f p97 %.3f", ref.h, ref.s, ref.l, Int(count), low, high))
    return RenderMasks(skin: skin, hair: hair, brows: brows, skinRef: ref, hairLow: low, hairHigh: high)
}

/// Debug: masks (red skin, green hair, blue brows) → /tmp/avatar-masks.png (head) and /tmp/avatar-masks-body.png.
func debugMasks() {
    let base = preparedBase()
    let masks = renderMasks(base)
    func overlay(_ x: Int, _ y: Int) -> (r: Double, g: Double, b: Double, a: Double) {
        let i = y * base.width + x
        let p = base[x, y]
        let g = luminance(p.r, p.g, p.b) * 0.5 * p.a + 0.25
        return (g + masks.skin[i] * 0.5, g + masks.hair[i] * 0.5, g + masks.brows[i] * 0.6, 1)
    }
    var head = Bitmap(width: Region.w, height: Region.h)
    for ly in 0..<Region.h { for lx in 0..<Region.w { head[lx, ly] = overlay(lx + Region.x0, ly + Region.y0) } }
    writePNG(head.cgImage(), to: URL(fileURLWithPath: "/tmp/avatar-masks.png"))
    let crop = bodyCrop
    var body = Bitmap(width: Int(crop.width) / 2, height: Int(crop.height) / 2)
    for ly in 0..<body.height { for lx in 0..<body.width { body[lx, ly] = overlay(Int(crop.minX) + lx * 2, Int(crop.minY) + ly * 2) } }
    writePNG(body.cgImage(), to: URL(fileURLWithPath: "/tmp/avatar-masks-body.png"))
}

// MARK: Skin, hair and brows

func toLinear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
func toSRGB(_ c: Double) -> Double { let v = max(0, c); return v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055 }
func linearLuminance(_ c: RGB) -> Double { 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b }
/// Soft shoulder so lighter skin under the render's strong key light doesn't clip to flat white.
func shoulder(_ v: Double) -> Double { v < 0.75 ? v : 0.75 + 0.25 * (1 - exp(-(v - 0.75) / 0.25)) }

/// Average face colour (sRGB) of each tone; the render's own is ≈ #A84A36.
func skinTarget(_ tone: SkinTone) -> RGB? {
    switch tone {
    case .render: nil
    case .deep: rgb(0x5E3426)
    case .darkBrown: rgb(0x8A4D36)
    case .brown: rgb(0x9A5E44)
    case .medium: rgb(0xB06E4E)
    case .light: rgb(0xC08560)
    case .tan: rgb(0xC9926E)
    case .fair: rgb(0xDBA488)
    }
}

/// Gradient-map stops (shadow, mid, highlight) and a gamma that lifts the render's mostly-black strands.
func hairStops(_ colour: HairColour) -> (dark: RGB, mid: RGB, light: RGB, gamma: Double)? {
    switch colour {
    case .black: nil
    case .darkBrown: (rgb(0x120B07), rgb(0x40281A), rgb(0x8A6A54), 0.8)
    case .brown: (rgb(0x1C110A), rgb(0x5E3B22), rgb(0xB08A66), 0.62)
    case .sandy: (rgb(0x3A2614), rgb(0x9A7448), rgb(0xE6CFA0), 0.5)
    case .blond: (rgb(0x46301A), rgb(0xB89257), rgb(0xF7E6B4), 0.45)
    case .auburn: (rgb(0x240B05), rgb(0x8A3417), rgb(0xD9865A), 0.55)
    }
}

func hairColour(_ stops: (dark: RGB, mid: RGB, light: RGB, gamma: Double), _ t: Double) -> RGB {
    let u = pow(clamp01(t), stops.gamma)
    return u < 0.5 ? mix(stops.dark, stops.mid, u * 2) : mix(stops.mid, stops.light, (u - 0.5) * 2)
}

/// Render shading at a pixel: its linear luminance relative to the average face skin (≈1 on average skin).
func skinShading(_ p: (r: Double, g: Double, b: Double, a: Double), ref: RGB) -> Double {
    linearLuminance((toLinear(p.r), toLinear(p.g), toLinear(p.b))) / linearLuminance(ref)
}

func applySkin(_ bmp: inout Bitmap, base: Bitmap, masks: RenderMasks, tone: SkinTone) {
    guard let target = skinTarget(tone) else { return }
    let refS = rgbFromHSL(masks.skinRef.h < 0 ? masks.skinRef.h + 360 : masks.skinRef.h, masks.skinRef.s, masks.skinRef.l)
    let refLin: RGB = (toLinear(refS.0), toLinear(refS.1), toLinear(refS.2))
    let tLin: RGB = (toLinear(target.r), toLinear(target.g), toLinear(target.b))
    let refDot = refLin.r * refLin.r + refLin.g * refLin.g + refLin.b * refLin.b
    let k = min(1, linearLuminance(tLin) / linearLuminance(refLin))
    for y in 0..<bmp.height {
        for x in 0..<bmp.width {
            let w = masks.skin[y * bmp.width + x]
            guard w > 0.001 else { continue }
            let p = base[x, y]
            // Swap the albedo, keep the light (linear light): the pixel is shading · ref + a residual (rim light, redder
            // lips…); the residual is scaled down for darker tones so it can't tint them.
            let inLin: RGB = (toLinear(p.r), toLinear(p.g), toLinear(p.b))
            let s = (inLin.r * refLin.r + inLin.g * refLin.g + inLin.b * refLin.b) / refDot
            let res: RGB = (inLin.r - refLin.r * s, inLin.g - refLin.g * s, inLin.b - refLin.b * s)
            let out: RGB = (toSRGB(shoulder(tLin.r * s + res.r * k)), toSRGB(shoulder(tLin.g * s + res.g * k)),
                            toSRGB(shoulder(tLin.b * s + res.b * k)))
            let q = bmp[x, y]
            let m = mix((q.r, q.g, q.b), out, w)
            bmp[x, y] = (m.r, m.g, m.b, q.a)
        }
    }
}

func applyHairColour(_ bmp: inout Bitmap, base: Bitmap, masks: RenderMasks, colour: HairColour) {
    guard let stops = hairStops(colour) else { return }
    let b = Face.hairBox
    for y in b.y0...b.y1 {
        for x in b.x0...b.x1 {
            let i = y * bmp.width + x
            let hw = masks.hair[i], bw = masks.brows[i]
            guard hw > 0.001 || bw > 0.001 else { continue }
            let p = base[x, y]
            let lum = luminance(p.r, p.g, p.b)
            var out = hairColour(stops, (lum - masks.hairLow) / (masks.hairHigh - masks.hairLow))
            // Keep some of the render's own tint (warm highlights, blue rim light).
            out = (out.r + (p.r - lum) * 0.4, out.g + (p.g - lum) * 0.4, out.b + (p.b - lum) * 0.4)
            // Brows: a darker take on the hair colour.
            let browColour = mix(stops.dark, stops.mid, clamp01(0.15 + lum * 1.2))
            let q = bmp[x, y]
            var m = mix((q.r, q.g, q.b), out, hw)
            m = mix(m, browColour, bw)
            bmp[x, y] = (clamp01(m.r), clamp01(m.g), clamp01(m.b), q.a)
        }
    }
}

/// Squashes the quiff into a short brushed-up cut: above the hairline each column is compressed towards it.
func squashHair(_ bmp: inout Bitmap, masks: RenderMasks) {
    let b = Face.hairBox, width = bmp.width
    // Pivot per column: the top of the skin under the hair (forehead, temples, ears), else the bottom of the hair.
    var pivot = [Double](repeating: Double(b.y1), count: b.x1 - b.x0 + 1)
    for x in b.x0...b.x1 {
        var found: Int?
        var lastHair = b.y0
        for y in 230...b.y1 {
            if masks.hair[y * width + x] > 0.5 && bmp[x, y].a > 0.5 { lastHair = y }
            if (0..<4).allSatisfy({ masks.skin[(y + $0) * width + x] > 0.6 }) { found = y; break }
        }
        pivot[x - b.x0] = Double(found ?? (lastHair + 1))
    }
    // Smooth the pivot line so strands don't kink between columns.
    var smooth = pivot
    for _ in 0..<3 {
        let src = smooth
        for i in src.indices {
            let lo = max(0, i - 14), hi = min(src.count - 1, i + 14)
            smooth[i] = src[lo...hi].reduce(0, +) / Double(hi - lo + 1)
        }
    }
    let source = bmp
    for x in b.x0...b.x1 {
        let p = min(smooth[x - b.x0], pivot[x - b.x0] + 4)
        let u = max(-1, min(1, (Double(x) - Face.midX) / 140))
        let k = 0.52 + 0.3 * u * u
        for y in 60..<Int(p) {
            let sy = p - (p - Double(y)) / k
            var out: (r: Double, g: Double, b: Double, a: Double) = (0, 0, 0, 0)
            if sy >= 1 {
                let y0 = Int(floor(sy)), t = sy - floor(sy)
                let a = source[x, y0], c = source[x, min(source.height - 1, y0 + 1)]
                let wa = a.a * (1 - t), wc = c.a * t, wsum = max(1e-9, wa + wc)
                out = ((a.r * wa + c.r * wc) / wsum, (a.g * wa + c.g * wc) / wsum, (a.b * wa + c.b * wc) / wsum, wa + wc)
            }
            bmp[x, y] = out
        }
    }
}

// MARK: Facial hair

/// Jaw contour pushed out from the face centre (so a beard gets some volume past the jaw).
func jawOutline(outset: Double) -> [CGPoint] {
    Face.jaw.map { p in
        let dx = p.x - Face.midX, dy = p.y - 400, l = max(1, (dx * dx + dy * dy).squareRoot())
        return CGPoint(x: p.x + dx / l * outset, y: p.y + dy / l * outset)
    }
}

func facialHairRegion(_ kind: FacialHair) -> Mask {
    // Cheek line from the right sideburn, round under the lower lip, back up to the left sideburn.
    let lowCheeks: [(Double, Double)] = [(1146, 370), (1143, 400), (1133, 424), (1118, 440), (1106, 452), (1094, 466), (1076, 473),
                                         (1053, 476), (1030, 473), (1012, 467), (1001, 454), (989, 444), (974, 428), (963, 402), (957, 372)]
    let highCheeks: [(Double, Double)] = [(1146, 362), (1140, 392), (1128, 414), (1112, 430), (1104, 446), (1094, 466), (1076, 472),
                                          (1053, 475), (1030, 472), (1012, 466), (1003, 448), (994, 434), (977, 418), (964, 392), (957, 362)]
    let moustache: [(Double, Double)] = [(1000, 453), (1010, 444), (1026, 438), (1042, 436), (1053, 439), (1064, 436), (1080, 436),
                                         (1097, 441), (1109, 450), (1098, 450), (1080, 447), (1053, 449), (1026, 448), (1008, 452)]
    func pts(_ a: [(Double, Double)]) -> [CGPoint] { a.map { CGPoint(x: $0.0, y: $0.1) } }
    switch kind {
    case .none: return Mask()
    case .moustache:
        return rasterize { $0.addPath(polygon(pts(moustache))); $0.fillPath() }
    case .stubble, .shortBeard:
        return rasterize {
            $0.addPath(polygon(jawOutline(outset: kind == .shortBeard ? 4 : 1) + pts(lowCheeks)))
            $0.addPath(polygon(pts(moustache)))
            $0.fillPath()
        }
    case .beard:
        return rasterize {
            $0.addPath(polygon(jawOutline(outset: 8) + pts(highCheeks)))
            $0.addPath(polygon(pts(moustache)))
            $0.fillPath()
        }
    }
}

/// Short strokes flowing down the jaw (and outwards on the moustache), as a 0...1 strand texture.
func strandTexture(seed: UInt64, length: ClosedRange<Double>, count: Int) -> Mask {
    var random = SeededRandom(state: seed)
    return rasterize { ctx in
        for _ in 0..<count {
            let x = Double.random(in: 940...1165, using: &random), y = Double.random(in: 350...535, using: &random)
            var dir: (Double, Double)
            if y < Face.mouthY + 2 && y > Face.noseBottomY - 6 && abs(x - Face.midX) < 60 {
                dir = ((x - Face.midX) / 60, 0.7) // moustache: outwards and down
            } else {
                dir = ((x - Face.midX) / 160, 1) // beard: down, fanning out along the jaw
            }
            let l = Double.random(in: length, using: &random) / max(1e-9, (dir.0 * dir.0 + dir.1 * dir.1).squareRoot())
            ctx.setStrokeColor(gray: Double.random(in: 0.35...1, using: &random), alpha: 0.85)
            ctx.setLineWidth(Double.random(in: 1.0...1.8, using: &random))
            ctx.move(to: CGPoint(x: x, y: y))
            ctx.addLine(to: CGPoint(x: x + dir.0 * l, y: y + dir.1 * l))
            ctx.strokePath()
        }
    }
}

func applyFacialHair(_ bmp: inout Bitmap, base: Bitmap, masks: RenderMasks, look: Look) {
    guard look.facialHair != .none else { return }
    let stops = hairStops(look.hair) ?? (rgb(0x0A0908), rgb(0x2A2522), rgb(0x6E6660), 1.0)
    let region = facialHairRegion(look.facialHair).blurred(look.facialHair == .beard ? 3 : 2)
    let stubble = look.facialHair == .stubble
    let strands = strandTexture(seed: 7, length: stubble ? 1.5...3 : 5...10, count: stubble ? 9000 : 6000)
    let refS = rgbFromHSL(masks.skinRef.h < 0 ? masks.skinRef.h + 360 : masks.skinRef.h, masks.skinRef.s, masks.skinRef.l)
    let refLin: RGB = (toLinear(refS.0), toLinear(refS.1), toLinear(refS.2))
    let density: Double = switch look.facialHair {
    case .stubble: 0.5
    case .moustache: 0.95
    case .shortBeard: 0.85
    case .beard, .none: 0.97
    }
    for y in Region.y0..<(Region.y0 + Region.h) {
        for x in Region.x0..<(Region.x0 + Region.w) {
            let r = region[x, y]
            guard r > 0.002 else { continue }
            let q = bmp[x, y]
            guard q.a > 0.05 else { continue }
            let strand = strands[x, y]
            // Light the hair like the face under it (render shading), so the shadow side stays dark.
            let shade = min(1.5, max(0.15, skinShading(base[x, y], ref: refLin)))
            let t = (0.08 + 0.5 * strand) * pow(shade, 0.8)
            let colour = hairColour(stops, t)
            let alpha = stubble ? r * density * (0.35 + 0.65 * strand) : r * density * (0.6 + 0.4 * strand)
            let m = mix((q.r, q.g, q.b), colour, clamp01(alpha))
            bmp[x, y] = (m.r, m.g, m.b, q.a)
        }
    }
}

/// The app's avatar asset folder (or $AVATAR_OUT, to try changes without touching the app).
func avatarsFolder() -> URL {
    if let out = ProcessInfo.processInfo.environment["AVATAR_OUT"] { return URL(fileURLWithPath: out, isDirectory: true) }
    return root.deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Lofomatix/Resources/Assets.xcassets/Avatars", isDirectory: true)
}

struct Gear {
    var layer: Layer
    /// Where hair is cleared before the gear goes on.
    var erase: Mask
    /// Contact and cast shadows on the head.
    var shadow: Mask
}

// MARK: Gear shading

/// Key light from the upper left (as in the render), viewer along +z; image y points down.
let lightDir = V3(-0.45, -0.75, 0.7).normalized
let halfVector = (lightDir + V3(0, 0, 1)).normalized

struct Material {
    var gloss = 0.05, shininess = 10.0, reflect = 0.0, rim = 0.3, texture = 0.0, wrap = 0.25
}
let fabric = Material(gloss: 0.05, shininess: 8, reflect: 0, rim: 0.35, texture: 0.07, wrap: 0.3)
let terry = Material(gloss: 0.02, shininess: 6, reflect: 0, rim: 0.3, texture: 0.2, wrap: 0.35)
let plastic = Material(gloss: 0.75, shininess: 45, reflect: 0.35, rim: 0.45, texture: 0, wrap: 0.1)
let metal = Material(gloss: 0.9, shininess: 28, reflect: 0.45, rim: 0.4, texture: 0, wrap: 0)
let padding = Material(gloss: 0.04, shininess: 8, reflect: 0, rim: 0.2, texture: 0.05, wrap: 0.3)

func shade(_ albedo: RGB, _ n: V3, _ m: Material, x: Int, y: Int) -> RGB {
    let diffuse = max(0, (n.dot(lightDir) + m.wrap) / (1 + m.wrap))
    let ambient = 0.26 + 0.14 * (0.5 - 0.5 * n.y)
    var c = scale(albedo, ambient + 0.82 * diffuse)
    let spec = m.gloss * pow(max(0, n.dot(halfVector)), m.shininess)
    // Glossy surfaces pick up the render's sky (cyan above, indigo below), stronger at grazing angles.
    let fresnel = pow(1 - max(0, n.z), 3)
    let env = mix((0.22, 0.24, 0.5), (0.55, 0.86, 1.0), clamp01(0.5 - 2 * n.z * n.y))
    let refl = m.reflect * (0.06 + 0.94 * fresnel)
    // The render's blue rim light from the right.
    let rim = m.rim * pow(1 - max(0, n.z), 2) * smoothstep(-0.1, 0.7, n.x)
    c = (c.r + spec + env.r * refl + 0.4 * rim, c.g + spec + env.g * refl + 0.72 * rim, c.b + spec + env.b * refl + rim)
    if m.texture > 0 {
        let grain = (hash2(x, y, 3) - 0.5) + 0.6 * (valueNoise(Double(x), Double(y), cell: 3, seed: 5) - 0.5)
        c = scale(c, 1 + m.texture * grain)
    }
    return c
}

/// Normal of an ellipsoid centred at (cx, cy) seen from the front.
func domeNormal(_ x: Int, _ y: Int, cx: Double, cy: Double, rx: Double, ry: Double, rz: Double) -> V3 {
    let u = (Double(x) - cx) / rx, v = (Double(y) - cy) / ry
    let w = max(0.02, 1 - u * u - v * v).squareRoot()
    return V3(u / rx, v / ry, w / rz).normalized
}

/// Tilts a base normal by a pillow normal (rounded edges).
func bend(_ n: V3, _ p: V3, _ amount: Double = 1) -> V3 { V3(n.x + p.x * amount, n.y + p.y * amount, n.z).normalized }

func forEach(_ m: Mask, _ body: (Int, Int, Double) -> Void) {
    for ly in 0..<Region.h {
        for lx in 0..<Region.w {
            let a = m.v[ly * Region.w + lx]
            if a > 0.002 { body(lx + Region.x0, ly + Region.y0, a) }
        }
    }
}

func darker(_ c: RGB, _ t: Double) -> RGB { scale(c, 1 - t) }

/// Very dark kit colours (NZ black) would render as a flat blob; lift them a little.
func gearAlbedo(_ c: RGB) -> RGB {
    let l = luminance(c.r, c.g, c.b)
    return l < 0.16 ? mix(c, (0.3, 0.31, 0.33), (0.16 - l) / 0.16 * 0.35) : c
}

/// A seam projected from a meridian (azimuth φ) of an ellipsoid, from the crown down to `bottom`.
func meridian(cx: Double, cy: Double, rx: Double, ry: Double, phi: Double, until bottom: (Double) -> Double) -> [CGPoint] {
    var points: [CGPoint] = []
    for i in 0...120 {
        let theta = Double(i) / 120 * 1.9
        let p = CGPoint(x: cx + rx * sin(theta) * sin(phi), y: cy - ry * cos(theta))
        if p.y > bottom(p.x) { break }
        points.append(p)
    }
    return points
}

func combinedShadow(_ parts: [(Mask, Double)]) -> Mask {
    var out = Mask()
    for i in out.v.indices {
        var keep = 1.0
        for (m, strength) in parts { keep *= 1 - min(1, m.v[i] * strength) }
        out.v[i] = 1 - keep
    }
    return out
}

func makeGear(_ look: Look, kit: Kit, figure: Mask) -> Gear? {
    let main = gearAlbedo(gearColour(look.gear, kit: kit)), accent = gearColour(look.accent, kit: kit)
    let brim = look.brim.map { gearAlbedo(gearColour($0, kit: kit)) } ?? main
    switch look.headwear {
    case .bare: return nil
    case .cap: return capGear(main: main, accent: accent, brimColour: brim)
    case .helmet: return helmetGear(main: main, accent: accent, peakColour: brim)
    case .sunHat: return sunHatGear(main: main, accent: accent)
    case .headband: return headbandGear(main: main, accent: accent, figure: figure)
    }
}

// MARK: Cap

/// Six-panel cricket cap: domed crown with seams, button, eyelets and a logo dot; curved brim with stitching.
func capGear(main: RGB, accent: RGB, brimColour: RGB) -> Gear {
    let cx = Face.midX, cy = 340.0, rx = 130.0, ry = 152.0, rz = 125.0
    /// Lower edge of the crown: high on the forehead, down to the ears at the sides.
    func edge(_ x: Double) -> Double { let u = (x - cx) / rx; return 294 + 20 * u * u + 38 * u * u * u * u }
    let crown = ellipseMask(cx: cx, cy: cy, rx: rx, ry: ry) * regionAbove(edge)
    let brimCY = 294.0, brimRX = 128.0, brimRY = 37.0
    let brim = ellipseMask(cx: cx, cy: brimCY, rx: brimRX, ry: brimRY) * regionBelow { edge($0) - 2 }
    let crownPillow = crown.blurred(5), brimPillow = brim.blurred(3)

    // Seams at ±32° and ±90° (the latter on the silhouette), with a light edge beside each for relief.
    var seamPoints: [[CGPoint]] = []
    for phi in [-0.56, 0.56, -1.5, 1.5] { seamPoints.append(meridian(cx: cx, cy: cy, rx: rx, ry: ry, phi: phi, until: edge)) }
    let seams = rasterize { ctx in ctx.setLineWidth(2.2); for s in seamPoints { ctx.addLines(between: s) }; ctx.strokePath() }
    let seamLight = rasterize { ctx in
        ctx.setLineWidth(1.4)
        for s in seamPoints { ctx.addLines(between: s.map { CGPoint(x: $0.x - 2, y: $0.y + 0.5) }) }
        ctx.strokePath()
    }
    // Button on top, eyelets on the side panels, logo dot on the front panel.
    let button = ellipseMask(cx: cx, cy: cy - ry + 7, rx: 8, ry: 6)
    let eyelets = rasterize { ctx in
        ctx.setLineWidth(2)
        for dx in [-88.0, 88.0] { ctx.strokeEllipse(in: CGRect(x: cx + dx - 4, y: 218, width: 8, height: 7)) }
    }
    let logoCY = 254.0
    let logoOuter = ellipseMask(cx: cx, cy: logoCY, rx: 14, ry: 13)
    let logoEdge = logoOuter * ellipseMask(cx: cx, cy: logoCY, rx: 11.5, ry: 10.5).inverted
    let logoPillow = logoOuter.blurred(2)
    // Brim: dark edge (its thickness) and rows of stitching parallel to the edge.
    let brimEdge = brim * brim.shifted(dx: 0, dy: -3).inverted
    let stitches = rasterize { ctx in
        ctx.setLineWidth(1.1)
        for d in [6.0, 11.5, 17.0, 22.5, 28.0] {
            ctx.addLines(between: sample(cx - brimRX, cx + brimRX) { x in
                let u = (x - cx) / (brimRX - d * 0.4)
                return CGPoint(x: x, y: brimCY + (brimRY - d) * max(0, 1 - u * u).squareRoot())
            })
        }
        ctx.strokePath()
    } * brim

    var layer = Layer()
    forEach(crown) { x, y, a in
        var albedo = main
        albedo = mix(albedo, accent, logoOuter[x, y])
        albedo = mix(albedo, darker(accent, 0.35), logoEdge[x, y])
        albedo = scale(albedo, (1 - 0.38 * seams[x, y]) * (1 + 0.16 * seamLight[x, y] * (1 - seams[x, y])))
        albedo = scale(albedo, 1 - 0.6 * eyelets[x, y])
        var n = domeNormal(x, y, cx: cx, cy: cy, rx: rx, ry: ry, rz: rz)
        n = bend(n, crownPillow.normal(x: x, y: y, strength: 9))
        n = bend(n, logoPillow.normal(x: x, y: y, strength: 5))
        layer.paint(x: x, y: y, colour: shade(albedo, n, fabric, x: x, y: y), alpha: a)
    }
    forEach(button) { x, y, a in
        let n = domeNormal(x, y, cx: cx, cy: cy - ry + 7, rx: 8, ry: 6, rz: 6)
        layer.paint(x: x, y: y, colour: shade(brimColour, n, fabric, x: x, y: y), alpha: a * crown[x, y + 4])
    }
    forEach(brim) { x, y, a in
        let u = (Double(x) - cx) / brimRX
        var n = V3(0.55 * u, -0.62, 0.78).normalized
        n = bend(n, brimPillow.normal(x: x, y: y, strength: 7))
        var albedo = scale(brimColour, 1 - 0.22 * stitches[x, y])
        albedo = scale(albedo, 1 - 0.45 * brimEdge[x, y])
        layer.paint(x: x, y: y, colour: shade(albedo, n, fabric, x: x, y: y), alpha: a)
    }

    let all = crown.union(brim)
    let shadow = combinedShadow([(all.shifted(dx: 1, dy: 3).blurred(3), 0.5), (brim.shifted(dx: 5, dy: 11).blurred(7), 0.55)])
    let erase = regionAbove { edge(min(cx + rx, max(cx - rx, $0))) - 2 }.blurred(1)
    return Gear(layer: layer, erase: erase, shadow: shadow)
}

// MARK: Helmet

/// Batting helmet: glossy shell with ear guards, a centre stripe, vents, a short peak and a metal face grille.
func helmetGear(main: RGB, accent: RGB, peakColour: RGB) -> Gear {
    let cx = Face.midX, cy = 347.0, rx = 134.0, ry = 162.0
    /// Front edge of the shell over the forehead.
    func front(_ x: Double) -> Double { let u = (x - cx) / 88; return 302 + 20 * u * u }
    func p(_ dx: Double, _ y: Double) -> CGPoint { CGPoint(x: cx + dx, y: y) }
    var outline = sample(Double.pi, 2 * Double.pi, steps: 120) { t in CGPoint(x: cx + rx * cos(t), y: cy + ry * sin(t)) }
    outline += [p(133, 400), p(127, 444), p(115, 468), p(101, 475), p(92, 467), p(89, 420), p(88, 340)]
    outline += sample(cx + 86, cx - 86) { CGPoint(x: $0, y: front($0)) }
    outline += [p(-88, 340), p(-89, 420), p(-92, 467), p(-101, 475), p(-115, 468), p(-127, 444), p(-133, 400)]
    let shell = rasterize { $0.addPath(polygon(outline)); $0.fillPath() }
    var openingPoints = [p(-88, 320), p(-89, 420), p(-92, 467), p(-80, 520), p(80, 520), p(92, 467), p(89, 420), p(88, 320)]
    openingPoints += sample(cx + 88, cx - 88) { CGPoint(x: $0, y: front($0)) }
    let opening = rasterize { $0.addPath(polygon(openingPoints)); $0.fillPath() }
    let rim = shell * opening.blurred(3)
    let shellPillow = shell.blurred(4)
    let peakCY = 304.0, peakRX = 106.0, peakRY = 27.0
    let peak = ellipseMask(cx: cx, cy: peakCY, rx: peakRX, ry: peakRY) * regionBelow { front($0) - 2 }
    let peakPillow = peak.blurred(3)
    let peakEdge = peak * peak.shifted(dx: 0, dy: -3).inverted
    let vents = rasterize { ctx in
        for side in [-1.0, 1.0] {
            ctx.saveGState()
            ctx.translateBy(x: cx + side * 74, y: 236)
            ctx.rotate(by: side * 0.75)
            ctx.addPath(CGPath(roundedRect: CGRect(x: -14, y: -3.5, width: 28, height: 7), cornerWidth: 3.5, cornerHeight: 3.5, transform: nil))
            ctx.fillPath()
            ctx.restoreGState()
        }
    }
    // Grille: two curved cross bars and three uprights.
    func lowerBar(_ x: Double) -> Double { let u = (x - cx) / 96; return 452 + 40 * (1 - u * u) }
    let bars = rasterize { ctx in
        ctx.setLineWidth(6.5)
        ctx.addLines(between: sample(cx - 91, cx + 91) { x in let u = (x - cx) / 91; return CGPoint(x: x, y: 406 + 6 * (1 - u * u)) })
        ctx.addLines(between: sample(cx - 95, cx + 95) { CGPoint(x: $0, y: lowerBar($0)) })
        for dx in [-44.0, 0, 44] {
            let top = 406 + 6 * (1 - (dx / 91) * (dx / 91))
            ctx.move(to: CGPoint(x: cx + dx, y: top))
            ctx.addLine(to: CGPoint(x: cx + dx, y: lowerBar(cx + dx)))
        }
        ctx.strokePath()
    }
    let bolts = rasterize { ctx in
        for (dx, y) in [(-91.0, 406.0), (91, 406), (-95, 452), (95, 452)] { ctx.fillEllipse(in: CGRect(x: cx + dx - 5, y: y - 5, width: 10, height: 10)) }
    }
    let barsPillow = bars.blurred(2), boltsPillow = bolts.blurred(2)
    let shellLight = luminance(main.r, main.g, main.b) > 0.45
    let grilleColour: RGB = shellLight ? (0.2, 0.21, 0.23) : (0.66, 0.68, 0.72)

    var layer = Layer()
    forEach(shell) { x, y, a in
        let fx = Double(x), fy = Double(y)
        var n: V3
        if fy <= cy {
            n = domeNormal(x, y, cx: cx, cy: cy, rx: rx, ry: ry, rz: rx)
        } else {
            let u = max(-0.97, min(0.97, (fx - cx) / rx))
            n = V3(u, 0.2 * (fy - cy) / 130, (1 - u * u).squareRoot()).normalized
        }
        n = bend(n, shellPillow.normal(x: x, y: y, strength: 10))
        // Centre stripe: a band of constant width over the crown (narrower towards the top in projection).
        var albedo = main
        if fy < front(fx) {
            let c = max(-1, min(1, (cy - fy) / ry)), half = 1.5 + 13 * (1 - c * c).squareRoot()
            albedo = mix(albedo, accent, clamp01(half - abs(fx - cx) + 0.5))
        }
        albedo = mix(albedo, (0.05, 0.05, 0.06), 0.85 * vents[x, y])
        var colour = shade(albedo, n, plastic, x: x, y: y)
        colour = mix(colour, shade((0.09, 0.09, 0.1), n, padding, x: x, y: y), min(1, rim[x, y] * 2.2))
        layer.paint(x: x, y: y, colour: colour, alpha: a)
    }
    forEach(peak) { x, y, a in
        let u = (Double(x) - cx) / peakRX
        let n = bend(V3(0.5 * u, -0.55, 0.8).normalized, peakPillow.normal(x: x, y: y, strength: 7))
        let albedo = scale(peakColour, 1 - 0.5 * peakEdge[x, y])
        layer.paint(x: x, y: y, colour: shade(albedo, n, plastic, x: x, y: y), alpha: a)
    }
    forEach(bars) { x, y, a in
        let n = bend(V3(0, 0, 1), barsPillow.normal(x: x, y: y, strength: 14))
        layer.paint(x: x, y: y, colour: shade(grilleColour, n, metal, x: x, y: y), alpha: a)
    }
    forEach(bolts) { x, y, a in
        let n = bend(V3(0, 0, 1), boltsPillow.normal(x: x, y: y, strength: 12))
        layer.paint(x: x, y: y, colour: shade(darker(grilleColour, 0.25), n, metal, x: x, y: y), alpha: a)
    }

    let body = shell.union(peak)
    let shadow = combinedShadow([(body.shifted(dx: 1, dy: 3).blurred(3), 0.5), (peak.shifted(dx: 4, dy: 10).blurred(6), 0.55),
                                 (bars.union(bolts).shifted(dx: 3, dy: 6).blurred(2), 0.45)])
    let erase = regionAbove { _ in cy }.union(shell.blurred(1))
    return Gear(layer: layer, erase: erase, shadow: shadow)
}

// MARK: Sun hat

/// Wide-brim ("floppy") sun hat: soft bucket crown with a team band, broad stitched brim drooping at the sides and
/// front, shading the face.
func sunHatGear(main: RGB, accent: RGB) -> Gear {
    let cx = Face.midX, brimCY = 288.0, brimRX = 184.0, brimRY = 45.0, droop = 28.0
    let crownCY = 300.0, crownRX = 110.0, crownRY = 106.0
    /// Brim centre line, sagging towards the sides.
    func sag(_ x: Double) -> Double { let u = (x - cx) / brimRX; return droop * u * u }
    /// Front of the crown's base where it meets the brim.
    func base(_ x: Double) -> Double { let u = min(1, abs(x - cx) / crownRX); return brimCY + sag(x) + 15 * (1 - u * u).squareRoot() }
    func brimRing(_ inset: Double, _ insetY: Double) -> [CGPoint] {
        sample(0, 2 * Double.pi, steps: 220) { t in
            let x = cx + (brimRX - inset) * cos(t)
            return CGPoint(x: x, y: brimCY + (brimRY - insetY) * sin(t) + sag(x))
        }
    }
    let brim = rasterize { $0.addPath(polygon(brimRing(0, 0))); $0.fillPath() }
    let crownShape = rasterize { ctx in
        // Bucket: a superellipse, a little narrower at the top.
        let n = 2.8
        ctx.addPath(polygon(sample(0, 2 * Double.pi, steps: 200) { t in
            let c = cos(t), s = sin(t)
            let taper = s < 0 ? 1 - 0.1 * pow(abs(s), 2) : 1
            return CGPoint(x: cx + crownRX * taper * (c < 0 ? -1 : 1) * pow(abs(c), 2 / n),
                           y: crownCY + crownRY * (s < 0 ? -1 : 1) * pow(abs(s), 2 / n))
        }))
        ctx.fillPath()
    }
    let crown = crownShape * regionAbove(base)
    let band = crown * regionBelow { base($0) - 19 }
    let crownPillow = crown.blurred(6), brimPillow = brim.blurred(4), bandPillow = band.blurred(2)
    let brimEdge = brim * brim.blurred(2).inverted
    let stitches = rasterize { ctx in
        ctx.setLineWidth(1.1)
        for k in 1...5 { ctx.addLines(between: brimRing(9 * Double(k), 2.2 * Double(k))) }
        ctx.strokePath()
    } * brim
    var seamPoints: [[CGPoint]] = []
    for phi in [-0.75, 0.0, 0.75] {
        seamPoints.append(meridian(cx: cx, cy: crownCY + 8, rx: crownRX - 4, ry: crownRY + 8, phi: phi) { base($0) - 19 })
    }
    let seams = rasterize { ctx in ctx.setLineWidth(2); for s in seamPoints { ctx.addLines(between: s) }; ctx.strokePath() }
    let eyelets = rasterize { ctx in
        ctx.setLineWidth(2)
        for dx in [-58.0, 58.0] { ctx.strokeEllipse(in: CGRect(x: cx + dx - 4, y: 236, width: 8, height: 7)) }
    }

    var layer = Layer()
    forEach(brim) { x, y, a in
        let u = (Double(x) - cx) / brimRX
        // Back half shows its top (facing up), the front half droops towards the viewer.
        let v = max(-1, min(1, (Double(y) - brimCY - sag(Double(x))) / brimRY))
        let t = (v + 1) / 2
        var n = V3(0.6 * u, -0.85 + 0.5 * t, 0.42 + 0.45 * t).normalized
        n = bend(n, brimPillow.normal(x: x, y: y, strength: 8))
        var albedo = scale(main, 1 - 0.22 * stitches[x, y])
        // The rolled edge: darker underneath at the front.
        albedo = scale(albedo, 1 - (0.25 + 0.3 * t) * brimEdge[x, y])
        layer.paint(x: x, y: y, colour: shade(albedo, n, fabric, x: x, y: y), alpha: a)
    }
    forEach(crown) { x, y, a in
        var n = domeNormal(x, y, cx: cx, cy: crownCY + 25, rx: crownRX + 6, ry: crownRY + 25, rz: 105)
        n = bend(n, crownPillow.normal(x: x, y: y, strength: 9))
        n = bend(n, bandPillow.normal(x: x, y: y, strength: 4))
        var albedo = mix(main, accent, band[x, y])
        albedo = scale(albedo, (1 - 0.3 * seams[x, y] * (1 - band[x, y])) * (1 - 0.6 * eyelets[x, y]))
        // Contact shadow where the crown meets the brim.
        let nearBase = smoothstep(base(Double(x)) - 7, base(Double(x)), Double(y))
        albedo = scale(albedo, 1 - 0.3 * nearBase)
        layer.paint(x: x, y: y, colour: shade(albedo, n, fabric, x: x, y: y), alpha: a)
    }

    let all = brim.union(crown)
    let shadow = combinedShadow([(all.shifted(dx: 1, dy: 3).blurred(3), 0.45), (brim.shifted(dx: 5, dy: 14).blurred(10), 0.6)])
    let erase = regionAbove { abs($0 - cx) < crownRX ? base($0) - 4 : brimCY + sag($0) + 8 }.blurred(1)
    return Gear(layer: layer, erase: erase, shadow: shadow)
}

// MARK: Headband

/// Terry sweatband across the forehead, wrapping round the head (clipped to the figure), with two accent stripes.
func headbandGear(main: RGB, accent: RGB, figure: Mask) -> Gear {
    let cx = Face.midX, halfWidth = 150.0, height = 28.0
    func top(_ x: Double) -> Double { let u = (x - cx) / 131; return 267 + 10 * u * u }
    let outline = sample(cx - halfWidth, cx + halfWidth) { CGPoint(x: $0, y: top($0)) }
        + sample(cx + halfWidth, cx - halfWidth) { CGPoint(x: $0, y: top($0) + height) }
    // Clip to the head's silhouette (dilated a touch so small dents in the hair don't notch the band).
    var head = figure.blurred(2)
    for i in head.v.indices { head.v[i] = clamp01(head.v[i] * 1.8) }
    let band = rasterize { $0.addPath(polygon(outline)); $0.fillPath() } * head
    let stripes = rasterize { ctx in
        ctx.setLineWidth(2.6)
        for offset in [5.5, height - 5.5] { ctx.addLines(between: sample(cx - halfWidth, cx + halfWidth) { CGPoint(x: $0, y: top($0) + offset) }) }
        ctx.strokePath()
    }
    let pillow = band.blurred(4)

    var layer = Layer()
    forEach(band) { x, y, a in
        let u = max(-0.97, min(0.97, (Double(x) - cx) / 142))
        let n = bend(V3(u, 0, (1 - u * u).squareRoot()), pillow.normal(x: x, y: y, strength: 9))
        let albedo = mix(main, accent, stripes[x, y])
        layer.paint(x: x, y: y, colour: shade(albedo, n, terry, x: x, y: y), alpha: a)
    }
    let shadow = combinedShadow([(band.shifted(dx: 2, dy: 5).blurred(3), 0.45)])
    return Gear(layer: layer, erase: Mask(), shadow: shadow)
}

// MARK: Applying a look

func gearColour(_ choice: GearColour, kit: Kit) -> RGB {
    let shirt = kit.shirt ?? rgb(0x2A5BD7), trim = kit.trim ?? rgb(0xF2C230)
    switch choice {
    case .shirt: return (shirt.0, shirt.1, shirt.2)
    case .trim: return (trim.0, trim.1, trim.2)
    case .hex(let hex): let c = rgb(hex); return (c.0, c.1, c.2)
    }
}

func applyLook(_ bmp: inout Bitmap, base: Bitmap, masks: RenderMasks, look: Look, kit: Kit) {
    applySkin(&bmp, base: base, masks: masks, tone: look.skin)
    applyHairColour(&bmp, base: base, masks: masks, colour: look.hair)
    applyFacialHair(&bmp, base: base, masks: masks, look: look)
    switch look.headwear {
    case .bare, .headband:
        if look.hairStyle == .short { squashHair(&bmp, masks: masks) }
    case .cap, .helmet, .sunHat:
        break
    }
    decontaminateEdges(&bmp)
    var figure = Mask()
    forEach(Mask(1)) { x, y, _ in figure[x, y] = bmp[x, y].a }
    if let gear = makeGear(look, kit: kit, figure: figure) {
        eraseHair(&bmp, masks: masks, under: gear.erase)
        darken(&bmp, by: gear.shadow)
        composite(&bmp, gear.layer)
    }
}

/// The cut-out's soft edge still carries the render's cyan background; give edge pixels their opaque neighbours' colour.
func decontaminateEdges(_ bmp: inout Bitmap) {
    let source = bmp
    for y in 4..<(bmp.height - 4) {
        for x in 4..<(bmp.width - 4) {
            let p = source[x, y]
            guard p.a > 0.003, p.a < 0.97 else { continue }
            var sum: RGB = (0, 0, 0), weight = 0.0
            for dy in -4...4 {
                for dx in -4...4 {
                    let q = source[x + dx, y + dy]
                    guard q.a >= 0.97 else { continue }
                    let w = 1 / Double(1 + dx * dx + dy * dy)
                    sum = (sum.r + q.r * w, sum.g + q.g * w, sum.b + q.b * w)
                    weight += w
                }
            }
            guard weight > 0 else { continue }
            let m = mix((p.r, p.g, p.b), scale(sum, 1 / weight), 0.85)
            bmp[x, y] = (m.r, m.g, m.b, p.a)
        }
    }
}

/// Clears hair (and the background fringe) where the gear covers the head; skin under it is hidden by the gear anyway.
func eraseHair(_ bmp: inout Bitmap, masks: RenderMasks, under erase: Mask) {
    for y in Region.y0..<(Region.y0 + Region.h) {
        for x in Region.x0..<(Region.x0 + Region.w) {
            let e = erase[x, y]
            guard e > 0.001 else { continue }
            var p = bmp[x, y]
            // Never the face: skin, brows and eyes stay.
            let i = y * bmp.width + x
            let dx = (Double(x) - Face.midX) / 138, dy = (Double(y) - 400) / 140
            let inFace = dx * dx + dy * dy < 1 && y > 262
            let keep = Face.eyeBoxes.contains { inBox(x, y, $0) } ? 1 : inFace ? max(masks.skin[i], masks.brows[i]) : 0
            p.a *= 1 - e * (1 - keep)
            bmp[x, y] = p
        }
    }
}

/// Multiplies a soft shadow (0...1 strength) into the figure.
func darken(_ bmp: inout Bitmap, by shadow: Mask) {
    for y in Region.y0..<(Region.y0 + Region.h) {
        for x in Region.x0..<(Region.x0 + Region.w) {
            let s = shadow[x, y]
            guard s > 0.001 else { continue }
            var p = bmp[x, y]
            // Slightly warm, never pitch black.
            p.r *= 1 - s * 0.92; p.g *= 1 - s; p.b *= 1 - s * 0.95
            bmp[x, y] = p
        }
    }
}

/// Straight-alpha RGBA layer over `Region`.
struct Layer {
    var r = [Double](repeating: 0, count: Region.w * Region.h)
    var g = [Double](repeating: 0, count: Region.w * Region.h)
    var b = [Double](repeating: 0, count: Region.w * Region.h)
    var a = [Double](repeating: 0, count: Region.w * Region.h)

    /// Paints `colour` with coverage `alpha` over what's there.
    mutating func paint(x: Int, y: Int, colour: RGB, alpha: Double) {
        let lx = x - Region.x0, ly = y - Region.y0
        guard alpha > 0, lx >= 0, ly >= 0, lx < Region.w, ly < Region.h else { return }
        let i = ly * Region.w + lx
        let outA = alpha + a[i] * (1 - alpha)
        guard outA > 0 else { return }
        r[i] = (colour.r * alpha + r[i] * a[i] * (1 - alpha)) / outA
        g[i] = (colour.g * alpha + g[i] * a[i] * (1 - alpha)) / outA
        b[i] = (colour.b * alpha + b[i] * a[i] * (1 - alpha)) / outA
        a[i] = outA
    }

    var coverage: Mask { var m = Mask(); m.v = a; return m }
}

func composite(_ bmp: inout Bitmap, _ layer: Layer) {
    for ly in 0..<Region.h {
        for lx in 0..<Region.w {
            let i = ly * Region.w + lx
            let la = layer.a[i]
            guard la > 0.001 else { continue }
            let x = lx + Region.x0, y = ly + Region.y0
            let p = bmp[x, y]
            let outA = la + p.a * (1 - la)
            let f = (1 - la) * p.a
            bmp[x, y] = ((clamp01(layer.r[i]) * la + p.r * f) / outA, (clamp01(layer.g[i]) * la + p.g * f) / outA,
                         (clamp01(layer.b[i]) * la + p.b * f) / outA, outA)
        }
    }
}

// MARK: Contact sheet

/// Debug: all head badges (big, as the app's AvatarBadge, plus at 56 and 46 pt) and full bodies → /tmp/avatar-sheet.png.
func sheet() {
    let assets = avatarsFolder()
    let columns = 5, cellW = 300, cellH = 330, bodyH = 420
    let rows = (teamKits.count + columns - 1) / columns
    let bodyRowW = 10, bodyCellW = 150
    let width = columns * cellW, height = rows * cellH + 2 * (bodyH + 20) + 20
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(red: 0.95, green: 0.95, blue: 0.96, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    func badge(_ image: CGImage, kit: Kit, center: CGPoint, size: Double) {
        let shirt = gearColour(.shirt, kit: kit), trim = gearColour(.trim, kit: kit)
        let rect = CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size)
        ctx.saveGState()
        ctx.addEllipse(in: rect)
        ctx.clip()
        ctx.setFillColor(.white)
        ctx.fill(rect)
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [
            CGColor(red: shirt.r, green: shirt.g, blue: shirt.b, alpha: 0.18), CGColor(red: trim.r, green: trim.g, blue: trim.b, alpha: 0.22),
        ] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(gradient, start: CGPoint(x: rect.midX, y: rect.maxY), end: CGPoint(x: rect.midX, y: rect.minY), options: [])
        ctx.interpolationQuality = .high
        ctx.draw(image, in: rect)
        ctx.restoreGState()
        ctx.setStrokeColor(CGColor(red: shirt.r, green: shirt.g, blue: shirt.b, alpha: 1))
        ctx.setLineWidth(max(2, size / 22))
        ctx.strokeEllipse(in: rect)
    }
    for (index, kit) in teamKits.enumerated() {
        let url = assets.appendingPathComponent("AvatarHead-\(kit.code).imageset/AvatarHead-\(kit.code).png")
        guard FileManager.default.fileExists(atPath: url.path) else { continue }
        let image = loadCGImage(url)
        let col = index % columns, row = index / columns
        let originY = Double(height - (row + 1) * cellH)
        let x = Double(col * cellW)
        badge(image, kit: kit, center: CGPoint(x: x + 120, y: originY + Double(cellH) - 125), size: 220)
        badge(image, kit: kit, center: CGPoint(x: x + 262, y: originY + Double(cellH) - 60), size: 56)
        badge(image, kit: kit, center: CGPoint(x: x + 262, y: originY + Double(cellH) - 125), size: 46)
        let look = teamLooks[kit.code]
        let label = "\(kit.code)  \(look.map { "\($0.headwear)" } ?? "")"
        NSAttributedString(string: label, attributes: [.font: NSFont.systemFont(ofSize: 20, weight: .bold)])
            .draw(at: CGPoint(x: x + 20, y: originY + 6))
    }
    for (index, kit) in teamKits.enumerated() {
        let url = assets.appendingPathComponent("Avatar-\(kit.code).imageset/Avatar-\(kit.code).png")
        guard FileManager.default.fileExists(atPath: url.path) else { continue }
        let image = loadCGImage(url)
        let col = index % bodyRowW, row = index / bodyRowW
        let h = Double(bodyH), w = h * Double(image.width) / Double(image.height)
        let y = Double(height - rows * cellH - (row + 1) * (bodyH + 20))
        ctx.draw(image, in: CGRect(x: Double(col * bodyCellW) + (Double(bodyCellW) - w) / 2, y: y, width: w, height: h))
    }
    writePNG(ctx.makeImage()!, to: URL(fileURLWithPath: "/tmp/avatar-sheet.png"))
    print("/tmp/avatar-sheet.png")
}

/// Debug: Vision face landmarks on the render.
func landmarks() {
    let image = loadCGImage(sourceURL)
    let request = VNDetectFaceLandmarksRequest()
    try! VNImageRequestHandler(cgImage: image).perform([request])
    let size = CGSize(width: image.width, height: image.height)
    for face in request.results ?? [] {
        guard let lm = face.landmarks else { continue }
        let regions: [(String, VNFaceLandmarkRegion2D?)] = [("faceContour", lm.faceContour), ("leftEye", lm.leftEye), ("rightEye", lm.rightEye),
                                                            ("leftEyebrow", lm.leftEyebrow), ("rightEyebrow", lm.rightEyebrow), ("nose", lm.nose),
                                                            ("outerLips", lm.outerLips), ("innerLips", lm.innerLips)]
        for (name, region) in regions {
            guard let region else { continue }
            let points = region.pointsInImage(imageSize: size).map { "(\(Int($0.x)), \(Int(size.height - $0.y)))" }
            print(name, points.joined(separator: " "))
        }
    }
}

func export(_ image: CGImage, maxHeight: Int, to folder: URL, name: String) {
    let scale = Double(maxHeight) / Double(image.height)
    let w = Int((Double(image.width) * scale).rounded()), h = maxHeight
    let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    writePNG(context.makeImage()!, to: folder.appendingPathComponent("\(name).png"))
    let contents = #"{"images":[{"filename":"\#(name).png","idiom":"universal"}],"info":{"author":"xcode","version":1}}"#
    try! contents.write(to: folder.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
}

// MARK: - Main

let args = CommandLine.arguments.dropFirst()
switch args.first {
case "cutout": cutout()
case "crop":
    let v = args.dropFirst().prefix(4).compactMap { Int($0) }
    crop(v[0], v[1], v[2], v[3], args.dropFirst(5).first ?? "/tmp/crop.png")
case "kits": kits(only: Set(args.dropFirst()))
case "sheet": sheet()
case "masks": debugMasks()
case "landmarks": landmarks()
default: print("usage: make_avatars.swift cutout | kits | sheet | masks | landmarks | crop x y w h out.png")
}
