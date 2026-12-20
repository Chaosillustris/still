import AppKit

/// «Отправить»: стандартные способы macOS (AirDrop, Сообщения, Почта, Заметки…).
@MainActor
enum Share {
    /// Службы, которые умеют принять эти файлы (как в меню «Поделиться» Finder).
    /// Старый, но рабочий способ: только он даёт список служб, чтобы показать их прямо подменю.
    static func services(_ urls: [URL]) -> [NSSharingService] {
        NSSharingService.sharingServices(forItems: urls)
    }

    static func send(_ s: NSSharingService, _ urls: [URL]) { s.perform(withItems: urls) }

    /// Пункт меню «Отправить» с подменю служб — для правого клика по фото в просмотре.
    static func menuItem(_ urls: [URL]) -> NSMenuItem {
        let item = NSMenuItem(title: "Отправить", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: nil)
        let sub = NSMenu()
        for s in services(urls) {
            let mi = ActionMenuItem(s.menuItemTitle) { send(s, urls) }
            mi.image = s.image
            sub.addItem(mi)
        }
        sub.addItem(.separator())
        sub.addItem(ActionMenuItem("Другое…") { showPicker(urls) })
        item.submenu = sub
        return item
    }

    /// Окошко выбора службы у курсора — для кнопки в просмотре.
    static func showPicker(_ urls: [URL]) {
        guard let v = (MainWindow.window ?? NSApp.keyWindow)?.contentView, let w = v.window else { return }
        let p = v.convert(w.mouseLocationOutsideOfEventStream, from: nil)
        NSSharingServicePicker(items: urls).show(relativeTo: NSRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8),
                                                 of: v, preferredEdge: .minY)
    }
}

/// Пункт меню с действием-замыканием.
final class ActionMenuItem: NSMenuItem {
    private let handler: () -> Void
    init(_ title: String, _ handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { handler() }
}
