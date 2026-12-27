// Saves the icon macOS shows for a built app: swift render_mac_icon.swift <app> <out.png>
import AppKit

let args = CommandLine.arguments
guard args.count == 3, let bundle = Bundle(path: args[1]) else {
    fatalError("usage: render_mac_icon.swift <app> <out.png>")
}
guard bundle.object(forInfoDictionaryKey: "CFBundleIconName") as? String == "AppIcon",
      let icns = bundle.url(forResource: "AppIcon", withExtension: "icns"),
      let icon = NSImage(contentsOf: icns), icon.isValid else {
    fatalError("the built app has no AppIcon")
}

// Left: the icon as built. Right: the icon as this macOS version draws it.
let side = 512
let canvas = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: side * 2, pixelsHigh: side, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: canvas)
icon.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
NSWorkspace.shared.icon(forFile: args[1])
    .draw(in: NSRect(x: side, y: 0, width: side, height: side))
NSGraphicsContext.current?.flushGraphics()
try canvas.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
