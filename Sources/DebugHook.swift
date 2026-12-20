#if STILL_DEBUG
import AppKit
import SwiftUI

/// Только для тестовой сборки (./build.sh debug): управление приложением извне
/// через distributed notification "still.debug" с командой в object:
///   snap:/path.png   — снимок окна (без прав на запись экрана)
///   key:<keyCode>    — нажать клавишу (через тот же обработчик, что и настоящие)
///   open:/path       — как «Открыть в программе»
///   theme:<id>, size:<w>x<h>, state:/path.txt
@MainActor
enum DebugHook {
    static var prev: NSRunningApplication?
    static func install() {
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("still.debug"),
                                                            object: nil, queue: .main) { n in
            guard let cmd = n.object as? String else { return }
            MainActor.assumeIsolated { run(cmd) }
        }
    }

    static func run(_ cmd: String) {
        let lib = Library.shared
        let parts = cmd.split(separator: ":", maxSplits: 1).map(String.init)
        let arg = parts.count > 1 ? parts[1] : ""
        switch parts[0] {
        case "snap": snap(arg)
        case "key":
            guard let code = UInt16(arg),
                  let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                           windowNumber: Chrome.window?.windowNumber ?? 0, context: nil,
                                           characters: "", charactersIgnoringModifiers: "", isARepeat: false,
                                           keyCode: code) else { return }
            _ = lib.handleKey(e)
        case "open": lib.openFromFinder(arg.split(separator: "|").map { URL(fileURLWithPath: String($0)) })
        case "theme": lib.themeID = arg
        case "undo": lib.undoLast()
        case "activate":
            prev = NSWorkspace.shared.frontmostApplication
            NSApp.activate(ignoringOtherApps: true)
            Chrome.window?.makeKeyAndOrderFront(nil)
        case "restore": prev?.activate()
        case "ed":
            let a = arg.split(separator: ":").map(String.init)
            switch a.first {
            case "begin": lib.beginEdit()
            case "rot": lib.editor?.rotate(Int(a[1]) ?? 1)
            case "ratio": lib.editor?.ratio = CropRatio(rawValue: a[1]) ?? .free
            case "corner":   // corner:cx,cy,dx,dy
                let n = a[1].split(separator: ",").compactMap { Double($0) }
                if let ed = lib.editor, n.count == 4 {
                    ed.dragCorner(CGPoint(x: n[0], y: n[1]), from: ed.crop, by: CGSize(width: n[2], height: n[3]))
                }
            case "save": lib.saveEdit(copy: false)
            case "copy": lib.saveEdit(copy: true)
            default: break
            }
        case "back": lib.mode = .grid
        case "menu":   // menu:/path.txt — пункты меню правого клика в просмотре
            func dump(_ m: NSMenu, _ pre: String) -> String {
                m.items.map { i in
                    (i.isSeparatorItem ? pre + "—" : pre + i.title) + (i.submenu.map { "\n" + dump($0, pre + "  ") } ?? "")
                }.joined(separator: "\n")
            }
            let m = PanImageView.viewerMenu()
            m?.update()
            try? (m.map { dump($0, "") } ?? "nil").write(toFile: arg, atomically: true, encoding: .utf8)
        case "share": if let u = lib.current?.url { Share.showPicker([u]) }
        case "click":   // click:x,y[,count] — точки окна, начало слева сверху
            let n = arg.split(separator: ",").compactMap { Double($0) }
            guard n.count >= 2 else { return }
            let count = n.count > 2 ? Int(n[2]) : 1
            // как у живой руки: между нажатием и отпусканием проходит время
            for c in 1...count {
                let t0 = Double(c - 1) * 0.15
                DispatchQueue.main.asyncAfter(deadline: .now() + t0) { mouse(.leftMouseDown, n[0], n[1], clicks: c) }
                DispatchQueue.main.asyncAfter(deadline: .now() + t0 + 0.06) { mouse(.leftMouseUp, n[0], n[1], clicks: c) }
            }
        case "rclick":
            let n = arg.split(separator: ",").compactMap { Double($0) }
            if n.count == 2 { mouse(.rightMouseDown, n[0], n[1], clicks: 1) }
        case "drag":    // drag:x1,y1,x2,y2
            let n = arg.split(separator: ",").compactMap { Double($0) }
            guard n.count == 4 else { return }
            mouse(.leftMouseDown, n[0], n[1], clicks: 1)
            for i in 1...12 {
                let t = Double(i) / 12
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03 * Double(i)) {
                    mouse(.leftMouseDragged, n[0] + (n[2] - n[0]) * t, n[1] + (n[3] - n[1]) * t, clicks: 1)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { mouse(.leftMouseUp, n[2], n[3], clicks: 1) }
        case "wheel":   // wheel:x,y,dy[,dx,precise(0/1),phase]
            let n = arg.split(separator: ",").compactMap { Double($0) }
            guard n.count >= 3, let w = Chrome.window else { return }
            let precise = n.count > 4 && n[4] == 1
            let p = winToScreen(w, n[0], n[1])
            guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: precise ? .pixel : .line, wheelCount: 2,
                                   wheel1: Int32(n[2]), wheel2: Int32(n.count > 3 ? n[3] : 0), wheel3: 0) else { return }
            cg.location = CGPoint(x: p.x, y: (NSScreen.screens.first?.frame.height ?? 0) - p.y)
            if precise { cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1) }
            if n.count > 5 { cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(n[5])) }
            // прямо в зону фото (доставку по курсору делает сам AppKit)
            if let e = NSEvent(cgEvent: cg), let z = w.contentView.flatMap({ findZoom($0) }) { z.scrollWheel(with: e) }
        case "size":
            let wh = arg.split(separator: "x").compactMap { Double($0) }
            if wh.count == 2, let w = Chrome.window { w.setContentSize(NSSize(width: wh[0], height: wh[1])) }
        case "state":
            let s = """
            windows: \(NSApp.windows.filter { $0.isVisible }.count)
            mode: \(lib.mode)
            source: \(String(describing: lib.source))
            browse: \(lib.browse?.path ?? "-")
            items: \(lib.items.count)
            subfolders: \(lib.subfolders.map(\.lastPathComponent))
            index: \(lib.index.map(String.init) ?? "-")
            current: \(lib.current?.name ?? "-")
            marked: \(lib.current?.marked == true)
            toast: \(lib.toast ?? "-")
            zoom: \(String(format: "%.2f", (Chrome.window?.contentView.flatMap { findZoom($0) })?.magnification ?? 0))
            editing: \(lib.editor != nil) crop: \(lib.editor.map { "\($0.crop)" } ?? "-") turns: \(lib.editor?.turns ?? 0)
            """
            try? s.write(toFile: arg, atomically: true, encoding: .utf8)
        default: break
        }
    }

    static func findZoom(_ v: NSView) -> ZoomScrollView? {
        if let z = v as? ZoomScrollView { return z }
        for s in v.subviews { if let z = findZoom(s) { return z } }
        return nil
    }

    static func winToScreen(_ w: NSWindow, _ x: Double, _ y: Double) -> NSPoint {
        let h = w.contentView?.bounds.height ?? w.frame.height
        return w.convertPoint(toScreen: NSPoint(x: x, y: h - y))
    }

    static func mouse(_ type: NSEvent.EventType, _ x: Double, _ y: Double, clicks: Int) {
        guard let w = Chrome.window else { return }
        let h = w.contentView?.bounds.height ?? w.frame.height
        guard let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: h - y), modifierFlags: [],
                                         timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                         context: nil, eventNumber: 0, clickCount: clicks, pressure: 1) else { return }
        NSApp.sendEvent(e)
    }

    static func snap(_ path: String) {
        guard let w = Chrome.window, let v = w.contentView?.superview ?? w.contentView else { return }
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
#endif
