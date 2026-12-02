import Cocoa

// Draws the Text Sniper app icon at an arbitrary pixel size and writes a PNG.
// Concept: blue squircle, white viewfinder corner brackets, "text" bars inside,
// with the top bar highlighted as a live selection.

func drawIcon(size S: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(S), pixelsHigh: Int(S),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: S, height: S)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext

    func px(_ v: CGFloat) -> CGFloat { v / 1024.0 * S } // design in a 1024 grid

    // Squircle background (rounded-rect approximation of the macOS shape).
    let inset = px(60)
    let rect = CGRect(x: inset, y: inset, width: S - inset * 2, height: S - inset * 2)
    let corner = px(210)
    let squircle = NSBezierPath(roundedRect: rect, xRadius: corner, yRadius: corner)
    squircle.addClip()

    // Vertical blue gradient.
    let top = NSColor(calibratedRed: 0.29, green: 0.62, blue: 1.00, alpha: 1)
    let bottom = NSColor(calibratedRed: 0.04, green: 0.36, blue: 0.90, alpha: 1)
    let grad = NSGradient(colors: [top, bottom])!
    grad.draw(in: rect, angle: -90)

    // Soft top sheen.
    ctx.saveGState()
    let sheen = NSGradient(colors: [NSColor(white: 1, alpha: 0.22), NSColor(white: 1, alpha: 0)])!
    sheen.draw(in: CGRect(x: rect.minX, y: rect.midY, width: rect.width, height: rect.height / 2),
               angle: -90)
    ctx.restoreGState()

    // Geometry for the viewfinder + text bars.
    let cx = S / 2, cy = S / 2
    let frameW = px(560), frameH = px(440)
    let fx = cx - frameW / 2, fy = cy - frameH / 2
    let bracket = px(150)          // corner bracket arm length
    let lw = px(52)                // stroke width
    NSColor.white.setStroke()

    func drawBracket(_ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint) {
        let path = NSBezierPath()
        path.lineWidth = lw
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.move(to: p1); path.line(to: p2); path.line(to: p3)
        path.stroke()
    }
    // Four corner brackets (viewfinder).
    drawBracket(CGPoint(x: fx, y: fy + bracket), CGPoint(x: fx, y: fy), CGPoint(x: fx + bracket, y: fy))
    drawBracket(CGPoint(x: fx + frameW - bracket, y: fy), CGPoint(x: fx + frameW, y: fy),
                CGPoint(x: fx + frameW, y: fy + bracket))
    drawBracket(CGPoint(x: fx + frameW, y: fy + frameH - bracket), CGPoint(x: fx + frameW, y: fy + frameH),
                CGPoint(x: fx + frameW - bracket, y: fy + frameH))
    drawBracket(CGPoint(x: fx + bracket, y: fy + frameH), CGPoint(x: fx, y: fy + frameH),
                CGPoint(x: fx, y: fy + frameH - bracket))

    // Text bars inside (represent captured text lines).
    let barH = px(48)
    let barX = fx + px(120)
    let maxW = frameW - px(240)
    let widths: [CGFloat] = [maxW, maxW * 0.72, maxW * 0.9]
    let gap = px(40)
    let totalH = barH * 3 + gap * 2
    var by = cy + totalH / 2 - barH
    for (i, w) in widths.enumerated() {
        let r = CGRect(x: barX, y: by, width: w, height: barH)
        let path = NSBezierPath(roundedRect: r, xRadius: barH / 2, yRadius: barH / 2)
        // Top bar = "selected/highlighted" accent; others solid white.
        (i == 0 ? NSColor(calibratedRed: 0.85, green: 0.95, blue: 1.0, alpha: 1) : NSColor.white).setFill()
        path.fill()
        by -= barH + gap
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let sizes = [16, 32, 64, 128, 256, 512, 1024]
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
for s in sizes {
    let rep = drawIcon(size: CGFloat(s))
    let data = rep.representation(using: .png, properties: [:])!
    try! data.write(to: URL(fileURLWithPath: "\(outDir)/icon_\(s).png"))
}
print("wrote icons to \(outDir)")
