import AppKit

func snapshot(_ view: NSView, _ filename: String, dark: Bool = false, scale: Int = 1) throws {
    let bounds = view.bounds
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(bounds.width) * scale, pixelsHigh: Int(bounds.height) * scale,
        bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
        bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
    view.appearance = appearance
    appearance.performAsCurrentDrawingAppearance {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        let transform = NSAffineTransform()
        transform.scale(by: CGFloat(scale))
        transform.concat()
        Ink.page.setFill()
        bounds.fill()
        view.layoutSubtreeIfNeeded()
        view.displayIgnoringOpacity(bounds, in: ctx)
        NSGraphicsContext.restoreGraphicsState()
    }
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: filename + ".png"))
}
