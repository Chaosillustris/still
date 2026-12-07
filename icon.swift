// swift icon.swift out.png — рисует иконку 1024×1024: чёрно-белая — светлая бумага с зерном, тёмная «карточка» с солнцем и горизонтом.
import AppKit

let S: CGFloat = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
// все цвета переводятся в серый (иконка чёрно-белая)
func c(_ h: UInt32, _ a: CGFloat = 1) -> CGColor {
    let r = CGFloat((h >> 16) & 255) / 255, g = CGFloat((h >> 8) & 255) / 255, b = CGFloat(h & 255) / 255
    let y = 0.2126 * r + 0.7152 * g + 0.0722 * b
    return CGColor(srgbRed: y, green: y, blue: y, alpha: a)
}

// подложка (macOS-сетка: 824 в 1024)
let inset: CGFloat = 100
let base = CGRect(x: inset, y: inset, width: S - 2 * inset, height: S - 2 * inset)
let basePath = CGPath(roundedRect: base, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 30, color: c(0x000000, 0.28))
ctx.addPath(basePath); ctx.setFillColor(c(0xEFE9DE)); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(basePath); ctx.clip()
let g = CGGradient(colorsSpace: cs, colors: [c(0xF5F0E7), c(0xE4DCCD)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: S - inset), end: CGPoint(x: 0, y: inset), options: [])

// карточка-фото
let card = CGRect(x: 262, y: 300, width: 500, height: 430)
let cardPath = CGPath(roundedRect: card, cornerWidth: 26, cornerHeight: 26, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 34, color: c(0x3A3024, 0.28))
ctx.addPath(cardPath); ctx.setFillColor(c(0x2B2926)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(cardPath); ctx.clip()
let sky = CGGradient(colorsSpace: cs, colors: [c(0x3A3631), c(0x23211E)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: card.maxY), end: CGPoint(x: 0, y: card.minY), options: [])
// солнце
ctx.setFillColor(c(0xE9DFCF)); ctx.fillEllipse(in: CGRect(x: 555, y: 560, width: 96, height: 96))
// холмы
ctx.setFillColor(c(0x6E665C))
ctx.move(to: CGPoint(x: card.minX, y: 420))
ctx.addCurve(to: CGPoint(x: 560, y: 470), control1: CGPoint(x: 360, y: 500), control2: CGPoint(x: 470, y: 500))
ctx.addCurve(to: CGPoint(x: card.maxX, y: 410), control1: CGPoint(x: 640, y: 440), control2: CGPoint(x: 700, y: 400))
ctx.addLine(to: CGPoint(x: card.maxX, y: card.minY)); ctx.addLine(to: CGPoint(x: card.minX, y: card.minY)); ctx.fillPath()
ctx.setFillColor(c(0x9C9387))
ctx.move(to: CGPoint(x: card.minX, y: 360))
ctx.addCurve(to: CGPoint(x: card.maxX, y: 380), control1: CGPoint(x: 420, y: 420), control2: CGPoint(x: 600, y: 330))
ctx.addLine(to: CGPoint(x: card.maxX, y: card.minY)); ctx.addLine(to: CGPoint(x: card.minX, y: card.minY)); ctx.fillPath()
ctx.restoreGState()

// зерно поверх всего
var rng = SystemRandomNumberGenerator()
for _ in 0..<90000 {
    let x = CGFloat.random(in: base.minX...base.maxX, using: &rng)
    let y = CGFloat.random(in: base.minY...base.maxY, using: &rng)
    let v = CGFloat.random(in: 0...1, using: &rng)
    ctx.setFillColor(v > 0.5 ? c(0xFFFFFF, 0.10) : c(0x3A3024, 0.07))
    ctx.fill(CGRect(x: x, y: y, width: 1.6, height: 1.6))
}
ctx.restoreGState()

let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
