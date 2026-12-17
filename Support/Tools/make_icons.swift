import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Run from the repository root:  swift Support/Tools/make_icons.swift Slotwise/Assets.xcassets
//
// Draws the Slotwise app icon: the day as a ring of time blocks, with one block in the
// accent colour, the slot the app picked. Output is 1024x1024 sRGB with no alpha channel.

struct RGB { let r, g, b: CGFloat }
func hex(_ s: String) -> RGB {
    let v = UInt32(s, radix: 16)!
    return RGB(r: CGFloat((v >> 16) & 0xFF) / 255, g: CGFloat((v >> 8) & 0xFF) / 255, b: CGFloat(v & 0xFF) / 255)
}

struct Variant {
    let name: String
    let top: RGB, bottom: RGB
    let track: RGB      // the other blocks of the day
    let accent: RGB     // the chosen slot
}

let variants: [Variant] = [
    Variant(name: "AppIcon", top: hex("FBF8F2"), bottom: hex("EFE6DA"), track: hex("D8CDBF"), accent: hex("4E9A77")),
    Variant(name: "EspressoDark", top: hex("262220"), bottom: hex("151311"), track: hex("4B443E"), accent: hex("7FC49D")),
    Variant(name: "DustyLilac", top: hex("9D90D8"), bottom: hex("7466B8"), track: hex("B4A9E3"), accent: hex("FFFFFF")),
    Variant(name: "SageMint", top: hex("6FB592"), bottom: hex("3F8A68"), track: hex("93C9AD"), accent: hex("FFFFFF")),
    Variant(name: "SkyCerulean", top: hex("5FA2E0"), bottom: hex("2F6BBF"), track: hex("8DBDEA"), accent: hex("FFFFFF")),
]

let size = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func cg(_ c: RGB) -> CGColor { CGColor(colorSpace: space, components: [c.r, c.g, c.b, 1])! }

func render(_ v: Variant, to url: URL) {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let gradient = CGGradient(colorsSpace: space, colors: [cg(v.top), cg(v.bottom)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size), end: CGPoint(x: 0, y: 0), options: [])

    let center = CGPoint(x: 512, y: 512)
    let radius: CGFloat = 250
    ctx.setLineWidth(104)
    ctx.setLineCap(.round)

    // Clock degrees, clockwise from 12 o'clock.
    func arc(_ from: CGFloat, _ to: CGFloat, _ color: RGB, radius r: CGFloat = radius) {
        ctx.setStrokeColor(cg(color))
        ctx.addArc(center: center, radius: r,
                   startAngle: (90 - from) * .pi / 180, endAngle: (90 - to) * .pi / 180, clockwise: true)
        ctx.strokePath()
    }
    arc(118, 188, v.track)
    arc(222, 262, v.track)
    arc(296, 336, v.track)
    arc(10, 84, v.accent)

    let image = ctx.makeImage()!
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { fatalError("could not write \(url.path)") }
}

let outDir = URL(fileURLWithPath: CommandLine.arguments[1])
for v in variants {
    let dir = outDir.appendingPathComponent("\(v.name).appiconset")
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    render(v, to: dir.appendingPathComponent("Icon-1024.png"))
    print("wrote \(v.name)")
}
