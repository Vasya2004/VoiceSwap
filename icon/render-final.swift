// Renders the Molvy app icon and menu bar icon.
// The mark: a lit-glass tech-orange capsule holding a "voice → text" sign
// (a short wave turning into dots).
//
// Usage (from the repository root): swift icon/render-final.swift
// Writes icon/Molvy-1024.png, icon/Molvy.icns and swift/Resources/molvy-menubar{,@2x}.png.
import AppKit
import CoreGraphics
import CoreImage

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
guard FileManager.default.fileExists(atPath: root.appendingPathComponent("swift/Package.swift").path) else {
    fatalError("Run from the repository root.")
}
let space = CGColorSpace(name: CGColorSpace.displayP3)!

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [
        CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255,
        CGFloat(hex & 0xFF) / 255, a])!
}
func gradient(_ stops: [(UInt32, CGFloat, CGFloat)]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: stops.map { rgb($0.0, $0.1) } as CFArray,
               locations: stops.map { $0.2 })!
}
func capsule(_ r: CGRect) -> CGPath {
    let radius = min(r.width, r.height) / 2
    return CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
}
func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> CGPath {
    CGPath(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r), transform: nil)
}

// MARK: - Style

/// Visual style of the icon. Pick with MOLVY_ICON_STYLE; `--preview <file>` renders one 1024 PNG only.
struct Style {
    var darkTile: Bool
    var core: UInt32      // hottest point of the capsule
    var mid: UInt32       // main colour
    var edge: UInt32      // capsule edge
    var glow: UInt32      // shadow / halo colour
    var glowAlpha: CGFloat
    var tileTop: UInt32 = 0xFFFFFF
    var tileBottom: UInt32 = 0xEDF0F4
    var glowBlur: CGFloat = 40
    /// Glass capsule: no halo, slightly feathered edge, soft inner rim light and shade.
    var glass = false
    /// Lit glass (Aqua-like): diagonal gradient from `mid` (top-left) to the lighter `core` (bottom-right),
    /// a thin bright rim, no dark edge. Needs `glass`.
    var lit = false
}

let styles: [String: Style] = [
    "coral": Style(darkTile: false, core: 0xFFC9B5, mid: 0xFF6A45, edge: 0xFF6A45, glow: 0xF0552A, glowAlpha: 0.35),
    "tech-light": Style(darkTile: false, core: 0xFFB066, mid: 0xFF5A00, edge: 0xC23A00, glow: 0xE85002, glowAlpha: 0.45),
    "tech-light-soft": Style(darkTile: false, core: 0xFFB066, mid: 0xFF5A00, edge: 0xC23A00, glow: 0xE85002, glowAlpha: 0.18, glowBlur: 22),
    "tech-light-flat": Style(darkTile: false, core: 0xFFB066, mid: 0xFF5A00, edge: 0xC23A00, glow: 0x000000, glowAlpha: 0.0),
    "tech-glass": Style(darkTile: false, core: 0xFFB066, mid: 0xFF5A00, edge: 0xC23A00, glow: 0x000000, glowAlpha: 0, glass: true),
    "lit": Style(darkTile: false, core: 0xFFA46B, mid: 0xFF5A00, edge: 0xFF5A00, glow: 0, glowAlpha: 0, glass: true, lit: true),
    "lit-deep": Style(darkTile: false, core: 0xFF8A45, mid: 0xEE4A00, edge: 0xEE4A00, glow: 0, glowAlpha: 0, glass: true, lit: true),
    "lit-soft": Style(darkTile: false, core: 0xFFC3A0, mid: 0xFF6414, edge: 0xFF6414, glow: 0, glowAlpha: 0, glass: true, lit: true),
    "tech-dark": Style(darkTile: true, core: 0xFFB066, mid: 0xFF5A00, edge: 0x8A2A0A, glow: 0xFF5A00, glowAlpha: 0.7),
    "silk": Style(darkTile: false, core: 0xFFE2D2, mid: 0xF15A3A, edge: 0xA6301F, glow: 0xF15A3A, glowAlpha: 0.4,
                  tileTop: 0xFFFDFB, tileBottom: 0xF3EEEA),
    "burgundy": Style(darkTile: false, core: 0xFF9B77, mid: 0xF15A3A, edge: 0x6D261F, glow: 0x6D261F, glowAlpha: 0.35,
                      tileTop: 0xFFFDFB, tileBottom: 0xF3EEEA),
    "glow-white": Style(darkTile: false, core: 0xFFD2B8, mid: 0xFF5A1F, edge: 0xE03A10, glow: 0xFF5A1F, glowAlpha: 0.6,
                        tileTop: 0xFFFFFF, tileBottom: 0xF5F2F0, glowBlur: 90),
    "ember-dark": Style(darkTile: true, core: 0xFFD2A0, mid: 0xE85002, edge: 0x661F1A, glow: 0xE85002, glowAlpha: 0.85),
]
let styleName = ProcessInfo.processInfo.environment["MOLVY_ICON_STYLE"] ?? "lit"
let style = styles[styleName]!

