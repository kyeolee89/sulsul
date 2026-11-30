// 앱 아이콘을 만든다. 둥근 사각형 바탕에 그림 하나를 올려 1024px PNG로 저장한다.
//
//   swift scripts/make-icon.swift <그림(SVG/PNG)> <출력 PNG> [위 색 #RRGGBB] [아래 색 #RRGGBB] [그림 크기 px]
//
// 이어서 scripts/make-icon.sh 가 이 PNG를 여러 크기로 줄여 Resources/AppIcon.icns 로 묶는다.
import AppKit

func color(_ hex: String) -> CGColor {
    let value = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0
    return CGColor(
        red: CGFloat((value >> 16) & 0xFF) / 255,
        green: CGFloat((value >> 8) & 0xFF) / 255,
        blue: CGFloat(value & 0xFF) / 255,
        alpha: 1
    )
}

let arguments = CommandLine.arguments
guard arguments.count >= 3, let glyph = NSImage(contentsOfFile: arguments[1]) else {
    FileHandle.standardError.write(Data("사용법: make-icon.swift <그림> <출력 PNG> [위 색] [아래 색] [그림 크기]\n".utf8))
    exit(2)
}
let topColor = color(arguments.count > 3 ? arguments[3] : "#3B4A6B")
let bottomColor = color(arguments.count > 4 ? arguments[4] : "#1B2236")
let glyphSize = CGFloat(Double(arguments.count > 5 ? arguments[5] : "") ?? 600)

let canvas: CGFloat = 1024
guard let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: Int(canvas), pixelsHigh: Int(canvas),
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
), let graphics = NSGraphicsContext(bitmapImageRep: bitmap) else {
    exit(1)
}
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = graphics
let context = graphics.cgContext

// macOS 아이콘 규격: 1024 캔버스 안에 824 크기의 둥근 사각형, 바깥 100은 그림자 여백.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 185.4, cornerHeight: 185.4, transform: nil)

context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: CGColor(gray: 0, alpha: 0.32))
context.addPath(tilePath)
context.setFillColor(bottomColor)
context.fillPath()
context.restoreGState()

context.saveGState()
context.addPath(tilePath)
context.clip()
let gradient = CGGradient(
    colorsSpace: CGColorSpaceCreateDeviceRGB(),
    colors: [topColor, bottomColor] as CFArray,
    locations: [0, 1]
)!
context.drawLinearGradient(gradient, start: CGPoint(x: 512, y: tile.maxY), end: CGPoint(x: 512, y: tile.minY), options: [])
// 위쪽에 옅은 빛을 얹어 평평해 보이지 않게 한다.
let glow = CGGradient(
    colorsSpace: CGColorSpaceCreateDeviceRGB(),
    colors: [CGColor(gray: 1, alpha: 0.16), CGColor(gray: 1, alpha: 0)] as CFArray,
    locations: [0, 1]
)!
context.drawRadialGradient(
    glow, startCenter: CGPoint(x: 512, y: tile.maxY - 40), startRadius: 0,
    endCenter: CGPoint(x: 512, y: tile.maxY - 40), endRadius: 620, options: []
)
context.restoreGState()

context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: CGColor(gray: 0, alpha: 0.35))
let glyphRect = CGRect(x: (canvas - glyphSize) / 2, y: (canvas - glyphSize) / 2, width: glyphSize, height: glyphSize)
glyph.draw(in: glyphRect, from: .zero, operation: .sourceOver, fraction: 1)
context.restoreGState()

NSGraphicsContext.restoreGraphicsState()

guard let png = bitmap.representation(using: .png, properties: [:]) else { exit(1) }
try png.write(to: URL(fileURLWithPath: arguments[2]))
