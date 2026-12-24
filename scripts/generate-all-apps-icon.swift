// Draws the two layers of the icon All Apps has in the Dock, into
// EasyDockAllApps/AppIcon.icon/Assets. The icon is one of EasyDock's: the
// same tile and colours (icon.json beside the layers is a copy of the
// app's), with other shapes. Behind, see-through, a screen; in front,
// solid, the grid of apps on it.
//
// A layer is white on nothing, 1024 pixels square. The tile is not in it:
// macOS cuts the tile's shape itself, so what is drawn for a tile from 100
// to 924 on a 1024 canvas is stretched to fill the whole picture.
//
// Run once (or whenever the look changes):
//   swift scripts/generate-all-apps-icon.swift
import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments.first!).deletingLastPathComponent().deletingLastPathComponent()
let assets = root.appendingPathComponent("EasyDockAllApps/AppIcon.icon/Assets")
try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)

func bar(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerWidth: radius, cornerHeight: radius, transform: nil)
}

/// The layer behind: a screen.
func drawBack(_ c: CGContext) {
    c.addPath(bar(212, 250, 600, 524, 84))
    c.fillPath()
}

/// The layer in front: three rows of three apps.
func drawFront(_ c: CGContext) {
    let cell: CGFloat = 128, gap: CGFloat = 24, start: CGFloat = 296
    for row in 0..<3 {
        for column in 0..<3 {
            c.addPath(bar(start + CGFloat(column) * (cell + gap), start + CGFloat(row) * (cell + gap), cell, cell, 36))
        }
    }
    c.fillPath()
}

func write(_ name: String, _ draw: (CGContext) -> Void) throws {
    let size = 1024
    let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // y points down, and the tile's square fills the picture.
    c.translateBy(x: 0, y: CGFloat(size))
    c.scaleBy(x: 1, y: -1)
    c.scaleBy(x: 1024 / 824, y: 1024 / 824)
    c.translateBy(x: -100, y: -100)
    c.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
    draw(c)
    let rep = NSBitmapImageRep(cgImage: c.makeImage()!)
    try rep.representation(using: .png, properties: [:])!.write(to: assets.appendingPathComponent(name))
}

try write("back.png", drawBack)
try write("front.png", drawFront)
print("Wrote back.png and front.png to \(assets.path)")