// MARK: - Sign: three bars then three dots, centred on `center`.

func voiceSign(center: CGPoint, unit k: CGFloat) -> CGPath {
    let heights: [CGFloat] = [60, 120, 80].map { $0 * k }
    let barW = 22 * k, gap = 18 * k, dotR = 11 * k, dotGap = 12 * k
    let total = CGFloat(heights.count) * (barW + gap) + 3 * 2 * dotR + 2 * dotGap
    var x = center.x - total / 2
    let p = CGMutablePath()
    for h in heights {
        p.addPath(capsule(CGRect(x: x, y: center.y - h / 2, width: barW, height: h))); x += barW + gap
    }
    for _ in 0..<3 { p.addPath(circle(x + dotR, center.y, dotR)); x += 2 * dotR + dotGap }
    return p
}

// MARK: - App icon (1024 canvas, macOS 824pt tile grid)

let tilePath = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
                      cornerWidth: 185, cornerHeight: 185, transform: nil)
let pillRect = CGRect(x: 232, y: 397, width: 560, height: 230)

func drawAppIcon(_ c: CGContext) {
    if style.darkTile {
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: rgb(0x000000, 0.35))
        c.addPath(tilePath); c.setFillColor(rgb(0x0B0B0C)); c.fillPath(); c.restoreGState()
        c.saveGState(); c.addPath(tilePath); c.clip()
        c.drawLinearGradient(gradient([(0x1E1C1C, 1, 0), (0x070707, 1, 1)]),
                             start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
        c.restoreGState()
    } else {
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: rgb(0x000000, 0.18))
        c.addPath(tilePath); c.setFillColor(rgb(0xF4F6F8)); c.fillPath(); c.restoreGState()
        c.saveGState(); c.addPath(tilePath); c.clip()
        c.drawLinearGradient(gradient([(style.tileTop, 1, 0), (style.tileBottom, 1, 1)]),
                             start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
        c.restoreGState()
        c.saveGState(); c.addPath(tilePath); c.setStrokeColor(rgb(0x000000, 0.06)); c.setLineWidth(3); c.strokePath()
        c.restoreGState()
    }

    if style.glass {
        drawGlassCapsule(c)
        c.addPath(voiceSign(center: CGPoint(x: 512, y: 512), unit: 1)); c.setFillColor(rgb(0xFFFFFF)); c.fillPath()
        return
    }

    // Capsule: radial gradient from a hot core (top-left) to the edge colour, with a tinted glow.
    let pill = capsule(pillRect)
    c.saveGState(); c.addPath(tilePath); c.clip()
    c.setShadow(offset: CGSize(width: 0, height: style.darkTile ? -6 : -18), blur: style.darkTile ? 90 : style.glowBlur,
                color: rgb(style.glow, style.glowAlpha))
    c.addPath(pill); c.setFillColor(rgb(style.mid)); c.fillPath(); c.restoreGState()
    c.saveGState(); c.addPath(pill); c.clip()
    let light = CGPoint(x: pillRect.minX + pillRect.width * 0.35, y: pillRect.maxY - pillRect.height * 0.3)
    c.drawRadialGradient(gradient([(style.core, 1, 0), (style.mid, 1, 0.45), (style.edge, 1, 1)]),
                         startCenter: light, startRadius: 0,
                         endCenter: CGPoint(x: pillRect.midX, y: pillRect.midY),
                         endRadius: max(pillRect.width, pillRect.height) * 0.62, options: [.drawsAfterEndLocation])
    c.restoreGState()

    c.addPath(voiceSign(center: CGPoint(x: 512, y: 512), unit: 1)); c.setFillColor(rgb(0xFFFFFF)); c.fillPath()
}

