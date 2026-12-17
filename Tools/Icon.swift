import AppKit

// Draw the folded-paper icon at each required macOS resolution.
func makeIcon(_ n: Int) throws -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext
    cg.scaleBy(x: CGFloat(n) / 1024, y: CGFloat(n) / 1024)
    func rgb(_ h: Int, _ a: CGFloat = 1) -> NSColor {
        NSColor(
            srgbRed: CGFloat(h >> 16) / 255, green: CGFloat((h >> 8) & 255) / 255, blue: CGFloat(h & 255) / 255,
            alpha: a)
    }
    func shadow(_ path: NSBezierPath, _ color: NSColor, _ blur: CGFloat, _ dy: CGFloat) {
        NSGraphicsContext.saveGraphicsState()
        let effect = NSShadow()
        effect.shadowBlurRadius = blur * CGFloat(n) / 1024
        effect.shadowColor = color
        effect.shadowOffset = NSSize(width: 0, height: dy * CGFloat(n) / 1024)
        effect.set()
        color.setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()
    }
    let base = NSBezierPath(roundedRect: NSRect(x: 100, y: 101, width: 824, height: 824), xRadius: 188, yRadius: 188)
    shadow(base, rgb(0x142452, 0.32), 24, -12)
    NSGradient(colors: [rgb(0x70a5ff), rgb(0x446ff2), rgb(0x223dbe)])!.draw(in: base, angle: -82)
    NSColor.white.withAlphaComponent(0.33).setStroke()
    base.lineWidth = 3
    base.stroke()
    let back = NSBezierPath(roundedRect: NSRect(x: 285, y: 252, width: 420, height: 525), xRadius: 48, yRadius: 48)
    var tr = AffineTransform()
    tr.translate(x: 498, y: 533)
    tr.rotate(byDegrees: 12)
    tr.translate(x: -498, y: -533)
    back.transform(using: tr)
    NSGradient(starting: rgb(0x87c9fc), ending: rgb(0xc9e5ff))!.draw(in: back, angle: 80)
    let page = NSBezierPath()
    page.move(to: NSPoint(x: 366, y: 782))
    page.line(to: NSPoint(x: 690, y: 782))
    page.curve(
        to: NSPoint(x: 748, y: 724), controlPoint1: NSPoint(x: 728, y: 782), controlPoint2: NSPoint(x: 748, y: 763))
    page.line(to: NSPoint(x: 748, y: 411))
    page.curve(
        to: NSPoint(x: 729, y: 369), controlPoint1: NSPoint(x: 748, y: 394), controlPoint2: NSPoint(x: 742, y: 380))
    page.line(to: NSPoint(x: 604, y: 245))
    page.curve(
        to: NSPoint(x: 563, y: 227), controlPoint1: NSPoint(x: 591, y: 233), controlPoint2: NSPoint(x: 580, y: 227))
    page.line(to: NSPoint(x: 366, y: 227))
    page.curve(
        to: NSPoint(x: 308, y: 285), controlPoint1: NSPoint(x: 328, y: 227), controlPoint2: NSPoint(x: 308, y: 247))
    page.line(to: NSPoint(x: 308, y: 724))
    page.curve(
        to: NSPoint(x: 366, y: 782), controlPoint1: NSPoint(x: 308, y: 762), controlPoint2: NSPoint(x: 328, y: 782))
    page.close()
    shadow(page, rgb(0x182a92, 0.45), 36, -17)
    NSGradient(starting: rgb(0xe3edff), ending: rgb(0xffffff))!.draw(in: page, angle: 80)
    let fold = NSBezierPath()
    fold.move(to: NSPoint(x: 563, y: 227))
    fold.curve(
        to: NSPoint(x: 588, y: 258), controlPoint1: NSPoint(x: 583, y: 234), controlPoint2: NSPoint(x: 588, y: 242))
    fold.line(to: NSPoint(x: 588, y: 337))
    fold.curve(
        to: NSPoint(x: 647, y: 396), controlPoint1: NSPoint(x: 588, y: 377), controlPoint2: NSPoint(x: 608, y: 396))
    fold.line(to: NSPoint(x: 719, y: 396))
    fold.curve(
        to: NSPoint(x: 748, y: 411), controlPoint1: NSPoint(x: 734, y: 396), controlPoint2: NSPoint(x: 744, y: 401))
    fold.curve(
        to: NSPoint(x: 729, y: 369), controlPoint1: NSPoint(x: 748, y: 394), controlPoint2: NSPoint(x: 742, y: 380))
    fold.line(to: NSPoint(x: 604, y: 245))
    fold.curve(
        to: NSPoint(x: 563, y: 227), controlPoint1: NSPoint(x: 591, y: 233), controlPoint2: NSPoint(x: 580, y: 227))
    fold.close()
    NSGradient(starting: rgb(0x83a3fc), ending: rgb(0xd5e5ff))!.draw(in: fold, angle: 48)
    for (i, w) in [172, 280, 223].enumerated() {
        let rect = NSRect(x: 389, y: 627 - i * 82, width: w, height: 35)
        let line = NSBezierPath(roundedRect: rect, xRadius: 17.5, yRadius: 17.5)
        rgb(i == 0 ? 0x3359d1 : 0x80a3f3).setFill()
        line.fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}
let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let url = folder.appendingPathComponent("icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png")
        try makeIcon(size * scale).write(to: url)
    }
}

func chunk(_ key: String, _ value: Data) -> Data {
    var length = UInt32(value.count + 8).bigEndian
    return Data(key.utf8) + withUnsafeBytes(of: &length) { Data($0) } + value
}
var pack = Data()
for (size, normal, retina) in [
    (16, "icp4", "ic11"), (32, "icp5", "ic12"), (128, "ic07", "ic13"), (256, "ic08", "ic14"), (512, "ic09", "ic10"),
] {
    for (name, variant) in [(normal, ""), (retina, "@2x")] {
        let url = folder.appendingPathComponent("icon_\(size)x\(size)" + variant + ".png")
        pack.append(chunk(name, try Data(contentsOf: url)))
    }
}
try chunk("icns", pack).write(to: folder.deletingLastPathComponent().appendingPathComponent("AppIcon.icns"))
