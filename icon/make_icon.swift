// 生成 Crisp 的 App 图标（1024×1024 PNG）
// 图案：深色圆角方块里一台显示器，屏幕左半是粗大的像素块（模糊），右半是细密的像素（清晰），右上角一颗闪光。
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

// 1. 圆角方块底板（macOS 图标网格：四周留 100px 边距）
let inset: CGFloat = 100
let body = CGRect(x: inset, y: inset, width: S - 2 * inset, height: S - 2 * inset)
let bodyPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: c(0x000000, 0.35))
ctx.addPath(bodyPath); ctx.setFillColor(c(0x111827)); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(bodyPath); ctx.clip()
let bg = CGGradient(colorsSpace: space, colors: [c(0x0B1530), c(0x1E1B4B), c(0x312E81)] as CFArray,
                    locations: [0, 0.55, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: body.minX, y: body.minY),
                       end: CGPoint(x: body.maxX, y: body.maxY), options: [])
// 顶部柔光
let glow = CGGradient(colorsSpace: space, colors: [c(0x818CF8, 0.35), c(0x818CF8, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: S * 0.7, y: S * 0.82), startRadius: 0,
                       endCenter: CGPoint(x: S * 0.7, y: S * 0.82), endRadius: 520, options: [])
ctx.restoreGState()

// 2. 显示器外框
let mon = CGRect(x: 205, y: 365, width: 614, height: 400)
let monPath = CGPath(roundedRect: mon, cornerWidth: 42, cornerHeight: 42, transform: nil)
ctx.addPath(monPath); ctx.setFillColor(c(0xE5E7EB)); ctx.fillPath()

// 支架
ctx.setFillColor(c(0xCBD5E1))
ctx.fill(CGRect(x: 472, y: 290, width: 80, height: 78))
let base = CGPath(roundedRect: CGRect(x: 382, y: 262, width: 260, height: 36), cornerWidth: 18, cornerHeight: 18, transform: nil)
ctx.addPath(base); ctx.setFillColor(c(0xE5E7EB)); ctx.fillPath()

// 3. 屏幕
let scr = mon.insetBy(dx: 26, dy: 26)
let scrPath = CGPath(roundedRect: scr, cornerWidth: 20, cornerHeight: 20, transform: nil)
ctx.saveGState()
ctx.addPath(scrPath); ctx.clip()
ctx.setFillColor(c(0x0F172A)); ctx.fill(scr)

// 屏幕上的渐变“画面”颜色：从青色到紫色
func pixelColor(_ x: CGFloat, _ y: CGFloat) -> CGColor {
    let t = (x - scr.minX) / scr.width
    let u = (y - scr.minY) / scr.height
    let r = 0.13 + 0.45 * t + 0.10 * u
    let g = 0.83 - 0.45 * t + 0.05 * u
    let b = 0.93 + 0.04 * t
    return CGColor(red: r, green: g, blue: b, alpha: 1)
}
// 一个圆形“画面元素”，用像素块画出来：左边大块（糊），右边小块（清晰）
let circleCenter = CGPoint(x: scr.midX, y: scr.midY)
let radius: CGFloat = 132
func inShape(_ p: CGPoint) -> Bool {
    let dx = p.x - circleCenter.x, dy = p.y - circleCenter.y
    return dx * dx + dy * dy <= radius * radius
}
func drawPixels(from x0: CGFloat, to x1: CGFloat, size: CGFloat, gap: CGFloat) {
    var y = scr.minY
    while y < scr.maxY {
        var x = x0
        while x < x1 {
            let center = CGPoint(x: x + size / 2, y: y + size / 2)
            if inShape(center) {
                ctx.setFillColor(pixelColor(center.x, center.y))
                ctx.fill(CGRect(x: x + gap / 2, y: y + gap / 2, width: size - gap, height: size - gap))
            }
            x += size
        }
        y += size
    }
}
let split = scr.midX
drawPixels(from: scr.minX - 22, to: split, size: 44, gap: 6)
// 右半：直接画平滑的半圆（清晰）
ctx.saveGState()
ctx.clip(to: CGRect(x: split, y: scr.minY, width: scr.maxX - split, height: scr.height))
let smooth = CGGradient(colorsSpace: space, colors: [pixelColor(scr.minX, scr.minY), pixelColor(scr.maxX, scr.maxY)] as CFArray, locations: [0, 1])!
ctx.addEllipse(in: CGRect(x: circleCenter.x - radius, y: circleCenter.y - radius, width: radius * 2, height: radius * 2))
ctx.clip()
ctx.drawLinearGradient(smooth, start: CGPoint(x: scr.minX, y: scr.minY), end: CGPoint(x: scr.maxX, y: scr.maxY), options: [])
ctx.restoreGState()
// 中间分界线
ctx.setFillColor(c(0xFFFFFF, 0.85))
ctx.fill(CGRect(x: split - 3, y: scr.minY, width: 6, height: scr.height))
ctx.restoreGState()

// 4. 右上角闪光（四角星）
func sparkle(center p: CGPoint, r: CGFloat, color: CGColor) {
    let path = CGMutablePath()
    let k: CGFloat = 0.22
    path.move(to: CGPoint(x: p.x, y: p.y + r))
    path.addQuadCurve(to: CGPoint(x: p.x + r, y: p.y), control: CGPoint(x: p.x + r * k, y: p.y + r * k))
    path.addQuadCurve(to: CGPoint(x: p.x, y: p.y - r), control: CGPoint(x: p.x + r * k, y: p.y - r * k))
    path.addQuadCurve(to: CGPoint(x: p.x - r, y: p.y), control: CGPoint(x: p.x - r * k, y: p.y - r * k))
    path.addQuadCurve(to: CGPoint(x: p.x, y: p.y + r), control: CGPoint(x: p.x - r * k, y: p.y + r * k))
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 30, color: c(0xFDE68A, 0.8))
    ctx.addPath(path); ctx.setFillColor(color); ctx.fillPath()
    ctx.restoreGState()
}
sparkle(center: CGPoint(x: 790, y: 770), r: 92, color: c(0xFEF3C7))
sparkle(center: CGPoint(x: 688, y: 838), r: 38, color: c(0xFDE68A))

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