/// Grayscale mask of the capsule with its edge feathered by `radius` (1024-canvas units).
func featheredMask(pixels px: Int, radius: CGFloat) -> CGImage {
    let s = CGFloat(px) / 1024
    let gray = CGColorSpaceCreateDeviceGray()
    let m = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: gray,
                      bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    m.scaleBy(x: s, y: s); m.addPath(capsule(pillRect.insetBy(dx: radius * 0.5, dy: radius * 0.5)))
    m.setFillColor(gray: 1, alpha: 1); m.fillPath()
    let input = CIImage(cgImage: m.makeImage()!)
    let blurred = input.clampedToExtent().applyingGaussianBlur(sigma: Double(radius * s / 2)).cropped(to: input.extent)
    let rgba = CIContext().createCGImage(blurred, from: input.extent)!
    let out = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: gray,
                        bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    out.draw(rgba, in: CGRect(x: 0, y: 0, width: px, height: px))
    return out.makeImage()!
}

/// Shadow cast inward from outside the capsule: a rim light or shade on the inner edge.
func innerShadow(_ c: CGContext, _ pill: CGPath, dx: CGFloat = 0, offset dy: CGFloat, blur: CGFloat, color: CGColor,
                 scale s: CGFloat) {
    c.saveGState(); c.addPath(pill); c.clip()
    c.setShadow(offset: CGSize(width: dx * s, height: dy * s), blur: blur * s, color: color)
    let ring = CGMutablePath(); ring.addRect(pillRect.insetBy(dx: -200, dy: -200))
    ring.addPath(capsule(pill.boundingBox.insetBy(dx: -3, dy: -3)))  // hole a bit larger than the clip: no dark seam
    c.addPath(ring); c.setFillColor(rgb(0x000000)); c.fillPath(using: .evenOdd)
    c.restoreGState()
}

