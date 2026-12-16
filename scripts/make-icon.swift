// Renders Resources/AppIcon.icns: "F2" in Obel Mono on a white macOS icon tile.
// Usage: swift scripts/make-icon.swift   (run from the repo root)
import AppKit
import CoreText

let fontURL = URL(fileURLWithPath: "Resources/Fonts/ObelMono.ttf")
CTFontManagerRegisterFontsForURL(fontURL as CFURL, .process, nil)

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    // Apple's macOS grid: 824/1024 tile, ~185/1024 corner radius, slight drop shadow.
    let inset = s * 100 / 1024, side = s * 824 / 1024
    let tile = CGRect(x: inset, y: inset + s * 6 / 1024, width: side, height: side)
    let path = CGPath(roundedRect: tile, cornerWidth: s * 185 / 1024, cornerHeight: s * 185 / 1024, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 8 / 1024), blur: s * 20 / 1024, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    ctx.addPath(path); ctx.setFillColor(NSColor.white.cgColor); ctx.fillPath()
    ctx.restoreGState()

    // Obel Mono is a variable font; ask for weight 600 through the 'wght' axis.
    let base = CTFontCreateWithName("Obel Mono" as CFString, s * 420 / 1024, nil)
    let wght = 0x77676874 as NSNumber
    let font = CTFontCreateCopyWithAttributes(base, s * 420 / 1024, nil,
        CTFontDescriptorCreateWithAttributes([kCTFontVariationAttribute: [wght: 600]] as CFDictionary))
    if px == 1024 { print("font:", CTFontCopyFullName(font)) }
    let text = NSAttributedString(string: "F2", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): NSColor(srgbRed: 0.043, green: 0.043, blue: 0.039, alpha: 1).cgColor])
    let line = CTLineCreateWithAttributedString(text)
    let g = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
    ctx.textPosition = CGPoint(x: tile.midX - g.width / 2 - g.minX, y: tile.midY - g.height / 2 - g.minY)
    CTLineDraw(line, ctx)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let set = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try render(base).write(to: set.appendingPathComponent("icon_\(base)x\(base).png"))
    try render(base * 2).write(to: set.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
try render(1024).write(to: URL(fileURLWithPath: "Resources/AppIcon-1024.png"))
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"]
try p.run(); p.waitUntilExit()
print(p.terminationStatus == 0 ? "Resources/AppIcon.icns written" : "iconutil failed")
