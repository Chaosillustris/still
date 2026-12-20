import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Сколько раз кликнули. clickCount можно спрашивать только у событий мыши —
/// у остальных (клавиатура, универсальный доступ) macOS аварийно завершает программу.
func mouseClickCount() -> Int {
    guard let e = NSApp.currentEvent else { return 1 }
    switch e.type {
    case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp:
        return e.clickCount
    default:
        return 1
    }
}

// MARK: корень

struct RootView: View {
    @EnvironmentObject var lib: Library
    private let _dropTarget = State<Bool>(initialValue: false)
    private var dropTarget: Bool { get { _dropTarget.wrappedValue } nonmutating set { _dropTarget.wrappedValue = newValue } }

    var body: some View {
        let t = lib.theme
        ZStack {
            HStack(spacing: 0) {
                Sidebar().frame(width: 220)
                Rectangle().fill(t.text.opacity(0.06)).frame(width: 1)
                GridScreen()
            }
            if lib.mode == .viewer {
                if let ed = lib.editor {
                    EditorScreen(ed: ed).transition(.opacity)
                } else {
                    ViewerScreen().transition(.opacity)
                }
            }
            if let s = lib.toast {
                VStack {
                    Spacer()
                    Text(s)
                        .font(.system(size: 12.5, weight: .medium))
                        .padding(.horizontal, 16).padding(.vertical, 9)
                        .background(Capsule().fill(t.surface))
                        .overlay(Capsule().stroke(t.text.opacity(0.08)))
                        .shadow(color: .black.opacity(0.18), radius: 14, y: 4)
                        .padding(.bottom, 54)
                }
                .transition(.opacity.combined(with: .offset(y: 6)))
                .allowsHitTesting(false)
            }
            if dropTarget {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(t.accent.opacity(0.6), style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: 0.18), value: lib.mode)
        .animation(.easeOut(duration: 0.2), value: lib.toast)
        .foregroundStyle(t.text)
        .background(t.bg)
        .preferredColorScheme(t.dark ? .dark : .light)
        .tint(t.accent)
        .ignoresSafeArea()
        .onDrop(of: [.fileURL], isTargeted: _dropTarget.projectedValue) { providers in
            var urls: [URL] = []
            let group = DispatchGroup()
            for p in providers {
                group.enter()
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    if let url { DispatchQueue.main.async { urls.append(url) } }
                    group.leave()
                }
            }
            group.notify(queue: .main) {
                DispatchQueue.main.async { lib.addToLibrary(urls) }
            }
            return true
        }
        .background(WindowSetup())
    }
}

/// Доступ к NSWindow: движения мыши (для скрытия интерфейса в просмотре) и перетаскивание за фон.
struct WindowSetup: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async {
            guard let w = v.window else { return }
            w.acceptsMouseMovedEvents = true
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = false
            w.tabbingMode = .disallowed
        }
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

// MARK: боковая панель

struct Sidebar: View {
    @EnvironmentObject var lib: Library
    private let _showKeys = State<Bool>(initialValue: false)
    private var showKeys: Bool { get { _showKeys.wrappedValue } nonmutating set { _showKeys.wrappedValue = newValue } }

    var body: some View {
        let t = lib.theme
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 46)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if let tr = lib.transient {
                        header("Открыто")
                        row(tr.lastPathComponent, icon: "folder", selected: lib.source == .folder(tr)) {
                            lib.select(.folder(tr))
                        }
                        .contextMenu {
                            Button("Добавить в «Папки»") { lib.keepTransient() }
                            Button("Показать в Finder") { lib.reveal(tr) }
                        }
                        Color.clear.frame(height: 14)
                    }

                    header("Папки", plus: "Добавить папку  ⌘O") { lib.openFolderPanel() }
                    if lib.folders.isEmpty {
                        hint("Добавьте папку — фото останутся на своём месте.")
                    }
                    ForEach(lib.folders, id: \.self) { f in
                        row(f.lastPathComponent, icon: "folder", selected: lib.source == .folder(f)) {
                            lib.select(.folder(f))
                        }
                        .help(f.path)
                        .contextMenu {
                            Button("Показать в Finder") { lib.reveal(f) }
                            Button("Сделать папкой для разбора") { lib.addTarget(f) }
                            Divider()
                            Button("Убрать из списка") { lib.removeFolder(f) }
                        }
                    }

