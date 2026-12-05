import SwiftUI
import AppKit
import AVFoundation
import UniformTypeIdentifiers

enum Source: Hashable { case folder(URL), added }
enum Mode { case grid, viewer }

enum SortMode: String, CaseIterable, Identifiable {
    case newest, oldest, name
    var id: String { rawValue }
    var title: String {
        switch self {
        case .newest: "Сначала новые"
        case .oldest: "Сначала старые"
        case .name: "По имени"
        }
    }
}

struct UndoOp {
    let from: URL
    let to: URL
    let wasAdded: Bool
    let trashed: Bool
    var replaced = false   // правка заменила файл: при отмене правку — в Корзину, оригинал — обратно
}

extension Notification.Name {
    static let stillMouseMoved = Notification.Name("stillMouseMoved")
}

enum Chrome {
    static var window: NSWindow? {
        MainActor.assumeIsolated { MainWindow.window } ?? NSApp.mainWindow
    }
    static func setTitlebar(visible: Bool) {
        guard let w = window else { return }
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            w.standardWindowButton(b)?.animator().alphaValue = visible ? 1 : 0
        }
    }
    static func toggleFullScreen() { window?.toggleFullScreen(nil) }
}

@MainActor
final class Library: ObservableObject {
    static let shared = Library()
    private let d = UserDefaults.standard

    @Published var folders: [URL] = [] { didSet { d.set(folders.map(\.path), forKey: "folders") } }
    @Published var added: [URL] = [] { didSet { d.set(added.map(\.path), forKey: "added") } }
    @Published var targets: [URL] = [] { didSet { d.set(targets.map(\.path), forKey: "targets") } }
    @Published var transient: URL?
    @Published var source: Source?
    @Published var browse: URL?                 // вложенная папка внутри выбранной
    @Published private(set) var subfolders: [URL] = []
    @Published var deep = false { didSet { d.set(deep, forKey: "deep"); reload() } }
    @Published private(set) var items: [MediaItem] = []
    @Published var index: Int?
    @Published var mode: Mode = .grid {
        didSet { if mode == .grid { Chrome.setTitlebar(visible: true); player?.pause(); editor = nil } }
    }
    @Published var editor: EditorModel?
    @Published var editRevision = 0
    @Published var onlyMarked = false { didSet { reload() } }
    @Published var sort: SortMode = .newest { didSet { d.set(sort.rawValue, forKey: "sort"); reload() } }
    @Published var themeID = "graphite" { didSet { d.set(themeID, forKey: "theme") } }
    @Published var tileSize: Double = 170 { didSet { d.set(tileSize, forKey: "tile") } }
    @Published var showInfo = false
    @Published var toast: String?

    var columns = 4
    weak var player: AVPlayer?
    private var undoStack: [UndoOp] = []
    private var monitors: [Any] = []

    var theme: Theme { Theme.by(themeID) }
    var current: MediaItem? {
        guard let i = index, items.indices.contains(i) else { return nil }
        return items[i]
    }
    var title: String {
        switch source {
        case .folder(let u): (browse ?? u).lastPathComponent
        case .added: "Добавленные"
        case nil: "Still"
        }
    }

    var root: URL? { if case .folder(let u) = source { return u }; return nil }
    var folderNow: URL? { browse ?? root }
    /// Путь от выбранной папки до текущей: [корень, …, текущая]
    var crumbs: [URL] {
        guard let r = root else { return [] }
        guard let b = browse else { return [r] }
        var out: [URL] = [], u = b
        while !samePath(u, r) && u.pathComponents.count > r.pathComponents.count {
            out.insert(u, at: 0); u = u.deletingLastPathComponent()
        }
        return [r] + out
    }

