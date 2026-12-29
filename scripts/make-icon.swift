// Ondalia's icon: two voices as waves, one cut into the other. swift scripts/make-icon.swift out.png 512
import AppKit
let size = CGFloat(Int(CommandLine.arguments[2])!)
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor { NSColor(deviceRed: r / 255, green: g / 255, blue: b / 255, alpha: 1) }
let inset = size * 0.098, side = size - 2 * inset
let rect = NSRect(x: inset, y: inset, width: side, height: side)
NSGradient(colors: [rgb(20, 58, 74), rgb(10, 30, 42)])!.draw(in: NSBezierPath(roundedRect: rect, xRadius: side * 0.225, yRadius: side * 0.225), angle: -90)
let teal = rgb(72, 209, 196), amber = rgb(255, 176, 66)
let heights: [CGFloat] = [0.16, 0.34, 0.56, 0.38, 0.22, 0.44, 0.68, 0.40, 0.18]
let step = side * 0.082, w = step * 0.58
for (i, h) in heights.enumerated() {
    let second = i >= 5
    (second ? amber : teal).setFill()
    let x = rect.midX + (CGFloat(i) - 4) * step - w / 2 + (second ? 1 : -1) * side * 0.022
    NSBezierPath(roundedRect: NSRect(x: x, y: rect.midY - h * side / 2, width: w, height: h * side), xRadius: w / 2, yRadius: w / 2).fill()
}
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
