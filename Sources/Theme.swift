import SwiftUI
import AppKit

struct Theme: Identifiable, Equatable {
    let id: String
    let name: String
    let bg: Color        // фон сетки
    let sidebar: Color   // боковая панель
    let surface: Color   // плитки, всплывашки
    let text: Color
    let secondary: Color
    let accent: Color    // рамка выбора
    let viewer: Color    // фон просмотра
    let dark: Bool

    // тёмные — от самой тёмной к светлее, светлые — от серой к самой светлой; все почти без цвета
    static let all: [Theme] = [
        Theme(id: "coal", name: "Уголь",
              bg: Color(hex: 0x0D0D0D), sidebar: Color(hex: 0x090909), surface: Color(hex: 0x1A1A1A),
              text: Color(hex: 0xDCDCDA), secondary: Color(hex: 0x74736F), accent: Color(hex: 0xBDBBB6),
              viewer: Color(hex: 0x000000), dark: true),
        Theme(id: "night", name: "Ночь",
              bg: Color(hex: 0x141518), sidebar: Color(hex: 0x101114), surface: Color(hex: 0x202226),
              text: Color(hex: 0xD5D7DA), secondary: Color(hex: 0x6E7176), accent: Color(hex: 0xB3B6BB),
              viewer: Color(hex: 0x0A0B0C), dark: true),
        Theme(id: "graphite", name: "Графит",
              bg: Color(hex: 0x1D1D1E), sidebar: Color(hex: 0x181819), surface: Color(hex: 0x2A2A2B),
              text: Color(hex: 0xE9E7E3), secondary: Color(hex: 0x8D8B87), accent: Color(hex: 0xD4D0C8),
              viewer: Color(hex: 0x121212), dark: true),
        Theme(id: "stone", name: "Камень",
              bg: Color(hex: 0x2A2825), sidebar: Color(hex: 0x24221F), surface: Color(hex: 0x36332F),
              text: Color(hex: 0xEDE8E0), secondary: Color(hex: 0x9A948B), accent: Color(hex: 0xD9CFC0),
              viewer: Color(hex: 0x1E1C1A), dark: true),
        Theme(id: "dusk", name: "Сумерки",
              bg: Color(hex: 0x353535), sidebar: Color(hex: 0x2E2E2E), surface: Color(hex: 0x424242),
              text: Color(hex: 0xEDECE9), secondary: Color(hex: 0xA09F9B), accent: Color(hex: 0xE2E0DB),
              viewer: Color(hex: 0x282828), dark: true),
        Theme(id: "ash", name: "Пепел",
              bg: Color(hex: 0xD3D3D0), sidebar: Color(hex: 0xC9C9C6), surface: Color(hex: 0xBEBEBB),
              text: Color(hex: 0x222221), secondary: Color(hex: 0x62615E), accent: Color(hex: 0x2C2C2B),
              viewer: Color(hex: 0xCECECB), dark: false),
        Theme(id: "fog", name: "Туман",
              bg: Color(hex: 0xEDEDEB), sidebar: Color(hex: 0xE3E3E0), surface: Color(hex: 0xD9D9D6),
              text: Color(hex: 0x262624), secondary: Color(hex: 0x7C7B77), accent: Color(hex: 0x3B3B39),
              viewer: Color(hex: 0xE9E9E7), dark: false),
        Theme(id: "paper", name: "Бумага",
              bg: Color(hex: 0xF4F0E8), sidebar: Color(hex: 0xEBE5DA), surface: Color(hex: 0xE2DBCE),
              text: Color(hex: 0x2E2A24), secondary: Color(hex: 0x8B8376), accent: Color(hex: 0x4A4238),
              viewer: Color(hex: 0xF1ECE3), dark: false),
        Theme(id: "day", name: "День",
              bg: Color(hex: 0xFAFAF9), sidebar: Color(hex: 0xF0F0EE), surface: Color(hex: 0xE6E6E4),
              text: Color(hex: 0x1E1E1D), secondary: Color(hex: 0x82817D), accent: Color(hex: 0x30302F),
              viewer: Color(hex: 0xF8F8F7), dark: false),
    ]

    static func by(_ id: String) -> Theme { all.first { $0.id == id } ?? all.first { $0.id == "graphite" }! }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

/// Едва заметное зерно для «бумажных» поверхностей интерфейса (не для фото).
enum Grain {
    static let image: NSImage = {
        let n = 180
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n,
                                   bitsPerSample: 8, samplesPerPixel: 1, hasAlpha: false,
                                   isPlanar: false, colorSpaceName: .deviceWhite,
                                   bytesPerRow: n, bitsPerPixel: 8)!
        let p = rep.bitmapData!
        for i in 0..<(n * n) { p[i] = UInt8.random(in: 0...255) }
        let img = NSImage(size: NSSize(width: n, height: n))
        img.addRepresentation(rep)
        return img
    }()
}

struct GrainOverlay: View {
    var opacity: Double = 0.045
    var body: some View {
        Image(nsImage: Grain.image)
            .resizable(resizingMode: .tile)
            .blendMode(.overlay)
            .opacity(opacity)
            .allowsHitTesting(false)
    }
}
