// 生成 Crisp 的 App 图标（1024×1024 PNG）
// 简约风格：白色圆角方块底板 + 黑色显示器，屏幕中央一颗白色闪光（代表“清晰”），右上角一颗小蓝色闪光点缀。
import AppKit

let S: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(S), pixelsHigh: Int(S),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

func c(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: a)
}
let space = CGColorSpaceCreateDeviceRGB()

// 1. 白色圆角方块底板（macOS 图标网格：四周留 100px 边距）
let inset: CGFloat = 100
let body = CGRect(x: inset, y: inset, width: S - 2 * inset, height: S - 2 * inset)
let bodyPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: c(0x000000, 0.28))
ctx.addPath(bodyPath); ctx.setFillColor(c(0xFFFFFF)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(bodyPath); ctx.clip()
let bg = CGGradient(colorsSpace: space, colors: [c(0xFFFFFF), c(0xF1F2F4)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])
ctx.restoreGState()

// 2. 黑色显示器
let mon = CGRect(x: 212, y: 392, width: 600, height: 372)
ctx.addPath(CGPath(roundedRect: mon, cornerWidth: 46, cornerHeight: 46, transform: nil))
ctx.setFillColor(c(0x111111)); ctx.fillPath()
// 屏幕（比边框稍亮一点的黑，带极淡的反光）
let scr = mon.insetBy(dx: 24, dy: 24)
let scrPath = CGPath(roundedRect: scr, cornerWidth: 24, cornerHeight: 24, transform: nil)
ctx.saveGState()
ctx.addPath(scrPath); ctx.clip()
let sg = CGGradient(colorsSpace: space, colors: [c(0x2A2A2E), c(0x18181B)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(sg, start: CGPoint(x: scr.minX, y: scr.maxY), end: CGPoint(x: scr.maxX, y: scr.minY), options: [])
ctx.restoreGState()
// 支架和底座
ctx.setFillColor(c(0x111111))
ctx.fill(CGRect(x: 478, y: 300, width: 68, height: 96))
ctx.addPath(CGPath(roundedRect: CGRect(x: 392, y: 272, width: 240, height: 40), cornerWidth: 20, cornerHeight: 20, transform: nil))
ctx.fillPath()

// 3. 四角星闪光
func sparkle(center p: CGPoint, r: CGFloat, color: CGColor, glow: CGColor? = nil) {
    let path = CGMutablePath()
    let k: CGFloat = 0.16
    path.move(to: CGPoint(x: p.x, y: p.y + r))
    path.addQuadCurve(to: CGPoint(x: p.x + r, y: p.y), control: CGPoint(x: p.x + r * k, y: p.y + r * k))
    path.addQuadCurve(to: CGPoint(x: p.x, y: p.y - r), control: CGPoint(x: p.x + r * k, y: p.y - r * k))
    path.addQuadCurve(to: CGPoint(x: p.x - r, y: p.y), control: CGPoint(x: p.x - r * k, y: p.y - r * k))
    path.addQuadCurve(to: CGPoint(x: p.x, y: p.y + r), control: CGPoint(x: p.x - r * k, y: p.y + r * k))
    ctx.saveGState()
    if let glow { ctx.setShadow(offset: .zero, blur: 36, color: glow) }
    ctx.addPath(path); ctx.setFillColor(color); ctx.fillPath()
    ctx.restoreGState()
}
// 屏幕中央的白色闪光
sparkle(center: CGPoint(x: scr.midX, y: scr.midY), r: 112, color: c(0xFFFFFF), glow: c(0xFFFFFF, 0.45))
// 右上角的小蓝色闪光
sparkle(center: CGPoint(x: 770, y: 812), r: 50, color: c(0x2F7CF6))

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
