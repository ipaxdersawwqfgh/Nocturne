import AppKit

// Genera el iconset de LocalFlow (degradado gris/negro + micrófono blanco).
// Uso: swift Scripts/MakeIcon.swift build/AppIcon.iconset
// Después: iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns

let args = CommandLine.arguments
guard args.count == 2 else {
    print("uso: swift MakeIcon.swift <salida.iconset>")
    exit(1)
}
let outDir = URL(fileURLWithPath: args[1])
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

func render(px: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    rep.size = NSSize(width: px, height: px)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let s = CGFloat(px)
    // Margen y radio al estilo de los iconos de macOS (squircle aproximado).
    let inset = s * 0.085
    let rect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let path = NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.225, yRadius: rect.width * 0.225)
    path.addClip()
    let sourceURL = URL(fileURLWithPath: "Resources/AppIconSource.jpg")
    if let sourceImage = NSImage(contentsOf: sourceURL) {
        sourceImage.draw(in: rect)
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let entries: [(Int, Int)] = [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)]
for (size, scale) in entries {
    let px = size * scale
    let name = scale == 1 ? "icon_\(size)x\(size).png" : "icon_\(size)x\(size)@2x.png"
    try render(px: px).write(to: outDir.appendingPathComponent(name))
}
print("iconset generado en \(outDir.path)")
