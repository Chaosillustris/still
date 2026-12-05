import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated { Library.shared.openFromFinder(urls) }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct StillApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var lib = Library.shared

    var body: some Scene {
        Window("Still", id: "main") {
            RootView()
                .environmentObject(lib)
                .frame(minWidth: 760, minHeight: 480)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1200, height: 780)
        .commands {
            CommandGroup(replacing: .newItem) {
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
