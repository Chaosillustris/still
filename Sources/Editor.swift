import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Пропорции рамки обрезки. Для вертикального снимка берутся «стоя» (2:3 вместо 3:2).
enum CropRatio: String, CaseIterable, Identifiable {
    case free, square, r45, r32, r169
    var id: String { rawValue }
    var title: String {
        switch self {
        case .free: "Свободно"
        case .square: "1:1"
        case .r45: "4:5"
        case .r32: "3:2"
        case .r169: "16:9"
        }
    }
    /// ширина/высота в пикселях
    func value(for size: CGSize) -> CGFloat? {
        let portrait = size.height > size.width
        switch self {
        case .free: return nil
        case .square: return 1
        case .r45: return portrait ? 4.0 / 5 : 5.0 / 4
        case .r32: return portrait ? 2.0 / 3 : 3.0 / 2
        case .r169: return portrait ? 9.0 / 16 : 16.0 / 9
        }
    }
}

@MainActor
final class EditorModel: ObservableObject {
    static let full = CGRect(x: 0, y: 0, width: 1, height: 1)

    let item: MediaItem
    let canReplace: Bool                       // формат можно перезаписать (RAW — только копия в JPEG)
    @Published var turns = 0 { didSet { rebuild() } }
    @Published var crop = EditorModel.full     // в долях повернутого снимка, начало — левый верхний угол
    @Published var ratio: CropRatio = .free { didSet { applyRatio() } }
    @Published private(set) var preview: NSImage?
    @Published var saving = false
    private var base: CGImage?
    private let pixel: CGSize

    var rotatedPixel: CGSize { turns % 2 == 0 ? pixel : CGSize(width: pixel.height, height: pixel.width) }
    var changed: Bool { turns % 4 != 0 || crop != Self.full }

    init(item: MediaItem) {
        self.item = item
        pixel = Loader.imageInfo(item.url).pixels ?? CGSize(width: 1, height: 1)
        canReplace = PhotoEdit.writableType(for: item.url) != nil
        Task { @MainActor in
            guard let img = await Loader.full(item),
                  let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
            base = cg
            rebuild()
        }
    }

    func rotate(_ d: Int) { turns = ((turns + d) % 4 + 4) % 4 }

    func reset() {
        ratio = .free
        turns = 0
        crop = Self.full
    }

    private func rebuild() {
        guard let base, let r = PhotoEdit.rotate(base, turns) else { return }
        preview = NSImage(cgImage: r, size: NSSize(width: r.width, height: r.height))
        crop = Self.full
        applyRatio()
    }

    private func applyRatio() {
        guard let r = ratio.value(for: rotatedPixel) else { return }
        let W = rotatedPixel.width, H = rotatedPixel.height
        var w: CGFloat = 1, h = W / (H * r)
        if h > 1 { h = 1; w = H * r / W }
        crop = CGRect(x: (1 - w) / 2, y: (1 - h) / 2, width: w, height: h)
    }

    /// Перетаскивание угла: corner.x/y — 0 левый/верхний, 1 правый/нижний.
    func dragCorner(_ corner: CGPoint, from s: CGRect, by d: CGSize) {
        let minSide: CGFloat = 0.04
        let ax = corner.x == 0 ? s.maxX : s.minX
        let ay = corner.y == 0 ? s.maxY : s.minY
        let px = min(max((corner.x == 0 ? s.minX : s.maxX) + d.width, 0), 1)
        let py = min(max((corner.y == 0 ? s.minY : s.maxY) + d.height, 0), 1)
        var w = max(abs(px - ax), minSide), h = max(abs(py - ay), minSide)
        let availW = corner.x == 0 ? ax : 1 - ax
        let availH = corner.y == 0 ? ay : 1 - ay
        if let r = ratio.value(for: rotatedPixel) {
            let k = rotatedPixel.width / (rotatedPixel.height * r)   // h = w * k
            h = w * k
            if h > availH { h = availH; w = h / k }
            if w > availW { w = availW; h = w * k }
        } else {
            w = min(w, availW); h = min(h, availH)
        }
        crop = CGRect(x: corner.x == 0 ? ax - w : ax, y: corner.y == 0 ? ay - h : ay, width: w, height: h)
    }

    func move(from s: CGRect, by d: CGSize) {
        crop = CGRect(x: min(max(s.minX + d.width, 0), 1 - s.width),
                      y: min(max(s.minY + d.height, 0), 1 - s.height),
                      width: s.width, height: s.height)
    }
}