func drawGlassCapsule(_ c: CGContext) {
    let s = c.userSpaceToDeviceSpaceTransform.a   // shadows and blur work in device pixels
    let px = Int((1024 * s).rounded())

    // Barely-there contact shadow so the capsule sits on the tile without a halo.
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -4 * s), blur: 10 * s, color: rgb(0x000000, 0.10))
    c.addPath(capsule(pillRect.insetBy(dx: 6, dy: 6))); c.setFillColor(rgb(style.mid)); c.fillPath()
    c.restoreGState()

    if style.lit {
        c.saveGState()
        c.clip(to: CGRect(x: 0, y: 0, width: 1024, height: 1024), mask: featheredMask(pixels: px, radius: 3))
        c.drawLinearGradient(gradient([(style.mid, 1, 0), (style.mid, 1, 0.2), (style.core, 1, 1)]),
                             start: CGPoint(x: pillRect.minX + 60, y: pillRect.maxY + 40),
                             end: CGPoint(x: pillRect.maxX - 40, y: pillRect.minY - 60), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        // Soft inner light so the body glows from within rather than reading as a flat fill.
        c.drawRadialGradient(gradient([(0xFFFFFF, 0.16, 0), (0xFFFFFF, 0, 1)]),
                             startCenter: CGPoint(x: pillRect.midX + 60, y: pillRect.midY - 20), startRadius: 0,
                             endCenter: CGPoint(x: pillRect.midX + 60, y: pillRect.midY - 20), endRadius: 260, options: [])
        c.restoreGState()
        // Thin bright rim, strongest at the bottom right where the light exits.
        let inner = capsule(pillRect.insetBy(dx: 2, dy: 2))
        innerShadow(c, inner, offset: 0, blur: 5, color: rgb(0xFFFFFF, 0.55), scale: s)
        innerShadow(c, inner, dx: -5, offset: 5, blur: 7, color: rgb(0xFFF1E6, 0.75), scale: s)
        innerShadow(c, inner, offset: 0, blur: 34, color: rgb(0xFFFFFF, 0.18), scale: s)
        return
    }

    // Body with a softly feathered edge.
    c.saveGState()
    c.clip(to: CGRect(x: 0, y: 0, width: 1024, height: 1024), mask: featheredMask(pixels: px, radius: 4))
    let light = CGPoint(x: pillRect.minX + pillRect.width * 0.35, y: pillRect.maxY - pillRect.height * 0.3)
    c.drawRadialGradient(gradient([(style.core, 1, 0), (style.mid, 1, 0.45), (style.edge, 1, 1)]),
                         startCenter: light, startRadius: 0,
                         endCenter: CGPoint(x: pillRect.midX, y: pillRect.midY),
                         endRadius: max(pillRect.width, pillRect.height) * 0.62, options: [.drawsAfterEndLocation])
    c.restoreGState()

    // Glass: thin light rim all round, brighter on top, gentle shade at the bottom.
    let inner = capsule(pillRect.insetBy(dx: 3, dy: 3))
    innerShadow(c, inner, offset: 0, blur: 16, color: rgb(0xFFFFFF, 0.45), scale: s)
    innerShadow(c, inner, offset: -10, blur: 18, color: rgb(0xFFE6D2, 0.55), scale: s)
    innerShadow(c, inner, offset: 12, blur: 26, color: rgb(style.edge, 0.45), scale: s)
}

// MARK: - Menu bar template: solid capsule with the sign cut out.

func drawMenuBar(_ c: CGContext, size: CGFloat) {
    let k = size / 22
    let r = CGRect(x: 1 * k, y: 5.5 * k, width: 20 * k, height: 11 * k)
    let shape = CGMutablePath()
    shape.addPath(capsule(r))
    shape.addPath(voiceSign(center: CGPoint(x: r.midX, y: r.midY), unit: 0.062 * k))
    c.addPath(shape); c.setFillColor(rgb(0x000000)); c.fillPath(using: .evenOdd)
}

// MARK: - Output

func render(size: Int, _ draw: (CGContext) -> Void) -> CGImage {
    let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.interpolationQuality = .high
    draw(c)
    return c.makeImage()!
}
func save(_ image: CGImage, _ url: URL) throws {
    try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: url)
}

let master = render(size: 1024, drawAppIcon)
if let i = CommandLine.arguments.firstIndex(of: "--preview"), i + 1 < CommandLine.arguments.count {
    try save(master, URL(fileURLWithPath: CommandLine.arguments[i + 1]))
    exit(0)
}
try save(master, root.appendingPathComponent("icon/Molvy-1024.png"))

let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("Molvy-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = base * scale
        let image = render(size: px) { c in
            c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024); drawAppIcon(c)
        }
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try save(image, iconset.appendingPathComponent(name))
    }
}
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", root.appendingPathComponent("icon/Molvy.icns").path]
try iconutil.run(); iconutil.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
guard iconutil.terminationStatus == 0 else { fatalError("iconutil failed") }

try save(render(size: 22) { drawMenuBar($0, size: 22) }, root.appendingPathComponent("swift/Resources/molvy-menubar.png"))
try save(render(size: 44) { drawMenuBar($0, size: 44) }, root.appendingPathComponent("swift/Resources/molvy-menubar@2x.png"))
print("wrote icon/Molvy.icns, icon/Molvy-1024.png and menu bar icons")
