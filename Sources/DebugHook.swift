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
            editing: \(lib.editor != nil) crop: \(lib.editor.map { "\($0.crop)" } ?? "-") turns: \(lib.editor?.turns ?? 0)
            """
            try? s.write(toFile: arg, atomically: true, encoding: .utf8)
        default: break
        }
    }

    static func snap(_ path: String) {
        guard let w = Chrome.window, let v = w.contentView?.superview ?? w.contentView else { return }
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
#endif