/// Рендер и запись правки в полном разрешении (с сохранением EXIF).
enum PhotoEdit {
    nonisolated static func writableType(for url: URL) -> CFString? {
        guard !Formats.raw.contains(url.pathExtension.lowercased()),
              url.pathExtension.lowercased() != "gif",
              let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(src) else { return nil }
        let ok = (CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []).contains(type as String)
        return ok ? type : nil
    }

    nonisolated static func rotate(_ img: CGImage, _ turns: Int) -> CGImage? {
        let t = ((turns % 4) + 4) % 4
        if t == 0 { return img }
        let w = img.width, h = img.height
        let (nw, nh) = t % 2 == 0 ? (w, h) : (h, w)
        let cs = img.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: nw, height: nh, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                ?? CGContext(data: nil, width: nw, height: nh, bitsPerComponent: 8, bytesPerRow: 0,
                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        // поворот по часовой стрелке на t × 90°
        ctx.translateBy(x: CGFloat(nw) / 2, y: CGFloat(nh) / 2)
        ctx.rotate(by: -CGFloat(t) * .pi / 2)
        ctx.draw(img, in: CGRect(x: -CGFloat(w) / 2, y: -CGFloat(h) / 2, width: CGFloat(w), height: CGFloat(h)))
        return ctx.makeImage()
    }

    /// Возвращает nil при успехе или текст ошибки.
    nonisolated static func render(src: URL, turns: Int, crop: CGRect, to dest: URL, type: CFString) -> String? {
        guard let source = CGImageSourceCreateWithURL(src as CFURL, nil) else { return "не читается файл" }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let pw = props[kCGImagePropertyPixelWidth] as? Int ?? 8000
        let ph = props[kCGImagePropertyPixelHeight] as? Int ?? 8000
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(pw, ph),
        ]
        guard let full = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary),
              let rot = rotate(full, turns) else { return "не получилось прочитать снимок" }
        let W = CGFloat(rot.width), H = CGFloat(rot.height)
        let rect = CGRect(x: crop.minX * W, y: crop.minY * H, width: crop.width * W, height: crop.height * H).integral
            .intersection(CGRect(x: 0, y: 0, width: W, height: H))
        guard let out = rot.cropping(to: rect) else { return "не получилось обрезать" }

        var meta = props
        meta[kCGImagePropertyOrientation] = 1
        if var tiff = meta[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            meta[kCGImagePropertyTIFFDictionary] = tiff
        }
        if var exif = meta[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            exif[kCGImagePropertyExifPixelXDimension] = out.width
            exif[kCGImagePropertyExifPixelYDimension] = out.height
            meta[kCGImagePropertyExifDictionary] = exif
        }
        meta.removeValue(forKey: kCGImagePropertyPixelWidth)
        meta.removeValue(forKey: kCGImagePropertyPixelHeight)
        meta[kCGImageDestinationLossyCompressionQuality] = 0.93

        guard let d = CGImageDestinationCreateWithURL(dest as CFURL, type, 1, nil) else { return "нельзя записать" }
        CGImageDestinationAddImage(d, out, meta as CFDictionary)
        return CGImageDestinationFinalize(d) ? nil : "не получилось записать"
    }
}

extension Library {
    func beginEdit() {
        guard let it = current else { return }
        if it.isVideo || it.url.pathExtension.lowercased() == "gif" { flash("Видео и GIF не редактируются"); return }
        mode = .viewer
        editor = EditorModel(item: it)
    }

    func cancelEdit() { editor = nil }