    init() {
        folders = stored("folders")
        added = stored("added")
        targets = stored("targets")
        sort = SortMode(rawValue: d.string(forKey: "sort") ?? "") ?? .newest
        themeID = d.string(forKey: "theme") ?? "graphite"
        deep = d.bool(forKey: "deep")
        let ts = d.double(forKey: "tile")
        if ts > 0 { tileSize = ts }
        if let s = d.string(forKey: "source") {
            if s == "#added" { source = .added }
            else if let f = folders.first(where: { $0.path == s }) { source = .folder(f) }
        }
        if source == nil, let f = folders.first { source = .folder(f) }
        reload()
        installMonitors()
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    private func stored(_ key: String) -> [URL] {
        (d.stringArray(forKey: key) ?? [])
            .map { URL(fileURLWithPath: $0).standardizedFileURL }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    // MARK: список

    func reload(keep: URL? = nil) {
        let keepURL = keep ?? current?.url
        var list: [MediaItem]
        switch source {
        case .folder:
            let u = folderNow!
            if deep {
                list = Self.scanDeep(u)
                subfolders = []
            } else {
                let urls = (try? FileManager.default.contentsOfDirectory(
                    at: u, includingPropertiesForKeys: Self.keys + [.isDirectoryKey, .isPackageKey],
                    options: [.skipsHiddenFiles])) ?? []
                list = urls.compactMap(MediaItem.init)
                subfolders = urls.filter { u in
                    let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
                    return v?.isDirectory == true && v?.isPackage != true
                }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            }
        case .added:
            list = added.compactMap(MediaItem.init)
            subfolders = []
        case nil:
            list = []
            subfolders = []
        }
        if onlyMarked { list = list.filter(\.marked) }
        switch sort {
        case .newest: list.sort { $0.date > $1.date }
        case .oldest: list.sort { $0.date < $1.date }
        case .name: list.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        items = list
        if let k = keepURL, let i = items.firstIndex(where: { samePath($0.url, k) }) {
            index = i
        } else {
            index = items.isEmpty ? nil : min(index ?? 0, items.count - 1)
        }
        if items.isEmpty && mode == .viewer { mode = .grid }
    }

    static let keys: [URLResourceKey] = [.contentModificationDateKey, .creationDateKey, .tagNamesKey,
                                         .fileSizeKey, .isRegularFileKey]

    /// Все фото из папки и всех вложенных (без скрытых и без «пакетов» вроде медиатеки Фото).
    static func scanDeep(_ dir: URL) -> [MediaItem] {
        guard let en = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: keys,
                                                      options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return [] }
        var out: [MediaItem] = []
        while let u = en.nextObject() as? URL {
            if Formats.kind(u) != nil, let m = MediaItem(url: u) { out.append(m) }
            if out.count >= 30000 { break }
        }
        return out
    }

    func enter(_ dir: URL) {
        browse = dir.standardizedFileURL
        index = nil
        mode = .grid
        reload()
    }

    func goUp() {
        guard let b = browse, let r = root else { return }
        let parent = b.deletingLastPathComponent()
        browse = samePath(parent, r) ? nil : parent
        index = nil
        reload(keep: nil)
    }

    func goTo(_ u: URL) {
        guard let r = root else { return }
        browse = samePath(u, r) ? nil : u
        index = nil
        reload()
    }

    func select(_ s: Source) {
        source = s
        browse = nil
        index = nil
        mode = .grid
        switch s {
        case .added: d.set("#added", forKey: "source")
        case .folder(let u): d.set(u.path, forKey: "source")
        }
        reload()
    }

    func step(_ delta: Int) {
        guard !items.isEmpty else { return }
        guard let i = index else { index = 0; return }
        index = max(0, min(items.count - 1, i + delta))
    }

    private var lastClick: (index: Int, time: TimeInterval)?

    /// Клик по плитке: первый выбирает, второй по той же плитке в пределах «двойного клика» системы — открывает.
    func tileClicked(_ i: Int) {
        let now = ProcessInfo.processInfo.systemUptime
        if let l = lastClick, l.index == i, now - l.time <= NSEvent.doubleClickInterval {
            lastClick = nil
            open(at: i)
        } else {
            lastClick = (i, now)
            index = i
        }
    }

    func open(at i: Int) {
        guard items.indices.contains(i) else { return }
        index = i
        mode = .viewer
    }

    // MARK: открыть / добавить

    func showFolder(_ dir: URL) {
        let dir = dir.standardizedFileURL
        // папка внутри уже добавленной — открываем её там, а не отдельно
        if let r = (folders + [transient].compactMap { $0 }).first(where: { dir.path.hasPrefix($0.path + "/") }) {
            select(.folder(r))
            enter(dir)
            return
        }
        if !folders.contains(where: { samePath($0, dir) }) { transient = dir }
        select(.folder(dir))
    }

    /// Открыто из Finder («Открыть в программе», перетаскивание на иконку).
    func openFromFinder(_ urls: [URL]) {
        let urls = urls.map(\.standardizedFileURL)
        if onlyMarked { onlyMarked = false }
        if let dir = urls.first(where: Formats.isDirectory) { showFolder(dir); return }
        let media = urls.filter { Formats.kind($0) != nil }
        guard let first = media.first else { return }
        if Set(media.map { $0.deletingLastPathComponent().path }).count > 1 {
            addFiles(media)
            select(.added)
            if let i = items.firstIndex(where: { samePath($0.url, first) }) { open(at: i) }
            return
        }
        showFolder(first.deletingLastPathComponent())
        if let i = items.firstIndex(where: { samePath($0.url, first) }) { open(at: i) }
    }

    /// Перетаскивание в окно: папки — в «Папки», файлы — в «Добавленные». Ничего не копируется.
    func addToLibrary(_ urls: [URL]) {
        let urls = urls.map(\.standardizedFileURL)
        let dirs = urls.filter(Formats.isDirectory)
        let files = urls.filter { !Formats.isDirectory($0) && Formats.kind($0) != nil }
        for dir in dirs where !folders.contains(where: { samePath($0, dir) }) { folders.append(dir) }
        if !files.isEmpty { addFiles(files) }
        if let last = dirs.last { if transient.map({ samePath($0, last) }) == true { transient = nil }; select(.folder(last)) }
        else if !files.isEmpty { select(.added); flash("Добавлено: \(files.count)") }
    }

    func addFiles(_ files: [URL]) {
        for f in files.map(\.standardizedFileURL) where !added.contains(where: { samePath($0, f) }) { added.append(f) }
    }

    func openFolderPanel() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.allowsMultipleSelection = true
        p.prompt = "Добавить"
        p.message = "Папки останутся на месте — Still только показывает фото из них."
        guard p.runModal() == .OK else { return }
        addToLibrary(p.urls)
    }

    func addPhotosPanel() {
        let p = NSOpenPanel()
        p.canChooseDirectories = false
        p.canChooseFiles = true
        p.allowsMultipleSelection = true
        p.allowedContentTypes = [.image, .movie]
        p.prompt = "Добавить"
        p.message = "Фото останутся в своих папках — здесь будет только ссылка на них."
        guard p.runModal() == .OK else { return }
        addToLibrary(p.urls)
    }

    func addTargetPanel() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.prompt = "Выбрать"
        p.message = "Папка для разбора: фото можно будет переложить туда одной цифрой."
        guard p.runModal() == .OK, let u = p.url else { return }
        addTarget(u)
    }

