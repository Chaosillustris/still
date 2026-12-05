import Foundation
import AppKit
import ImageIO
import AVFoundation

enum MediaKind { case image, video }

enum Formats {
    static let raw: Set<String> = ["dng", "cr2", "cr3", "crw", "nef", "nrw", "arw", "srf", "sr2", "raf", "orf",
                                   "rw2", "raw", "pef", "srw", "3fr", "erf", "mos", "mrw", "x3f", "iiq", "rwl"]
    static let image: Set<String> = Set(["jpg", "jpeg", "jpe", "png", "heic", "heif", "hif", "tif", "tiff", "gif",
                                     "webp", "bmp", "avif", "jxl", "psd"]).union(raw)
    static let video: Set<String> = ["mov", "mp4", "m4v", "3gp"]

    static func kind(_ url: URL) -> MediaKind? {
        let e = url.pathExtension.lowercased()
        if image.contains(e) { return .image }
        if video.contains(e) { return .video }
        return nil
    }

    static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }
}

func samePath(_ a: URL, _ b: URL) -> Bool {
    a.standardizedFileURL.path == b.standardizedFileURL.path
}

struct MediaItem: Identifiable, Hashable {
    var url: URL
    let isVideo: Bool
    var date: Date
    var size: Int64
    var marked: Bool
    var modified: Date = .distantPast
    var id: URL { url }
    /// меняется, когда файл перезаписан (после правки) — чтобы обновить миниатюру
    var version: String { "\(url.path)|\(modified.timeIntervalSince1970)|\(size)" }
    var name: String { url.lastPathComponent }

    init?(url raw: URL) {
        let url = raw.standardizedFileURL
        guard let kind = Formats.kind(url) else { return nil }
        var u = url
        u.removeAllCachedResourceValues()
        guard let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey,
                                                       .tagNamesKey, .fileSizeKey, .isRegularFileKey]),
              v.isRegularFile == true else { return nil }
        self.url = url
        isVideo = kind == .video
        let dates = [v.contentModificationDate, v.creationDate].compactMap { $0 }
        date = dates.min() ?? .distantPast
        modified = v.contentModificationDate ?? .distantPast
        size = Int64(v.fileSize ?? 0)
        marked = v.tagNames?.contains(Tags.mark) ?? false
    }
}

/// Отметки хранятся как тег Finder — видны и в Finder, и переживают переезд файла.
enum Tags {
    static let mark = "Отмечено"

    static func set(_ on: Bool, _ url: URL) throws {
        var u = url
        u.removeAllCachedResourceValues()
        var tags = (try? u.resourceValues(forKeys: [.tagNamesKey]))?.tagNames ?? []
        if on { if !tags.contains(mark) { tags.append(mark) } } else { tags.removeAll { $0 == mark } }
        try (url as NSURL).setResourceValue(tags, forKey: .tagNamesKey)
    }
}

struct PhotoInfo {
    var date: Date?
    var camera: String?
    var lens: String?
    var exposure: [String] = []
    var pixels: CGSize?
    var duration: Double?
}

enum Loader {
    static let thumbs: NSCache<NSURL, NSImage> = { let c = NSCache<NSURL, NSImage>(); c.countLimit = 2500; return c }()
    static let fulls: NSCache<NSURL, NSImage> = { let c = NSCache<NSURL, NSImage>(); c.countLimit = 8; return c }()

    static func forget(_ url: URL) {
        thumbs.removeObject(forKey: url as NSURL)
        fulls.removeObject(forKey: url as NSURL)
        folderPreviews.removeAllObjects()
    }

    static func cachedThumb(_ url: URL) -> NSImage? { thumbs.object(forKey: url as NSURL) }
    static func cachedFull(_ url: URL) -> NSImage? { fulls.object(forKey: url as NSURL) }

    static func thumb(_ item: MediaItem) async -> NSImage? {
        if let c = cachedThumb(item.url) { return c }
        let url = item.url, video = item.isVideo
        let img = await Task.detached(priority: .userInitiated) { () -> NSImage? in
            video ? await videoFrame(url, 640) : decode(url, 640)
        }.value
        if let img { thumbs.setObject(img, forKey: url as NSURL) }
        return img
    }

    static func full(_ item: MediaItem) async -> NSImage? {
        if let c = cachedFull(item.url) { return c }
        let url = item.url
        let img = await Task.detached(priority: .userInitiated) { () -> NSImage? in
            if url.pathExtension.lowercased() == "gif" { return NSImage(contentsOf: url) } // анимация
            return decode(url, 6400)
        }.value
        if let img { fulls.setObject(img, forKey: url as NSURL) }
        return img
    }

    static func preload(_ item: MediaItem) {
        guard !item.isVideo, cachedFull(item.url) == nil else { return }
        Task.detached(priority: .utility) { _ = await full(item) }
    }