    func saveEdit(copy asCopy: Bool) {
        guard let ed = editor, !ed.saving else { return }
        if !ed.changed { editor = nil; return }
        let src = ed.item.url
        let replaceType = PhotoEdit.writableType(for: src)
        let copy = asCopy || replaceType == nil
        let type = replaceType ?? UTType.jpeg.identifier as CFString
        let ext = replaceType == nil ? "jpg" : src.pathExtension
        let dir = src.deletingLastPathComponent()
        let target: URL = copy
            ? uniqueDestination(dir.appendingPathComponent(src.deletingPathExtension().lastPathComponent + " (правка)")
                .appendingPathExtension(ext))
            : dir.appendingPathComponent(".still-edit-\(UUID().uuidString)").appendingPathExtension(ext)
        let turns = ed.turns, crop = ed.crop
        var tags = (try? src.resourceValues(forKeys: [.tagNamesKey]))?.tagNames ?? []
        ed.saving = true
        Task { @MainActor in
            let err = await Task.detached(priority: .userInitiated) {
                PhotoEdit.render(src: src, turns: turns, crop: crop, to: target, type: type)
            }.value
            ed.saving = false
            if let err { try? FileManager.default.removeItem(at: target); flash("Не сохранилось: \(err)"); return }
            if copy {
                if !tags.isEmpty { try? (target as NSURL).setResourceValue(tags, forKey: .tagNamesKey) }
                editor = nil
                reload(keep: target)
                flash("Сохранена копия «\(target.lastPathComponent)»")
                return
            }
            // замена: оригинал — в Корзину (вернуть можно ⌘Z), правка — на его место
            var trashed: NSURL?
            do {
                try FileManager.default.trashItem(at: src, resultingItemURL: &trashed)
                try FileManager.default.moveItem(at: target, to: src)
            } catch {
                try? FileManager.default.removeItem(at: target)
                flash("Не получилось заменить файл")
                return
            }
            tags.removeAll { $0.isEmpty }
            if !tags.isEmpty { try? (src as NSURL).setResourceValue(tags, forKey: .tagNamesKey) }
            if let t = trashed as URL? { pushUndo(UndoOp(from: src, to: t, wasAdded: false, trashed: true, replaced: true)) }
            Loader.forget(src)
            editRevision += 1
            editor = nil
            reload(keep: src)
            flash("Сохранено · оригинал в Корзине, ⌘Z — вернуть")
        }
    }
}

// MARK: экран правки

struct EditorScreen: View {
    @EnvironmentObject var lib: Library
    @ObservedObject var ed: EditorModel

