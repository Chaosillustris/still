import SwiftUI
import AppKit
import AVKit

/// Фото, вписанное в окно; колесо мыши — плавный зум к курсору, щипок — зум, тачпад-свайп — листать,
/// перетаскивание — двигать увеличенное, двойной клик — 100% / вписать.
struct ZoomImage: NSViewRepresentable {
    let item: MediaItem
    var onSwipe: (Int) -> Void

    func makeNSView(context: Context) -> ZoomScrollView {
        let v = ZoomScrollView()
        v.onSwipe = onSwipe
        return v
    }

    func updateNSView(_ v: ZoomScrollView, context: Context) {
        v.onSwipe = onSwipe
        if v.currentVersion != item.version { v.show(item) }
    }
}

final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var r = super.constrainBoundsRect(proposed)
        guard let doc = documentView else { return r }
        let f = doc.frame
        if r.width >= f.width { r.origin.x = (f.width - r.width) / 2 }
        if r.height >= f.height { r.origin.y = (f.height - r.height) / 2 }
        return r
    }
}

final class PanImageView: NSImageView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    var onDoubleClick: ((NSPoint) -> Void)?
    private var startPoint: NSPoint = .zero
    private var startOrigin: NSPoint = .zero

    override func mouseDown(with e: NSEvent) {
        if e.clickCount == 2 {
            onDoubleClick?(convert(e.locationInWindow, from: nil))
            return
        }
        guard let clip = enclosingScrollView?.contentView else { return }
        startPoint = e.locationInWindow
        startOrigin = clip.bounds.origin
    }

    override func mouseDragged(with e: NSEvent) {
        guard let sv = enclosingScrollView, sv.magnification > 1.01 else { return }
        let clip = sv.contentView
        let m = sv.magnification
        let dx = e.locationInWindow.x - startPoint.x, dy = e.locationInWindow.y - startPoint.y
        var r = clip.bounds
        r.origin = NSPoint(x: startOrigin.x - dx / m, y: startOrigin.y - dy / m)
        clip.setBoundsOrigin(clip.constrainBoundsRect(r).origin)
        sv.reflectScrolledClipView(clip)
        NSCursor.closedHand.set()
    }

    override func mouseUp(with e: NSEvent) { NSCursor.arrow.set() }

    /// Правый клик по фото в просмотре.
    override func menu(for event: NSEvent) -> NSMenu? { PanImageView.viewerMenu() }

    @MainActor static func viewerMenu() -> NSMenu? {
        let lib = Library.shared
        guard let item = lib.current else { return nil }
        let m = NSMenu()
        m.addItem(Share.menuItem([item.url]))
        m.addItem(ActionMenuItem("Показать в Finder") { lib.reveal(item.url) })
        m.addItem(ActionMenuItem("Повернуть и обрезать…") { lib.beginEdit() })
        m.addItem(.separator())
        m.addItem(ActionMenuItem(item.marked ? "Снять отметку" : "Отметить") { lib.toggleMark() })
        m.addItem(ActionMenuItem("Переложить в папку…") { lib.moveWithPanel() })
        if !lib.targets.isEmpty {
            let sub = NSMenu()
            for f in lib.targets { sub.addItem(ActionMenuItem(f.lastPathComponent) { lib.move(to: f) }) }
            let mi = NSMenuItem(title: "Переложить в", action: nil, keyEquivalent: "")
            mi.submenu = sub
            m.addItem(mi)
        }
        m.addItem(.separator())
        m.addItem(ActionMenuItem("В корзину") { lib.trash() })
        return m
    }
}

final class ZoomScrollView: NSScrollView {
    let imageView = PanImageView()
    var currentURL: URL?
    var currentVersion: String?
    var onSwipe: ((Int) -> Void)?
    private var pixelSize: CGSize = .zero
    private var loadTask: Task<Void, Never>?

    private var swipeAcc: CGFloat = 0
    private var swipeFired = false

    private var targetMag: CGFloat = 1
    private var anchor: NSPoint = .zero        // точка в координатах фото
    private var anchorOffset: NSPoint = .zero  // где она на экране
    private var timer: Timer?

