import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let services = ServiceProvider()

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated { MainWindow.show(activate: false) }
        NSApp.servicesProvider = services
        NSUpdateDynamicServices()
        #if STILL_DEBUG
        MainActor.assumeIsolated { DebugHook.install() }
        #endif
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            Library.shared.openFromFinder(urls)
            MainWindow.show()
        }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated { MainWindow.show() }
        return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

/// Первый клик по окну в фоне сразу работает (выбирает фото), а не только переключает на Still.
final class FirstClickHostingView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Главное окно создаём сами (а не сценой SwiftUI): так оно появляется при любом способе запуска —
/// из Dock, «Открыть в программе», службой «Открыть в Still» при выключенной программе.
@MainActor
enum MainWindow {
    static var window: NSWindow?

    static func show(activate: Bool = true) {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 780),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "Still"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.isRestorable = false   // окно и так создаётся само; без лишнего «восстановить окна?»
            w.tabbingMode = .disallowed
            w.acceptsMouseMovedEvents = true
            w.collectionBehavior.insert(.fullScreenPrimary)
            w.minSize = NSSize(width: 760, height: 480)
            w.contentView = FirstClickHostingView(rootView: AnyView(RootView().environmentObject(Library.shared)))
            w.center()
            w.setFrameAutosaveName("StillMain")
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        if activate { NSApp.activate(ignoringOtherApps: true) }
    }
}

/// Пункт «Открыть в Still» в меню правой кнопки Finder (служба macOS, описана в Info.plist → NSServices).
final class ServiceProvider: NSObject {
    @objc func openInStill(_ pboard: NSPasteboard, userData: String?,
                           error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = pboard.readObjects(forClasses: [NSURL.self],
                                      options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !urls.isEmpty else { return }
        MainActor.assumeIsolated {
            Library.shared.openFromFinder(urls)
            MainWindow.show()
        }
    }
}

@main
struct StillApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var lib = Library.shared

    init() {
        // восстановление окон Still не нужно (окно создаётся само) — и без вопроса «открыть окна заново?»
        UserDefaults.standard.set(true, forKey: "ApplePersistenceIgnoreState")
    }

    var body: some Scene {
        Settings {
            SettingsView().environmentObject(lib)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Окно Still") { MainWindow.show() }.keyboardShortcut("n")
                Divider()
                Button("Открыть папку…") { lib.openFolderPanel() }.keyboardShortcut("o")
                Button("Добавить фото…") { lib.addPhotosPanel() }.keyboardShortcut("o", modifiers: [.command, .shift])
                Divider()
                Button("Показать в Finder") { if let u = lib.current?.url { lib.reveal(u) } }
                    .keyboardShortcut("r")
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Вернуть удалённое или перемещённое") { lib.undoLast() }.keyboardShortcut("z")
            }
            CommandMenu("Фото") {
                Button("Отметить   P") { lib.toggleMark() }
                Button("Переложить в папку…   M") { lib.moveWithPanel() }
                Button("В корзину   ⌫") { lib.trash() }
                Button("Повернуть и обрезать…   E") { lib.beginEdit() }
                Divider()
                Toggle("Только отмеченные", isOn: $lib.onlyMarked).keyboardShortcut("l")
                Picker("Порядок", selection: $lib.sort) {
                    ForEach(SortMode.allCases) { Text($0.title).tag($0) }
                }
            }
            CommandGroup(after: .toolbar) {
                Picker("Тема", selection: $lib.themeID) {
                    ForEach(Theme.all) { Text($0.name).tag($0.id) }
                }
                Button("Крупнее") { lib.tileSize = min(340, lib.tileSize + 30) }.keyboardShortcut("+")
                Button("Мельче") { lib.tileSize = max(90, lib.tileSize - 30) }.keyboardShortcut("-")
                Divider()
            }
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var lib: Library
    var body: some View {
        Form {
            Picker("Тема", selection: $lib.themeID) {
                ForEach(Theme.all) { Text($0.name).tag($0.id) }
            }
            Picker("Порядок", selection: $lib.sort) {
                ForEach(SortMode.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Показывать фото из вложенных папок", isOn: $lib.deep)
        }
        .padding(20)
        .frame(width: 380)
    }
}