    func addTarget(_ u: URL) {
        let u = u.standardizedFileURL
        guard !targets.contains(where: { samePath($0, u) }) else { return }
        targets.append(u)
        if targets.count > 9 { targets.removeFirst() }
    }

    func removeFolder(_ u: URL) {
        folders.removeAll { samePath($0, u) }
        if source == .folder(u) {
            if let f = folders.first { select(.folder(f)) } else { select(.added) }
        }
    }

    func keepTransient() {
        guard let t = transient else { return }
        if !folders.contains(where: { samePath($0, t) }) { folders.append(t) }
        transient = nil
    }

    func removeFromAdded(_ u: URL) {
        added.removeAll { samePath($0, u) }
        if source == .added { reload() }
    }

    func reveal(_ u: URL) { NSWorkspace.shared.activateFileViewerSelecting([u]) }

    // MARK: разбор

    func toggleMark() {
        guard let i = index, let it = current else { return }
        let on = !it.marked
        do { try Tags.set(on, it.url) } catch { flash("Не получилось отметить"); return }
        items[i].marked = on
        if onlyMarked && !on { remove(at: i) }
    }

    func trash() {
        guard let i = index, let it = current else { return }
        var res: NSURL?
        do { try FileManager.default.trashItem(at: it.url, resultingItemURL: &res) }
        catch { flash("Не получилось удалить"); return }
        let wasAdded = added.contains { samePath($0, it.url) }
        if wasAdded { added.removeAll { samePath($0, it.url) } }
        if let r = res as URL? { pushUndo(UndoOp(from: it.url, to: r, wasAdded: wasAdded, trashed: true)) }
        remove(at: i)
        flash("В корзине   ·   ⌘Z — вернуть")
    }

    func moveWithPanel() {
        guard current != nil else { return }
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.prompt = "Переместить сюда"
        p.message = "Куда переложить фото? Папка запомнится — дальше можно просто нажимать цифру."
        guard p.runModal() == .OK, let u = p.url else { return }
        addTarget(u)
        move(to: u.standardizedFileURL)
    }