    nonisolated static func decode(_ url: URL, _ px: Int) -> NSImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: px,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    nonisolated static func videoFrame(_ url: URL, _ px: CGFloat) async -> NSImage? {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: px, height: px)
        guard let r = try? await gen.image(at: CMTime(seconds: 0.3, preferredTimescale: 600)) else { return nil }
        return NSImage(cgImage: r.image, size: NSSize(width: r.image.width, height: r.image.height))
    }

    static let folderPreviews = NSCache<NSURL, NSImage>()

    /// Обложка вложенной папки: первое фото в ней (или на уровень глубже).
    static func folderPreview(_ dir: URL) async -> NSImage? {
        if let c = folderPreviews.object(forKey: dir as NSURL) { return c }
        let item = await Task.detached(priority: .utility) { () -> MediaItem? in
            let fm = FileManager.default
            func list(_ u: URL) -> [URL] {
                ((try? fm.contentsOfDirectory(at: u, includingPropertiesForKeys: [.isDirectoryKey],
                                              options: [.skipsHiddenFiles])) ?? [])
                    .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            }
            let top = list(dir)
            if let f = top.first(where: { Formats.kind($0) == .image }) { return MediaItem(url: f) }
            for sub in top where Formats.isDirectory(sub) {
                if let f = list(sub).first(where: { Formats.kind($0) == .image }) { return MediaItem(url: f) }
            }
            return nil
        }.value
        guard let item, let img = await thumb(item) else { return nil }
        folderPreviews.setObject(img, forKey: dir as NSURL)
        return img
    }

    // MARK: сведения

    static func info(_ item: MediaItem) async -> PhotoInfo {
        let url = item.url
        if item.isVideo { return await videoInfo(url) }
        return await Task.detached(priority: .utility) { imageInfo(url) }.value
    }

    nonisolated static func imageInfo(_ url: URL) -> PhotoInfo {
        var info = PhotoInfo()
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return info }
        let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]

        if let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int {
            let o = p[kCGImagePropertyOrientation] as? Int ?? 1
            info.pixels = o >= 5 ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
        }
        if let s = exif[kCGImagePropertyExifDateTimeOriginal] as? String { info.date = exifDate.date(from: s) }

        let make = (tiff[kCGImagePropertyTIFFMake] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let model = (tiff[kCGImagePropertyTIFFModel] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !model.isEmpty {
            let brand = make?.split(separator: " ").first.map { String($0).lowercased() } ?? ""
            info.camera = (make != nil && !brand.isEmpty && !model.lowercased().contains(brand)) ? "\(make!) \(model)" : model
        }
        if let lens = exif[kCGImagePropertyExifLensModel] as? String, !lens.isEmpty { info.lens = lens }

        if let f = exif[kCGImagePropertyExifFNumber] as? Double { info.exposure.append("ƒ/" + trim(f)) }
        if let t = exif[kCGImagePropertyExifExposureTime] as? Double, t > 0 {
            info.exposure.append(t >= 1 ? trim(t) + " с" : "1/\(Int((1 / t).rounded()))")
        }
        if let iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first { info.exposure.append("ISO \(iso)") }
        if let mm = exif[kCGImagePropertyExifFocalLenIn35mmFilm] as? Int, mm > 0 { info.exposure.append("\(mm) мм") }
        else if let mm = exif[kCGImagePropertyExifFocalLength] as? Double { info.exposure.append(trim(mm) + " мм") }
        return info
    }

    static func videoInfo(_ url: URL) async -> PhotoInfo {
        var info = PhotoInfo()
        let asset = AVURLAsset(url: url)
        if let d = try? await asset.load(.duration), d.seconds.isFinite { info.duration = d.seconds }
        if let track = try? await asset.loadTracks(withMediaType: .video).first,
           let (size, tf) = try? await track.load(.naturalSize, .preferredTransform) {
            let r = CGRect(origin: .zero, size: size).applying(tf)
            info.pixels = CGSize(width: abs(r.width), height: abs(r.height))
        }
        if let meta = try? await asset.load(.creationDate), let date = try? await meta.load(.dateValue) {
            info.date = date
        }
        return info
    }

    nonisolated static func trim(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v).replacingOccurrences(of: ".", with: ",")
    }

    nonisolated static let exifDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return f
    }()

    static let humanDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d MMMM yyyy, HH:mm"
        return f
    }()

    static func parts(_ i: PhotoInfo, _ item: MediaItem) -> [String] {
        var a: [String] = [humanDate.string(from: i.date ?? item.date)]
        if let c = i.camera { a.append(c) }
        if !i.exposure.isEmpty { a.append(i.exposure.joined(separator: "   ")) }
        if let px = i.pixels { a.append("\(Int(px.width)) × \(Int(px.height))") }
        if let d = i.duration {
            let s = Int(d.rounded())
            a.append(String(format: "%d:%02d", s / 60, s % 60))
        }
        a.append(ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))
        if let l = i.lens, i.camera == nil || !l.contains(i.camera!) { a.append(l) }
        return a
    }
}
