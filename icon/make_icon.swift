// Draws the Respool app icon (1024×1024 PNG): a film reel with a strip of film running off it, on a teal tile.
// Run by icon/make-icns.sh.
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments[1]
guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
      let context = NSGraphicsContext(bitmapImageRep: rep) else { fatalError("no context") }
NSGraphicsContext.current = context
let cg = context.cgContext
let space = CGColorSpaceCreateDeviceRGB()

// MARK: Family style
// The sibling apps' icon scripts share this part word for word: a solid colour tile shaded slightly lighter at the
// top and one bold cream symbol with a gold accent. Only `tile` and the symbol differ between apps. Change all of them
// together.

func rgb(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
}
/// `hex` moved `amount` of the way towards white (positive) or black (negative).
func shade(_ hex: UInt32, _ amount: CGFloat) -> CGColor {
    let c = rgb(hex).components!
    let target: CGFloat = amount > 0 ? 1 : 0
    let t = abs(amount)
    return CGColor(red: c[0] + (target - c[0]) * t, green: c[1] + (target - c[1]) * t, blue: c[2] + (target - c[2]) * t, alpha: 1)
}
let cream = rgb(0xf6f0e4)
let gold = rgb(0xe2b552)
let tile: UInt32 = 0x14827a  // teal

// The tile, on the macOS icon grid: inset from the canvas, with rounded corners and a drop shadow.
let inset: CGFloat = 100
let shape = CGPath(roundedRect: CGRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset),
                   cornerWidth: 185, cornerHeight: 185, transform: nil)
cg.saveGState()
cg.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: CGColor(gray: 0, alpha: 0.35))
cg.addPath(shape); cg.setFillColor(rgb(tile)); cg.fillPath()
cg.restoreGState()
cg.saveGState()
cg.addPath(shape); cg.clip()
let tileShade = CGGradient(colorsSpace: space, colors: [shade(tile, 0.10), rgb(tile), shade(tile, -0.10)] as CFArray,
                           locations: [0, 0.5, 1])!
cg.drawLinearGradient(tileShade, start: CGPoint(x: 0, y: size - inset), end: CGPoint(x: 0, y: inset), options: [])
cg.restoreGState()

/// Draws `body` with a soft shadow under it, so the symbol sits just above the tile.
func raised(_ body: () -> Void) {
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -8), blur: 18, color: CGColor(gray: 0, alpha: 0.18))
    cg.beginTransparencyLayer(auxiliaryInfo: nil)
    body()
    cg.endTransparencyLayer()
    cg.restoreGState()
}

// MARK: Symbol

let reel = CGPoint(x: 440, y: 580)
let reelRadius: CGFloat = 255

/// Fills `path` with nothing, cutting it out of what is already drawn in the layer.
func cut(_ path: CGPath) {
    cg.saveGState()
    cg.setBlendMode(.clear)
    cg.addPath(path); cg.fillPath()
    cg.restoreGState()
}

raised {
    // The loose end of the film: a gold strip running off the bottom of the reel to the right, with a row of
    // sprocket holes along each edge.
    let strip = CGRect(x: reel.x - 40, y: 196, width: 460, height: 150)
    cg.addPath(CGPath(roundedRect: strip, cornerWidth: 14, cornerHeight: 14, transform: nil))
    cg.setFillColor(gold); cg.fillPath()
    let holeWidth: CGFloat = 28, holeHeight: CGFloat = 24, edge: CGFloat = 16
    var x = strip.minX + 20
    while x + holeWidth <= strip.maxX - 16 {
        for y in [strip.minY + edge, strip.maxY - edge - holeHeight] {
            cut(CGPath(roundedRect: CGRect(x: x, y: y, width: holeWidth, height: holeHeight), cornerWidth: 6, cornerHeight: 6, transform: nil))
        }
        x += 50
    }

    // The reel: a cream disc with five round windows and a hub.
    cg.addEllipse(in: CGRect(x: reel.x - reelRadius, y: reel.y - reelRadius, width: 2 * reelRadius, height: 2 * reelRadius))
    cg.setFillColor(cream); cg.fillPath()
    let window: CGFloat = 64, orbit: CGFloat = 150
    for i in 0..<5 {
        let angle = CGFloat.pi / 2 + CGFloat(i) * 2 * .pi / 5
        let c = CGPoint(x: reel.x + orbit * cos(angle), y: reel.y + orbit * sin(angle))
        cut(CGPath(ellipseIn: CGRect(x: c.x - window, y: c.y - window, width: 2 * window, height: 2 * window), transform: nil))
    }
    let hub: CGFloat = 30
    cut(CGPath(ellipseIn: CGRect(x: reel.x - hub, y: reel.y - hub, width: 2 * hub, height: 2 * hub), transform: nil))
}

NSGraphicsContext.current = nil
guard let png = rep.representation(using: .png, properties: [:]) else { fatalError("no png") }
try! png.write(to: URL(fileURLWithPath: out))