    var body: some View {
        let t = lib.theme
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button("Отмена") { lib.cancelEdit() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(t.text.opacity(0.85))
                    .help("Выйти без изменений  esc")
                Spacer()
                Text(ed.item.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                Spacer()
                if ed.saving { ProgressView().controlSize(.small) }
                Button(ed.canReplace ? "Сохранить копию" : "Сохранить копию (JPEG)") { lib.saveEdit(copy: true) }
                    .buttonStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(t.text.opacity(ed.changed ? 0.85 : 0.35))
                    .disabled(!ed.changed || ed.saving)
                    .help("Оригинал останется как был, рядом появится новый файл")
                if ed.canReplace {
                    Button { lib.saveEdit(copy: false) } label: {
                        Text("Сохранить").font(.system(size: 12.5, weight: .semibold))
                            .padding(.horizontal, 12).frame(height: 26)
                            .background(RoundedRectangle(cornerRadius: 6).fill(t.text.opacity(ed.changed ? 0.14 : 0.05)))
                    }
                    .buttonStyle(.plain)
                    .disabled(!ed.changed || ed.saving)
                    .help("Заменить файл. Оригинал уйдёт в Корзину — вернуть можно ⌘Z  ↩")
                }
            }
            .padding(.leading, 84).padding(.trailing, 18)
            .frame(height: 52)

            GeometryReader { geo in
                let area = geo.size
                let px = ed.rotatedPixel
                let s = min(area.width / max(px.width, 1), area.height / max(px.height, 1))
                let size = CGSize(width: px.width * s, height: px.height * s)
                let frame = CGRect(x: (area.width - size.width) / 2, y: (area.height - size.height) / 2,
                                   width: size.width, height: size.height)
                ZStack(alignment: .topLeading) {
                    if let p = ed.preview {
                        Image(nsImage: p).resizable().interpolation(.high)
                            .frame(width: frame.width, height: frame.height)
                            .position(x: frame.midX, y: frame.midY)
                        CropOverlay(ed: ed, frame: frame)
                    } else {
                        ProgressView().position(x: area.width / 2, y: area.height / 2)
                    }
                }
            }
            .padding(.horizontal, 40).padding(.vertical, 18)

            HStack(spacing: 4) {
                IconButton(icon: "rotate.left", help: "Повернуть влево", theme: t) { ed.rotate(-1) }
                IconButton(icon: "rotate.right", help: "Повернуть вправо  R", theme: t) { ed.rotate(1) }
                Rectangle().fill(t.text.opacity(0.12)).frame(width: 1, height: 18).padding(.horizontal, 10)
                ForEach(CropRatio.allCases) { r in
                    Button { ed.ratio = r } label: {
                        Text(r.title).font(.system(size: 12, weight: ed.ratio == r ? .semibold : .regular))
                            .foregroundStyle(ed.ratio == r ? t.text : t.secondary)
                            .padding(.horizontal, 10).frame(height: 26)
                            .background(RoundedRectangle(cornerRadius: 6).fill(t.text.opacity(ed.ratio == r ? 0.1 : 0)))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Rectangle().fill(t.text.opacity(0.12)).frame(width: 1, height: 18).padding(.horizontal, 10)
                Button("Сбросить") { ed.reset() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(t.secondary.opacity(ed.changed ? 1 : 0.4))
                    .disabled(!ed.changed)
            }
            .frame(height: 52)
        }
        .background(t.viewer)
    }
}

struct CropOverlay: View {
    @ObservedObject var ed: EditorModel
    let frame: CGRect
    private let _start = State<CGRect?>(initialValue: nil)
    private var start: CGRect? { get { _start.wrappedValue } nonmutating set { _start.wrappedValue = newValue } }

    private var rect: CGRect {
        CGRect(x: frame.minX + ed.crop.minX * frame.width, y: frame.minY + ed.crop.minY * frame.height,
               width: ed.crop.width * frame.width, height: ed.crop.height * frame.height)
    }

    private func norm(_ t: CGSize) -> CGSize { CGSize(width: t.width / frame.width, height: t.height / frame.height) }

    var body: some View {
        let r = rect
        ZStack(alignment: .topLeading) {
            Path { p in p.addRect(frame); p.addRect(r) }
                .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
                .allowsHitTesting(false)
            Path { p in
                for i in 1...2 {
                    let x = r.minX + r.width * CGFloat(i) / 3, y = r.minY + r.height * CGFloat(i) / 3
                    p.move(to: CGPoint(x: x, y: r.minY)); p.addLine(to: CGPoint(x: x, y: r.maxY))
                    p.move(to: CGPoint(x: r.minX, y: y)); p.addLine(to: CGPoint(x: r.maxX, y: y))
                }
            }
            .stroke(Color.white.opacity(0.45), lineWidth: 0.5)
            .shadow(color: .black.opacity(0.35), radius: 0.5)
            .allowsHitTesting(false)
            // белая линия с тёмной обводкой — видна и на белом, и на тёмном снимке
            Rectangle().path(in: r).stroke(Color.black.opacity(0.45), lineWidth: 3).allowsHitTesting(false)
            Rectangle().path(in: r).stroke(Color.white.opacity(0.95), lineWidth: 1).allowsHitTesting(false)

            Rectangle().fill(Color.white.opacity(0.001))
                .frame(width: r.width, height: r.height)
                .position(x: r.midX, y: r.midY)
                .onHover { $0 ? NSCursor.openHand.push() : NSCursor.pop() }
                .gesture(DragGesture(minimumDistance: 1)
                    .onChanged { v in
                        if start == nil { start = ed.crop }
                        if let s = start { ed.move(from: s, by: norm(v.translation)) }
                    }
                    .onEnded { _ in start = nil })

            ForEach(0..<4, id: \.self) { i in
                let c = CGPoint(x: i % 2 == 0 ? 0 : 1, y: i < 2 ? 0 : 1)
                CornerHandle(corner: c)
                    .position(x: c.x == 0 ? r.minX : r.maxX, y: c.y == 0 ? r.minY : r.maxY)
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            if start == nil { start = ed.crop }
                            if let s = start { ed.dragCorner(c, from: s, by: norm(v.translation)) }
                        }
                        .onEnded { _ in start = nil })
            }
        }
    }
}

struct CornerHandle: View {
    let corner: CGPoint
    var body: some View {
        // уголок «Г» белой линией + большая невидимая зона захвата
        Path { p in
            let L: CGFloat = 16
            let sx: CGFloat = corner.x == 0 ? 1 : -1, sy: CGFloat = corner.y == 0 ? 1 : -1
            p.move(to: CGPoint(x: 22 + sx * L, y: 22))
            p.addLine(to: CGPoint(x: 22, y: 22))
            p.addLine(to: CGPoint(x: 22, y: 22 + sy * L))
        }
        .stroke(Color.white, style: StrokeStyle(lineWidth: 3, lineCap: .square))
        .shadow(color: .black.opacity(0.7), radius: 1.5)
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }
}