    func move(to folder: URL) {
        guard let i = index, let it = current else { return }
        if samePath(it.url.deletingLastPathComponent(), folder) { flash("Фото уже в этой папке"); return }
        let dest = uniqueDestination(folder.appendingPathComponent(it.url.lastPathComponent))
        do { try FileManager.default.moveItem(at: it.url, to: dest) }
        catch { flash("Не получилось переместить"); return }
        let wasAdded = added.contains { samePath($0, it.url) }
        if wasAdded { added = added.map { samePath($0, it.url) ? dest : $0 } }
        pushUndo(UndoOp(from: it.url, to: dest, wasAdded: wasAdded, trashed: false))
        if source == .added { reload(keep: dest) } else { remove(at: i) }
        flash("→ \(folder.lastPathComponent)   ·   ⌘Z — вернуть")
    }

    func pushUndo(_ op: UndoOp) { undoStack.append(op) }

    func undoLast() {
        guard let op = undoStack.popLast() else { flash("Нечего возвращать"); return }
        do {
            if op.replaced, FileManager.default.fileExists(atPath: op.from.path) {
                try FileManager.default.trashItem(at: op.from, resultingItemURL: nil)
            }
            try FileManager.default.moveItem(at: op.to, to: op.from)
        }
        catch { flash("Не получилось вернуть"); return }
        if op.replaced { Loader.forget(op.from); editRevision += 1 }
        if op.wasAdded {
            if op.trashed { added.append(op.from) } else { added = added.map { samePath($0, op.to) ? op.from : $0 } }
        }
        reload(keep: op.from)
        flash("Возвращено")
    }

    func uniqueDestination(_ url: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return url }
        let base = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
        let dir = url.deletingLastPathComponent()
        var n = 2
        while true {
            let c = dir.appendingPathComponent("\(base) \(n)").appendingPathExtension(ext)
            if !fm.fileExists(atPath: c.path) { return c }
            n += 1
        }
    }

    private func remove(at i: Int) {
        items.remove(at: i)
        if items.isEmpty { index = nil; mode = .grid } else { index = min(i, items.count - 1) }
    }

    func flash(_ s: String) {
        toast = s
        Task {
            try? await Task.sleep(for: .seconds(2.4))
            if toast == s { toast = nil }
        }
    }

    // MARK: клавиатура

    private func installMonitors() {
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            guard let self else { return e }
            return MainActor.assumeIsolated { self.handleKey(e) } ? nil : e
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { e in
            NotificationCenter.default.post(name: .stillMouseMoved, object: nil)
            return e
        }) { monitors.append(m) }
    }

    private static let digitKeys: [UInt16: Int] = [18: 0, 19: 1, 20: 2, 21: 3, 23: 4, 22: 5, 26: 6, 28: 7, 25: 8]

    func handleKey(_ e: NSEvent) -> Bool {
        guard e.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        if NSApp.modalWindow != nil || NSApp.keyWindow?.attachedSheet != nil { return false }
        if NSApp.keyWindow?.firstResponder is NSTextView { return false }
        let k = e.keyCode

        if let ed = editor {                               // в правке — свои клавиши, остальное глотаем
            switch k {
            case 53: cancelEdit()
            case 36, 76: saveEdit(copy: !ed.canReplace)
            case 15: ed.rotate(1)                          // R
            default: break
            }
            return true
        }
        if k == 14 { beginEdit(); return true }            // E

        if let n = Self.digitKeys[k] {
            if targets.indices.contains(n) { move(to: targets[n]) }
            return true
        }
        switch k {
        case 51, 117: trash(); return true                // ⌫, Delete
        case 35: toggleMark(); return true                // P
        case 46: moveWithPanel(); return true             // M
        case 34: showInfo.toggle(); return true           // I
        case 3: Chrome.toggleFullScreen(); return true    // F
        default: break
        }

        if mode == .viewer {
            switch k {
            case 123, 126: step(-1)                       // ← ↑
            case 124, 125: step(1)                        // → ↓
            case 53, 36, 76: mode = .grid                 // Esc, Return
            case 49:                                      // пробел
                if current?.isVideo == true, let p = player { p.rate > 0 ? p.pause() : p.play() } else { mode = .grid }
            default: return false
            }
            return true
        } else {
            switch k {
            case 123: step(-1)
            case 124: step(1)
            case 125: step(columns)
            case 126: step(-columns)
            case 36, 76, 49: if let i = index { open(at: i) }
            case 53: if browse != nil { goUp() } else { return false }
            default: return false
            }
            return true
        }
    }
}