                    Color.clear.frame(height: 14)
                    header("Фото", plus: "Добавить фото  ⇧⌘O") { lib.addPhotosPanel() }
                    row("Добавленные", icon: "square.stack", selected: lib.source == .added,
                        trailing: lib.added.isEmpty ? nil : "\(lib.added.count)") {
                        lib.select(.added)
                    }
                    .help("Отдельные фото из разных папок. Файлы никуда не копируются.")

                    Color.clear.frame(height: 14)
                    header("Разложить по", plus: "Папка для разбора") { lib.addTargetPanel() }
                    if lib.targets.isEmpty {
                        hint("Папки, куда перекладывать фото цифрами 1–9. Или нажмите M на фото.")
                    }
                    ForEach(Array(lib.targets.enumerated()), id: \.element) { i, f in
                        row(f.lastPathComponent, number: i + 1, selected: lib.source == .folder(f)) {
                            lib.showFolder(f)
                        }
                        .help("Клавиша \(i + 1) — переложить фото сюда\n\(f.path)")
                        .contextMenu {
                            Button("Показать в Finder") { lib.reveal(f) }
                            Button("Убрать из списка") { lib.targets.removeAll { $0 == f } }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.never)

            // темы: верхний ряд тёмные, нижний светлые
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 8) {
                    themeRow(Theme.all.filter(\.dark), t)
                    themeRow(Theme.all.filter { !$0.dark }, t)
                }
                Spacer()
                Button { showKeys.toggle() } label: {
                    Image(systemName: "keyboard").font(.system(size: 13))
                        .foregroundStyle(t.secondary)
                }
                .buttonStyle(.plain)
                .help("Клавиши")
                .popover(isPresented: _showKeys.projectedValue, arrowEdge: .top) { KeysHelp(theme: t) }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .background(t.sidebar)
        .overlay(GrainOverlay())
    }

    private func themeRow(_ themes: [Theme], _ t: Theme) -> some View {
        HStack(spacing: 8) {
            ForEach(themes) { th in
                Circle()
                    .fill(th.bg)
                    .overlay(Circle().fill(th.accent).padding(5.5))
                    .overlay(Circle().stroke(t.text.opacity(lib.themeID == th.id ? 0.7 : 0.15),
                                             lineWidth: lib.themeID == th.id ? 1.5 : 1))
                    .frame(width: 17, height: 17)
                    .contentShape(Circle())
                    .onTapGesture { withAnimation(.easeInOut(duration: 0.25)) { lib.themeID = th.id } }
                    .help(th.name)
            }
        }
    }

    private func header(_ s: String, plus: String? = nil, action: (() -> Void)? = nil) -> some View {
        let t = lib.theme
        return HStack {
            Text(s.uppercased())
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(t.secondary)
            Spacer()
            if let action {
                Button(action: action) {
                    Image(systemName: "plus").font(.system(size: 11, weight: .medium))
                        .foregroundStyle(t.secondary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(plus ?? "")
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 4)
    }

    private func hint(_ s: String) -> some View {
        Text(s)
            .font(.system(size: 11.5))
            .foregroundStyle(lib.theme.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
    }

    private func row(_ name: String, icon: String? = nil, number: Int? = nil, selected: Bool,
                     trailing: String? = nil, action: @escaping () -> Void) -> some View {
        let t = lib.theme
        return HStack(spacing: 8) {
            if let icon {
                Image(systemName: icon).font(.system(size: 12)).frame(width: 16)
                    .foregroundStyle(t.secondary)
            }
            if let number {
                Text("\(number)")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(t.secondary)
                    .frame(width: 16, height: 16)
                    .background(RoundedRectangle(cornerRadius: 4).stroke(t.secondary.opacity(0.5)))
            }
            Text(name).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            if let trailing {
                Text(trailing).font(.system(size: 11)).foregroundStyle(t.secondary)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 6).fill(selected ? t.text.opacity(0.09) : .clear))
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
    }
}

struct KeysHelp: View {
    let theme: Theme
    private let rows: [(String, String)] = [
        ("← →", "листать"),
        ("↑ ↓", "двигаться по сетке"),
        ("↩ / пробел", "открыть фото"),
        ("esc / пробел", "назад к сетке"),
        ("P", "отметить ★ (тег Finder)"),
        ("M", "переложить в папку…"),
        ("1 – 9", "переложить в папку из списка"),
        ("⌫", "в корзину"),
        ("⌘Z", "вернуть"),
        ("I", "сведения о снимке"),
        ("E", "повернуть и обрезать"),
        ("R / ↩ / esc", "в правке: повернуть / сохранить / отмена"),
        ("F", "полный экран"),
        ("колесо, щипок", "зум к курсору"),
        ("двойной клик", "100% / вписать"),
        ("свайп двумя пальцами", "листать"),
    ]
    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 7) {
            ForEach(rows, id: \.0) { k, v in
                GridRow {
                    Text(k).font(.system(size: 12, weight: .medium, design: .rounded))
                    Text(v).font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
        }
        .padding(18)
    }
}

// MARK: сетка

struct GridScreen: View {
    @EnvironmentObject var lib: Library

    var body: some View {
        let t = lib.theme
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                if lib.browse != nil {
                    Button { lib.goUp() } label: {
                        Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                            .frame(width: 22, height: 22).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(t.secondary)
                    .help("На уровень выше  esc")
                    HStack(spacing: 6) {
                        ForEach(Array(lib.crumbs.enumerated()), id: \.element) { i, u in
                            if i > 0 { Text("/").foregroundStyle(t.secondary.opacity(0.6)) }
                            let last = i == lib.crumbs.count - 1
                            Text(u.lastPathComponent)
                                .font(.system(size: 15, weight: last ? .semibold : .regular))
                                .foregroundStyle(last ? t.text : t.secondary)
                                .lineLimit(1)
                                .onTapGesture { if !last { lib.goTo(u) } }
                        }
                    }
                } else {
                    Text(lib.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                }
                if !lib.subfolders.isEmpty {
                    Text(Self.folders(lib.subfolders.count)).font(.system(size: 12.5)).foregroundStyle(t.secondary)
                }
                if !lib.items.isEmpty {
                    Text("\(lib.items.count)").font(.system(size: 12.5)).foregroundStyle(t.secondary)
                }
                Spacer()
                if lib.root != nil {
                    Button { lib.deep.toggle() } label: {
                        HStack(spacing: 5) {
                            Image(systemName: lib.deep ? "square.stack.3d.down.right.fill" : "square.stack.3d.down.right")
                                .font(.system(size: 12))
                            Text("с вложенными").font(.system(size: 12))
                        }
                        .foregroundStyle(lib.deep ? t.text : t.secondary)
                        .padding(.horizontal, 8).frame(height: 24)
                        .background(RoundedRectangle(cornerRadius: 6).fill(t.text.opacity(lib.deep ? 0.09 : 0)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(lib.deep ? "Сейчас видны фото из всех вложенных папок сразу. Нажмите, чтобы снова показывать папки."
                                   : "Показать фото из всех вложенных папок одним списком")
                }
                Button { lib.onlyMarked.toggle() } label: {
                    Image(systemName: lib.onlyMarked ? "star.fill" : "star")
                        .font(.system(size: 13))
                        .foregroundStyle(lib.onlyMarked ? t.text : t.secondary)
                }
                .buttonStyle(.plain)
                .help(lib.onlyMarked ? "Показать все" : "Только отмеченные")

                Menu {
                    Picker("Порядок", selection: $lib.sort) {
                        ForEach(SortMode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Image(systemName: "arrow.up.arrow.down").font(.system(size: 12))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .foregroundStyle(t.secondary)
                .help("Порядок")

                Image(systemName: "square.grid.3x3").font(.system(size: 10)).foregroundStyle(t.secondary)
                Slider(value: $lib.tileSize, in: 90...340).frame(width: 90).controlSize(.mini)
                Image(systemName: "square.grid.2x2").font(.system(size: 13)).foregroundStyle(t.secondary)
            }
            .padding(.horizontal, 22)
            .frame(height: 52)

            if lib.items.isEmpty && lib.subfolders.isEmpty {
                EmptyState()
            } else {
                GeometryReader { geo in
                    let gap: CGFloat = 5, pad: CGFloat = 22
                    let cols = max(1, Int((geo.size.width - pad * 2 + gap) / (lib.tileSize + gap)))
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: cols),
                                      spacing: gap) {
                                ForEach(lib.subfolders, id: \.self) { f in
                                    Button { lib.enter(f) } label: { FolderTile(url: f, theme: t) }
                                        .buttonStyle(.plain)
                                        .contextMenu {
                                            Button("Открыть") { lib.enter(f) }
                                            Button("Показать в Finder") { lib.reveal(f) }
                                            Button("Сделать папкой для разбора") { lib.addTarget(f) }
                                        }
                                }
                                ForEach(Array(lib.items.enumerated()), id: \.element.id) { i, item in
                                    // кнопка, а не жест: одиночный клик выбирает сразу, двойной открывает
                                    Button { lib.tileClicked(i) } label: {
                                        Tile(item: item, selected: i == lib.index, theme: t)
                                    }
                                    .buttonStyle(.plain)
                                    .id(item.id)
                                    .contextMenu { tileMenu(i, item) }
                                }
                            }
                            .padding(.horizontal, pad)
                            .padding(.bottom, pad)
                        }
                        .onChange(of: lib.index) { _, i in
                            if let i, lib.items.indices.contains(i) { proxy.scrollTo(lib.items[i].id) }
                        }
                        .onChange(of: lib.mode) { _, m in
                            if m == .grid, let it = lib.current { proxy.scrollTo(it.id, anchor: .center) }
                        }
                    }
                    .onAppear { lib.columns = cols }
                    .onChange(of: cols) { _, c in lib.columns = c }
                }
            }

            InfoLine(item: lib.mode == .grid ? lib.current : nil, theme: t)
                .padding(.horizontal, 22)
                .frame(height: 34)
                .background(t.bg)
                .overlay(alignment: .top) { Rectangle().fill(t.text.opacity(0.06)).frame(height: 1) }
        }
        .background(t.bg)
        .overlay(GrainOverlay(opacity: 0.03))
    }

    static func folders(_ n: Int) -> String {
        let m10 = n % 10, m100 = n % 100
        let w = (m10 == 1 && m100 != 11) ? "папка" : (2...4).contains(m10) && !(12...14).contains(m100) ? "папки" : "папок"
        return "\(n) \(w)"
    }

    @ViewBuilder
    private func tileMenu(_ i: Int, _ item: MediaItem) -> some View {
        Button("Открыть") { lib.open(at: i) }
        Menu {
            ForEach(Share.services([item.url]), id: \.self) { s in
                Button { Share.send(s, [item.url]) } label: {
                    Label { Text(s.menuItemTitle) } icon: { Image(nsImage: s.image) }
                }
            }
            Divider()
            Button("Другое…") { Share.showPicker([item.url]) }
        } label: { Label("Отправить", systemImage: "square.and.arrow.up") }
        Button("Показать в Finder") { lib.reveal(item.url) }
        if !item.isVideo {
            Button("Повернуть и обрезать…") { lib.open(at: i); lib.beginEdit() }
        }
        Divider()
        Button(item.marked ? "Снять отметку" : "Отметить") { lib.index = i; lib.toggleMark() }
        Button("Переложить в папку…") { lib.index = i; lib.moveWithPanel() }
        if !lib.targets.isEmpty {
            Menu("Переложить в") {
                ForEach(lib.targets, id: \.self) { f in
                    Button(f.lastPathComponent) { lib.index = i; lib.move(to: f) }
                }
            }
        }
        if lib.source == .added {
            Button("Убрать из «Добавленных»") { lib.removeFromAdded(item.url) }
        }
        Divider()
        Button("В корзину") { lib.index = i; lib.trash() }
    }
}

struct Tile: View {
    let item: MediaItem
    let selected: Bool
    let theme: Theme
    private let _img = State<NSImage?>(initialValue: nil)
    private var img: NSImage? { get { _img.wrappedValue } nonmutating set { _img.wrappedValue = newValue } }

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .background(theme.surface)
            .overlay {
                if let i = img ?? Loader.cachedThumb(item.url) {
                    Image(nsImage: i).resizable().interpolation(.high).scaledToFill()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .overlay(alignment: .bottomLeading) {
                if item.isVideo {
                    Image(systemName: "play.fill").font(.system(size: 9))
                        .foregroundStyle(.white)
                        .padding(5)
                        .background(Circle().fill(.black.opacity(0.35)))
                        .padding(6)
                }
            }
            .overlay(alignment: .topTrailing) {
                if item.marked {
                    Image(systemName: "star.fill").font(.system(size: 9))
                        .foregroundStyle(.white)
                        .padding(5)
                        .background(Circle().fill(.black.opacity(0.35)))
                        .padding(6)
                }
            }
            .overlay {
                // рамка выбора снаружи плитки — видна и на светлых снимках
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(theme.accent, lineWidth: selected ? 2 : 0)
                    .padding(-3.5)
            }
            .contentShape(Rectangle())
            .task(id: item.version) { img = await Loader.thumb(item) }
    }
}

struct FolderTile: View {
    let url: URL
    let theme: Theme
    private let _img = State<NSImage?>(initialValue: nil)
    private var img: NSImage? { get { _img.wrappedValue } nonmutating set { _img.wrappedValue = newValue } }

    var body: some View {
        // папка — «карточка»: поле вокруг маленькой обложки и подпись снизу, чтобы не путать с фото
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .background(RoundedRectangle(cornerRadius: 6).fill(theme.text.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(theme.text.opacity(0.08)))
            .overlay {
                GeometryReader { g in
                    VStack(spacing: 0) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 3).fill(theme.surface)
                                .rotationEffect(.degrees(-4))
                                .opacity(img == nil ? 0 : 0.9)
                            Group {
                                if let i = img {
                                    Image(nsImage: i).resizable().interpolation(.high).scaledToFill()
                                } else {
                                    theme.surface.overlay(Image(systemName: "folder").font(.system(size: 26, weight: .light))
                                        .foregroundStyle(theme.secondary))
                                }
                            }
                            .frame(width: g.size.width * 0.62, height: g.size.width * 0.5)
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                            .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
                        }
                        .frame(width: g.size.width * 0.62, height: g.size.width * 0.5)
                        .frame(maxHeight: .infinity)
                        HStack(spacing: 6) {
                            Image(systemName: "folder").font(.system(size: 11))
                                .foregroundStyle(theme.secondary)
                            Text(url.lastPathComponent).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                                .foregroundStyle(theme.text)
                        }
                        .padding(.horizontal, 10)
                        .padding(.bottom, 12)
                    }
                    .frame(width: g.size.width, height: g.size.height)
                }
            }
            .contentShape(Rectangle())
            .help("Открыть папку «\(url.lastPathComponent)»")
            .task(id: url) { img = await Loader.folderPreview(url) }
    }
}

struct EmptyState: View {
    @EnvironmentObject var lib: Library
    var body: some View {
        let t = lib.theme
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 34, weight: .light))
                .foregroundStyle(t.secondary.opacity(0.7))
            Text(lib.source == nil ? "Откройте папку или перетащите фото сюда"
                 : lib.onlyMarked ? "Отмеченных фото здесь нет" : "Здесь пока нет фото")
                .font(.system(size: 14))
                .foregroundStyle(t.secondary)
            if lib.source == nil || lib.source == .added {
                HStack(spacing: 10) {
                    Button("Открыть папку…") { lib.openFolderPanel() }
                    Button("Добавить фото…") { lib.addPhotosPanel() }
                }
                .controlSize(.large)
                .buttonStyle(.bordered)
            }
            Text("Файлы остаются там, где лежат.").font(.system(size: 11.5)).foregroundStyle(t.secondary.opacity(0.8))
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

struct InfoLine: View {
    let item: MediaItem?
    let theme: Theme
    private let _parts = State<[String]>(initialValue: [])
    private var parts: [String] { get { _parts.wrappedValue } nonmutating set { _parts.wrappedValue = newValue } }

    var body: some View {
        HStack(spacing: 0) {
            if let item {
                Text(item.name).foregroundStyle(theme.text).layoutPriority(1)
                ForEach(parts, id: \.self) { p in
                    Text("   ·   ").foregroundStyle(theme.secondary.opacity(0.6))
                    Text(p).foregroundStyle(theme.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 12))
        .lineLimit(1)
        .task(id: item?.url) {
            parts = []
            guard let item else { return }
            let info = await Loader.info(item)
            parts = Loader.parts(info, item)
        }
    }
}

// MARK: просмотр

struct ViewerScreen: View {
    @EnvironmentObject var lib: Library
    private let _chrome = State<Bool>(initialValue: true)
    private var chrome: Bool { get { _chrome.wrappedValue } nonmutating set { _chrome.wrappedValue = newValue } }
    private let _overBar = State<Bool>(initialValue: false)
    private var overBar: Bool { get { _overBar.wrappedValue } nonmutating set { _overBar.wrappedValue = newValue } }
    private let _hideTask = State<Task<Void, Never>?>(initialValue: nil)
    private var hideTask: Task<Void, Never>? { get { _hideTask.wrappedValue } nonmutating set { _hideTask.wrappedValue = newValue } }
    private let _lastPoke = State<Date>(initialValue: Date.distantPast)
    private var lastPoke: Date { get { _lastPoke.wrappedValue } nonmutating set { _lastPoke.wrappedValue = newValue } }

    var body: some View {
        let t = lib.theme
        ZStack {
            t.viewer
            if let item = lib.current {
                if item.isVideo {
                    VideoView(url: item.url).padding(.top, 52).padding(.bottom, 40)
                } else {
                    // поля вокруг фото: панели не наезжают на снимок
                    ZoomImage(item: item, onSwipe: { lib.step($0) })
                        .padding(.top, 54).padding(.bottom, 40).padding(.horizontal, 28)
                }
            }
            VStack(spacing: 0) {
                topBar(t)
                    .opacity(chrome ? 1 : 0)
                    .allowsHitTesting(chrome)
                    .onHover { overBar = $0 }
                Spacer()
                InfoLine(item: lib.current, theme: t)
                    .padding(.horizontal, 22)
                    .frame(height: 40)
                    .opacity(chrome || lib.showInfo ? 1 : 0)
                    .allowsHitTesting(false)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .stillMouseMoved)) { _ in poke() }
        .onAppear { poke(force: true) }
        .onDisappear { hideTask?.cancel(); Chrome.setTitlebar(visible: true) }
        .onChange(of: lib.index) { _, i in
            guard let i else { return }
            for j in [i + 1, i - 1, i + 2] where lib.items.indices.contains(j) { Loader.preload(lib.items[j]) }
        }
    }

    private func poke(force: Bool = false) {
        let now = Date()
        guard force || now.timeIntervalSince(lastPoke) > 0.15 else { return }
        lastPoke = now
        if !chrome {
            withAnimation(.easeOut(duration: 0.15)) { chrome = true }
            Chrome.setTitlebar(visible: true)
        }
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled, !overBar, lib.mode == .viewer else { return }
            withAnimation(.easeInOut(duration: 0.45)) { chrome = false }
            Chrome.setTitlebar(visible: false)
            NSCursor.setHiddenUntilMouseMoves(true)
        }
    }

    private func topBar(_ t: Theme) -> some View {
        HStack(spacing: 6) {
            Button { lib.mode = .grid } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                    Text("Все фото").font(.system(size: 12.5))
                }
                .padding(.horizontal, 10).frame(height: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(t.text.opacity(0.85))
            .help("Назад к сетке  esc")

            Spacer()
            VStack(spacing: 1) {
                Text(lib.current?.name ?? "").font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                if let i = lib.index {
                    Text("\(i + 1) из \(lib.items.count)").font(.system(size: 10.5)).foregroundStyle(t.secondary)
                }
            }
            Spacer()

            IconButton(icon: "square.and.arrow.up", help: "Отправить", theme: t) {
                if let u = lib.current?.url { Share.showPicker([u]) }
            }
            IconButton(icon: lib.current?.marked == true ? "star.fill" : "star", help: "Отметить  P", theme: t) {
                lib.toggleMark()
            }
            if lib.current?.isVideo == false {
                IconButton(icon: "crop.rotate", help: "Повернуть и обрезать  E", theme: t) { lib.beginEdit() }
            }
            IconButton(icon: "folder", help: "Переложить в папку…  M", theme: t) { lib.moveWithPanel() }
            IconButton(icon: "trash", help: "В корзину  ⌫", theme: t) { lib.trash() }
            IconButton(icon: lib.showInfo ? "info.circle.fill" : "info.circle", help: "Сведения всегда видны  I",
                       theme: t) { lib.showInfo.toggle() }
            IconButton(icon: "arrow.up.left.and.arrow.down.right", help: "Полный экран  F", theme: t) {
                Chrome.toggleFullScreen()
            }
        }
        .padding(.leading, 78)
        .padding(.trailing, 14)
        .frame(height: 52)
    }
}

struct IconButton: View {
    let icon: String
    let help: String
    let theme: Theme
    let action: () -> Void
    private let _hover = State<Bool>(initialValue: false)
    private var hover: Bool { get { _hover.wrappedValue } nonmutating set { _hover.wrappedValue = newValue } }

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13.5))
                .foregroundStyle(theme.text.opacity(hover ? 1 : 0.75))
                .frame(width: 30, height: 28)
                .background(RoundedRectangle(cornerRadius: 6).fill(theme.text.opacity(hover ? 0.08 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
    }
}
