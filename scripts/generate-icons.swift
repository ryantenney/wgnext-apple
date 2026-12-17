// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

// Regenerates every bundled variant of the logo from one 1024x1024 image:
// the iOS and macOS app icons, the iOS document icons and the macOS menu bar images.
//
//     swift scripts/generate-icons.swift [path/to/art.png]
//
// The default art is Artwork/python-teal.png. App and document icons work with any square,
// opaque art on a flat background. The menu bar glyph is traced from this particular picture:
// with new art, revise `eyes` and the colour maths in `menuBarGlyph`.

import AppKit

let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let artURL = CommandLine.arguments.count > 1 ? URL(fileURLWithPath: CommandLine.arguments[1]) : repo.appendingPathComponent("Artwork/python-teal.png")
let appSources = repo.appendingPathComponent("Sources/WireGuardApp")
let iosIcons = appSources.appendingPathComponent("UI/iOS/Assets.xcassets/AppIcon.appiconset")
let macAssets = appSources.appendingPathComponent("UI/macOS/Assets.xcassets")
let macIcons = macAssets.appendingPathComponent("AppIcon.appiconset")
let documentIcons = appSources.appendingPathComponent("Resources/DocumentIcons")

// MARK: - Drawing helpers

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

func loadImage(_ url: URL) -> CGImage {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        fail("cannot read \(url.path)")
    }
    return image
}

func makeContext(_ width: Int, _ height: Int, alpha: Bool) -> CGContext {
    let info: CGImageAlphaInfo = alpha ? .premultipliedLast : .noneSkipLast
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: sRGB, bitmapInfo: info.rawValue)!
    context.interpolationQuality = .high
    return context
}

func save(_ context: CGContext, to url: URL) {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { fail("cannot write \(url.path)") }
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    guard CGImageDestinationFinalize(destination) else { fail("cannot write \(url.path)") }
}

/// The largest centred rectangle with the image's aspect ratio.
func aspectFit(_ image: CGImage, width: Double, height: Double, inset: Double = 0) -> CGRect {
    let scale = min((width - 2 * inset) / Double(image.width), (height - 2 * inset) / Double(image.height))
    let size = CGSize(width: Double(image.width) * scale, height: Double(image.height) * scale)
    return CGRect(x: (width - size.width) / 2, y: (height - size.height) / 2, width: size.width, height: size.height)
}

/// The file names and pixel sizes an asset catalog's app icon asks for.
func iconSlots(in directory: URL) -> [(url: URL, pixels: Int)] {
    struct Contents: Decodable {
        struct Slot: Decodable { let size: String; let scale: String; let filename: String? }

        let images: [Slot]
    }
    guard let data = try? Data(contentsOf: directory.appendingPathComponent("Contents.json")),
          let contents = try? JSONDecoder().decode(Contents.self, from: data) else { fail("cannot read Contents.json in \(directory.path)") }
    return contents.images.compactMap { slot in
        guard let filename = slot.filename, let points = Double(slot.size.split(separator: "x")[0]), let scale = Double(slot.scale.dropLast()) else { return nil }
        return (directory.appendingPathComponent(filename), Int((points * scale).rounded()))
    }
}

// MARK: - Source art

let art = loadImage(artURL)

guard art.width == 1024, art.height == 1024 else { fail("the art must be 1024x1024 pixels") }

/// Average colour of the strip along the top edge, used wherever the art does not reach.
let background: CGColor = {
    let pixel = makeContext(1, 1, alpha: false)
    pixel.draw(art.cropping(to: CGRect(x: 0, y: 0, width: 1024, height: 60))!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    let bytes = pixel.data!.assumingMemoryBound(to: UInt8.self)
    return CGColor(colorSpace: sRGB, components: [Double(bytes[0]) / 255, Double(bytes[1]) / 255, Double(bytes[2]) / 255, 1])!
}()

// MARK: - App and document icons

/// iOS applies its own mask, and rejects icons with an alpha channel.
func writeOpaqueIcon(to url: URL, width: Int, height: Int) {
    let context = makeContext(width, height, alpha: false)
    context.setFillColor(background)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.draw(art, in: aspectFit(art, width: Double(width), height: Double(height)))
    save(context, to: url)
}

/// macOS does not mask icons: an 824/1024 rounded square with clear margins and a soft shadow.
func writeMacIcon(to url: URL, pixels: Int) {
    let unit = Double(pixels) / 1024
    let context = makeContext(pixels, pixels, alpha: true)
    let body = CGRect(x: 100 * unit, y: 100 * unit, width: 824 * unit, height: 824 * unit)
    let outline = CGPath(roundedRect: body, cornerWidth: 185 * unit, cornerHeight: 185 * unit, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10 * unit), blur: 20 * unit, color: CGColor(gray: 0, alpha: 0.3))
    context.setFillColor(background)
    context.addPath(outline)
    context.fillPath()
    context.restoreGState()
    context.addPath(outline)
    context.clip()
    context.draw(art, in: body)
    save(context, to: url)
}

