import AppKit

// Рисует иконку приложения: портал тоннеля и светящаяся линия, которая проходит сквозь него.
// Запуск: swift scripts/make-icon.swift <папка .iconset>

/// Рисует иконку заданного размера в пикселях.
func drawIcon(pixels: Int) -> Data? {
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
        let graphics = NSGraphicsContext(bitmapImageRep: bitmap)
    else { return nil }
    NSGraphicsContext.current = graphics
    let context = graphics.cgContext
    // Все размеры заданы для холста 1024×1024.
    context.scaleBy(x: Double(pixels) / 1024, y: Double(pixels) / 1024)

    // Подложка по сетке Apple: квадрат 824 со скруглением 186 и мягкой тенью.
    let plate = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: NSColor.black.withAlphaComponent(0.3).cgColor)
    NSColor.black.setFill()
    plate.fill()
    context.restoreGState()
    plate.addClip()
    gradient([(0.13, 0.42, 0.95), (0.05, 0.16, 0.48)]).draw(in: plate, angle: -90)

    // Своды тоннеля: каждый следующий меньше и темнее, отсюда ощущение глубины.
    let vaults: [(radius: Double, white: Double, alpha: Double)] = [(300, 1, 0.20), (236, 1, 0.26), (172, 1, 0.34)]
    for vault in vaults {
        NSColor(white: vault.white, alpha: vault.alpha).setFill()
        arch(radius: vault.radius).fill()
    }
    gradient([(0.03, 0.09, 0.30), (0.01, 0.03, 0.14)]).draw(in: arch(radius: 118), angle: -90)

    // Линия подключения: выходит из глубины тоннеля к зрителю.
    let beam = NSBezierPath()
    beam.move(to: NSPoint(x: 504, y: 400))
    beam.line(to: NSPoint(x: 520, y: 400))
    beam.line(to: NSPoint(x: 572, y: 100))
    beam.line(to: NSPoint(x: 452, y: 100))
    beam.close()
    context.saveGState()
    context.setShadow(offset: .zero, blur: 50, color: NSColor(red: 0.3, green: 1, blue: 0.8, alpha: 0.9).cgColor)
    gradient([(0.75, 1.0, 0.92), (0.20, 0.88, 0.68)]).draw(in: beam, angle: -90)
    NSColor(red: 0.45, green: 0.98, blue: 0.80, alpha: 1).setFill()
    beam.fill()
    NSColor(red: 0.85, green: 1, blue: 0.95, alpha: 1).setFill()
    NSBezierPath(ovalIn: NSRect(x: 478, y: 376, width: 68, height: 68)).fill()
    context.restoreGState()

    NSGraphicsContext.current = nil
    return bitmap.representation(using: .png, properties: [:])
}

/// Градиент из двух цветов.
func gradient(_ colors: [(Double, Double, Double)]) -> NSGradient {
    NSGradient(colors: colors.map { NSColor(red: $0.0, green: $0.1, blue: $0.2, alpha: 1) }) ?? NSGradient()
}

/// Портал: полукруг на прямоугольном основании, стоящий на нижнем крае подложки.
func arch(radius: Double) -> NSBezierPath {
    let path = NSBezierPath()
    path.move(to: NSPoint(x: 512 - radius, y: 60))
    path.line(to: NSPoint(x: 512 - radius, y: 460))
    path.appendArc(withCenter: NSPoint(x: 512, y: 460), radius: radius, startAngle: 180, endAngle: 0, clockwise: true)
    path.line(to: NSPoint(x: 512 + radius, y: 60))
    path.close()
    return path
}

guard CommandLine.arguments.count == 2 else { fatalError("Укажите папку .iconset") }
let folder = URL(filePath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let suffix = scale == 2 ? "@2x" : ""
        try drawIcon(pixels: size * scale)?.write(to: folder.appending(path: "icon_\(size)x\(size)\(suffix).png"))
    }
}