    init() {
        super.init(frame: .zero)
        contentView = CenteringClipView()
        drawsBackground = false
        contentView.drawsBackground = false
        hasVerticalScroller = false
        hasHorizontalScroller = false
        allowsMagnification = true
        minMagnification = 1
        maxMagnification = 8
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.animates = true
        imageView.isEditable = false
        imageView.onDoubleClick = { [weak self] p in self?.toggleZoom(at: p) }
        documentView = imageView
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ item: MediaItem) {
        currentURL = item.url
        currentVersion = item.version
        loadTask?.cancel()
        stopAnim()
        magnification = 1
        pixelSize = Loader.imageInfo(item.url).pixels ?? .zero
        let quick = Loader.cachedFull(item.url) ?? Loader.cachedThumb(item.url)
        imageView.image = quick
        if pixelSize == .zero, let q = quick { pixelSize = q.size }
        fit()
        if Loader.cachedFull(item.url) != nil { return }
        loadTask = Task { @MainActor [weak self] in
            guard let full = await Loader.full(item) else { return }
            guard let self, !Task.isCancelled, self.currentURL == item.url else { return }
            self.imageView.image = full
            if self.pixelSize == .zero { self.pixelSize = full.size; self.fit() }
        }
    }

    override func layout() {
        super.layout()
        fit()
    }

    private var fitted: NSSize {
        guard pixelSize.width > 0, pixelSize.height > 0, bounds.width > 0 else { return .zero }
        let s = min(bounds.width / pixelSize.width, bounds.height / pixelSize.height, 1.5)
        return NSSize(width: floor(pixelSize.width * s), height: floor(pixelSize.height * s))
    }

    private func fit() {
        let size = fitted
        guard size != .zero else { return }
        if imageView.frame.size != size {
            imageView.frame = NSRect(origin: .zero, size: size)
            reflectScrolledClipView(contentView)
        }
        let scale = window?.backingScaleFactor ?? 2
        maxMagnification = max(4, pixelSize.width / scale / size.width * 3)
    }

    // MARK: зум

    override func scrollWheel(with e: NSEvent) {
        let trackpad = e.hasPreciseScrollingDeltas
        if trackpad && !e.modifierFlags.contains(.command) {
            if magnification > 1.01 { super.scrollWheel(with: e); return }
            if e.phase == .began { swipeAcc = 0; swipeFired = false }
            guard e.momentumPhase.isEmpty else { return }
            swipeAcc += e.scrollingDeltaX
            if !swipeFired && abs(swipeAcc) > 50 {
                swipeFired = true
                onSwipe?(swipeAcc > 0 ? -1 : 1)
            }
            return
        }
        let dy = trackpad ? e.scrollingDeltaY * 0.01 : e.scrollingDeltaY * 0.12
        guard dy != 0 else { return }
        let base = timer != nil ? targetMag : magnification
        zoom(to: base * exp(dy), at: contentView.convert(e.locationInWindow, from: nil))
    }

    override func magnify(with e: NSEvent) {
        stopAnim()
        super.magnify(with: e)
    }

    private func toggleZoom(at p: NSPoint) {
        if magnification > 1.05 { zoom(to: 1, at: p); return }
        let scale = window?.backingScaleFactor ?? 2
        let actual = pixelSize.width / scale / max(imageView.frame.width, 1)
        zoom(to: max(actual, 2.5), at: p)
    }

    private func zoom(to target: CGFloat, at p: NSPoint) {
        targetMag = min(max(target, minMagnification), maxMagnification)
        anchor = p
        let b = contentView.bounds
        anchorOffset = NSPoint(x: (p.x - b.origin.x) * magnification, y: (p.y - b.origin.y) * magnification)
        if timer == nil {
            let t = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    private func tick() {
        let m = magnification
        var next = m + (targetMag - m) * 0.22
        if abs(targetMag - next) < 0.002 { next = targetMag; stopAnim() }
        magnification = next
        var r = contentView.bounds
        r.origin = NSPoint(x: anchor.x - anchorOffset.x / next, y: anchor.y - anchorOffset.y / next)
        contentView.setBoundsOrigin(contentView.constrainBoundsRect(r).origin)
        reflectScrolledClipView(contentView)
    }

    private func stopAnim() {
        timer?.invalidate()
        timer = nil
    }
}

// MARK: видео

struct VideoView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView()
        v.controlsStyle = .floating
        v.videoGravity = .resizeAspect
        v.showsFullScreenToggleButton = false
        set(v)
        return v
    }

    func updateNSView(_ v: AVPlayerView, context: Context) {
        if (v.player?.currentItem?.asset as? AVURLAsset)?.url != url {
            v.player?.pause()
            set(v)
        }
    }

    private func set(_ v: AVPlayerView) {
        let p = AVPlayer(url: url)
        v.player = p
        Library.shared.player = p
    }

    static func dismantleNSView(_ v: AVPlayerView, coordinator: ()) {
        v.player?.pause()
    }
}
