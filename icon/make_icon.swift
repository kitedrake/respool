// Draws the Respool app icon as an Icon Composer document (icon/AppIcon.icon), the same in light and dark mode: a film
// reel going round between two arrows, Recast's arrows with a reel in place of the sound. Run by icon/make-icns.sh,
// which compiles it.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let document = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)

// MARK: Family style
// The sibling apps' icon scripts share this part word for word: a plain near-black tile, the same in light and dark
// mode, with one symbol drawn in off-white outlines and only its inner shapes filled in the app's colour. Only `accent`
// and the symbol differ between apps. Change all of them together.
//
// The output is an Icon Composer document: icon.json describes the tile and its layers, and each layer is a
// 1024-pixel PNG of the whole tile (macOS cuts the rounded square out and adds the margin). actool compiles it.

func rgb(_ hex: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: 1)
}
let white = rgb(0xffffff)
let offWhite = rgb(0xf4f4f2)  // the outlines
let line: CGFloat = 6  // outline width, in symbol units

/// Draws one layer into `Assets/<name>`. `body` works in symbol units: a 100 × 100 grid with y running down, shown at
/// 78 % of the tile's width and centred on it.
func layer(_ name: String, _ body: (CGContext) -> Void) {
    let pixels = 1024
    let cg = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    cg.translateBy(x: 0, y: CGFloat(pixels)); cg.scaleBy(x: 1, y: -1)
    cg.translateBy(x: CGFloat(pixels) / 2, y: CGFloat(pixels) / 2)
    cg.scaleBy(x: CGFloat(pixels) / 100 * 0.78, y: CGFloat(pixels) / 100 * 0.78)
    cg.translateBy(x: -50, y: -50)
    cg.setLineWidth(line); cg.setLineCap(.round); cg.setLineJoin(.round)
    body(cg)
    let url = document.appendingPathComponent("Assets/\(name)")
    let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, cg.makeImage()!, nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("could not write \(url.path)") }
}

func roundedRect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> CGPath {
    CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil)
}
func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> CGPath {
    CGPath(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r), transform: nil)
}
/// A point on a circle; angles are in degrees and run clockwise from three o'clock, as on screen.
func onCircle(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat, _ degrees: CGFloat) -> CGPoint {
    CGPoint(x: cx + r * cos(degrees * .pi / 180), y: cy + r * sin(degrees * .pi / 180))
}
/// Adds an arc from `from` degrees, turning `sweep` degrees (positive is clockwise on screen).
func addArc(_ path: CGMutablePath, _ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat, from: CGFloat, sweep: CGFloat,
            move: Bool = true) {
    let steps = max(2, Int(abs(sweep)))
    for i in 0...steps {
        let point = onCircle(cx, cy, r, from + sweep * CGFloat(i) / CGFloat(steps))
        if i == 0 && move { path.move(to: point) } else { path.addLine(to: point) }
    }
}
func lines(_ points: [CGFloat]...) -> CGPath {
    let path = CGMutablePath()
    for run in points {
        path.move(to: CGPoint(x: run[0], y: run[1]))
        for i in stride(from: 2, to: run.count, by: 2) { path.addLine(to: CGPoint(x: run[i], y: run[i + 1])) }
    }
    return path
}
func fill(_ cg: CGContext, _ path: CGPath, _ colour: CGColor) { cg.addPath(path); cg.setFillColor(colour); cg.fillPath() }
func stroke(_ cg: CGContext, _ path: CGPath, _ colour: CGColor, width: CGFloat = line) {
    cg.addPath(path); cg.setStrokeColor(colour); cg.setLineWidth(width); cg.strokePath()
}
/// Makes `path` transparent again, so the layer below (or the tile) shows through.
func clear(_ cg: CGContext, _ path: CGPath) {
    cg.saveGState(); cg.setBlendMode(.clear); cg.addPath(path); cg.fillPath(); cg.restoreGState()
}

/// Writes the document: the tile, the colour layer, then the outline layer. The tile is #121214 in every mode (icon.json
/// gives dark mode the same fill, so macOS doesn't make a dark version of its own). No glass, shine or shadow: the icon
/// stays flat.
func writeIcon(colour: (CGContext) -> Void, outlines: (CGContext, CGColor) -> Void) {
    try? FileManager.default.removeItem(at: document)
    try! FileManager.default.createDirectory(at: document.appendingPathComponent("Assets"), withIntermediateDirectories: true)
    layer("colour.png", colour)
    layer("outlines.png") { outlines($0, offWhite) }
    let json = """
    {
      "fill-specializations" : [
        { "value" : { "solid" : "srgb:0.07059,0.07059,0.07843,1.00000" } },
        { "appearance" : "dark", "value" : { "solid" : "srgb:0.07059,0.07059,0.07843,1.00000" } }
      ],
      "groups" : [
        {
          "layers" : [
            { "glass" : false, "image-name" : "colour.png", "name" : "colour" },
            { "glass" : false, "image-name" : "outlines.png", "name" : "outlines" }
          ],
          "shadow" : { "kind" : "none", "opacity" : 0.5 },
          "specular" : false,
          "translucency" : { "enabled" : false, "value" : 0.5 }
        }
      ],
      "supported-platforms" : { "squares" : [ "macOS" ] }
    }

    """
    try! json.write(to: document.appendingPathComponent("icon.json"), atomically: true, encoding: .utf8)
}

// MARK: Symbol
let accent = rgb(0xdb2777)  // pink

// A film reel (white windows round a dark hub) going round between two arrows: a video turned into another format.
// The arrows are Recast's, so the two converters look like a pair.
let windows: [CGPath] = (0..<5).map { i in
    let c = onCircle(50, 50, 12, -90 + CGFloat(i) * 72)
    return circle(c.x, c.y, 5.5)
}
writeIcon(colour: { cg in
    fill(cg, circle(50, 50, 22), accent)
    for window in windows { fill(cg, window, white) }
    clear(cg, circle(50, 50, 2.8))
}, outlines: { cg, ink in
    let arrows = CGMutablePath()
    for start: CGFloat in [200, 20] {
        let end = start + 132, head: CGFloat = 7
        addArc(arrows, 50, 50, 33, from: start, sweep: 132)
        // The arrowhead at the end of the arc, pointing along it.
        let tip = onCircle(50, 50, 33, end)
        let t = end * .pi / 180
        let back = CGPoint(x: tip.x + sin(t) * head, y: tip.y - cos(t) * head)
        let side = CGPoint(x: cos(t) * head * 0.8, y: sin(t) * head * 0.8)
        arrows.move(to: CGPoint(x: back.x + side.x, y: back.y + side.y))
        arrows.addLine(to: tip)
        arrows.addLine(to: CGPoint(x: back.x - side.x, y: back.y - side.y))
    }
    stroke(cg, arrows, ink)
})