// MARK: - Menu bar images

struct Eye {
    let x, y: Double
    /// Middle and outer edge of the dark ring around the eye.
    let ringRadius, outerRadius: Double
    /// Drawn larger than in the art so that it survives at 22 px.
    let pupilX, pupilY, pupilRadius: Double
}

let eyes = [
    Eye(x: 505, y: 414, ringRadius: 142, outerRadius: 162, pupilX: 600, pupilY: 420, pupilRadius: 46),
    Eye(x: 745, y: 368, ringRadius: 110, outerRadius: 130, pupilX: 695, pupilY: 400, pupilRadius: 40)
]

/// A filled head with hollow eyes and solid pupils. Menu bar images are templates, so only alpha counts.
///
/// The art has three tones, which the red and green channels tell apart: white or pink fill
/// (red near 255), navy outline (green near 35) and teal background (red near 0, green near 100).
func menuBarGlyph() -> CGImage {
    let width = art.width, height = art.height
    let input = makeContext(width, height, alpha: false)
    input.draw(art, in: CGRect(x: 0, y: 0, width: width, height: height))
    let source = input.data!.assumingMemoryBound(to: UInt8.self)
    let backgroundGreen = Double(source[(20 * width + 20) * 4 + 1])

    let output = makeContext(width, height, alpha: true)
    let target = output.data!.assumingMemoryBound(to: UInt8.self)
    var minX = width, maxX = 0, minY = height, maxY = 0

    for y in 0..<height {
        for x in 0..<width {
            let index = (y * width + x) * 4
            let fill = max(0, min(1, (Double(source[index]) - 30) / 210))
            let green = Double(source[index + 1])
            var line = max(0, min(1 - fill, (255 * fill + backgroundGreen * (1 - fill) - green) / (backgroundGreen - 35) * 1.15 - 0.15))
            if line < 0.12 { line = 0 } // background texture

            var coverage = fill
            for eye in eyes {
                let distance = hypot(Double(x) - eye.x, Double(y) - eye.y)
                if distance < eye.ringRadius {
                    let pupil = eye.pupilRadius + 0.5 - hypot(Double(x) - eye.pupilX, Double(y) - eye.pupilY)
                    coverage = max(line, min(1, max(0, pupil)))
                    break
                } else if distance < eye.outerRadius {
                    coverage = min(1, fill + line)
                }
            }

            target[index] = 0
            target[index + 1] = 0
            target[index + 2] = 0
            target[index + 3] = UInt8(coverage * 255)
            if coverage > 0.5 {
                minX = min(minX, x)
                maxX = max(maxX, x)
                minY = min(minY, y)
                maxY = max(maxY, y)
            }
        }
    }
    guard minX <= maxX, minY <= maxY else { fail("the menu bar glyph came out empty") }
    return output.makeImage()!.cropping(to: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1))!
}

/// Writes the 1x, 2x and 3x images of one 22 pt image set. `largeDot` adds the three "connecting" dots.
func writeMenuBarImages(named name: String, glyph: CGImage, alpha: Double, largeDot: Int? = nil) {
    for scale in 1...3 {
        let unit = Double(scale), pixels = 22 * scale
        let context = makeContext(pixels, pixels, alpha: true)
        context.setAlpha(alpha)
        context.draw(glyph, in: aspectFit(glyph, width: Double(pixels), height: Double(pixels), inset: 0.5 * unit))
        context.setAlpha(1)
        if let largeDot = largeDot {
            context.setFillColor(gray: 0, alpha: 1)
            for dot in 0..<3 {
                let radius = (dot == largeDot ? 2.4 : 1.6) * unit, x = (4.9 + 6.1 * Double(dot)) * unit
                context.fillEllipse(in: CGRect(x: x - radius, y: 11 * unit - radius, width: 2 * radius, height: 2 * radius))
            }
        }
        save(context, to: macAssets.appendingPathComponent("\(name).imageset/\(name)@\(scale)x.png"))
    }
}

// MARK: - Output

for slot in iconSlots(in: iosIcons) { writeOpaqueIcon(to: slot.url, width: slot.pixels, height: slot.pixels) }
for slot in iconSlots(in: macIcons) { writeMacIcon(to: slot.url, pixels: slot.pixels) }
for (width, height) in [(22, 29), (44, 58), (64, 64), (320, 320)] { // named in the iOS Info.plist
    writeOpaqueIcon(to: documentIcons.appendingPathComponent("wireguard_doc_logo_\(width)x\(height).png"), width: width, height: height)
}

let glyph = menuBarGlyph()

writeMenuBarImages(named: "StatusBarIcon", glyph: glyph, alpha: 1)
writeMenuBarImages(named: "StatusBarIconDimmed", glyph: glyph, alpha: 0.5)
for dot in 0..<3 { writeMenuBarImages(named: "StatusBarIconDot\(dot + 1)", glyph: glyph, alpha: 0.3, largeDot: dot) }
print("Regenerated the app, document and menu bar icons from \(artURL.lastPathComponent)")
