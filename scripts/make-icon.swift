// Draws the Lanyard app icon: a badge hanging from the notch. Writes a 1024 px PNG.
// scripts/make-icon.sh runs this and packs Resources/AppIcon.icns.
import AppKit

let size: CGFloat = 1024
let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "icon.png")

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let context = NSGraphicsContext.current!.cgContext

// Apple's icon grid: an 824 pt rounded square inside the 1024 canvas.
let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)

func shadow(_ alpha: CGFloat, _ blur: CGFloat, _ y: CGFloat) {
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(alpha)
    shadow.shadowBlurRadius = blur
    shadow.shadowOffset = NSSize(width: 0, height: y)
    shadow.set()
}

func saved(_ draw: () -> Void) { NSGraphicsContext.saveGraphicsState(); draw(); NSGraphicsContext.restoreGraphicsState() }

func notch(width: CGFloat, height: CGFloat) {
    let r: CGFloat = 52, left = 512 - width / 2, right = 512 + width / 2, top = tile.maxY + 2, bottom = tile.maxY - height
    let path = NSBezierPath()
    path.move(to: NSPoint(x: left, y: top))
    path.line(to: NSPoint(x: left, y: bottom + r))
    path.appendArc(withCenter: NSPoint(x: left + r, y: bottom + r), radius: r, startAngle: 180, endAngle: 270)
    path.line(to: NSPoint(x: right - r, y: bottom))
    path.appendArc(withCenter: NSPoint(x: right - r, y: bottom + r), radius: r, startAngle: 270, endAngle: 360)
    path.line(to: NSPoint(x: right, y: top))
    path.close()
    color(0x0B0B0D).setFill()
    path.fill()
}

saved { shadow(0.3, 24, -12); color(0xF9A20B).setFill(); tilePath.fill() }
NSGradient(starting: color(0xF9A20B), ending: color(0xFFC73A))!.draw(in: tilePath, angle: 90)
saved {
    tilePath.addClip()
    // The whole thing swings from a point inside the notch.
    context.translateBy(x: 556, y: 860)
    context.rotate(by: -7 * .pi / 180)
    let card = NSRect(x: -218, y: -640, width: 436, height: 480)
    saved { shadow(0.24, 30, -12); color(0x1F66FF).setFill(); NSBezierPath(roundedRect: card, xRadius: 92, yRadius: 92).fill() }
    let slot = NSRect(x: -88, y: card.maxY - 100, width: 176, height: 46)
    color(0xFFFFFF).setFill()
    NSBezierPath(roundedRect: slot, xRadius: 23, yRadius: 23).fill()
    // The strap goes down from the notch and through the slot.
    color(0x0B0B0D).setFill()
    NSBezierPath(rect: NSRect(x: -46, y: slot.midY, width: 92, height: 260)).fill()
}
saved { tilePath.addClip(); notch(width: 400, height: 140) }
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: out)
