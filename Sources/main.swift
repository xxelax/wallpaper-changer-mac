import AppKit
import SwiftUI
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var timer: Timer?
    private let engine = Engine.shared

    func applicationDidFinishLaunching(_ n: Notification) {
        setupEditMenu()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let img = NSImage(systemSymbolName: "photo.on.rectangle.angled", accessibilityDescription: "Обои")
        img?.isTemplate = true
        statusItem.button?.image = img
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        // Первый запуск: сами включаем автозапуск при входе.
        let d = UserDefaults.standard
        if !d.bool(forKey: "didSetupLogin") {
            try? SMAppService.mainApp.register()
            d.set(true, forKey: "didSetupLogin")
        }

        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            Task { @MainActor in Engine.shared.tick() }
        }
        timer?.tolerance = 20
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            // после сна сеть поднимается не сразу
            DispatchQueue.main.asyncAfter(deadline: .now() + 15) { Engine.shared.tick() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Engine.shared.syncCurrentSpace() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Engine.shared.syncCurrentSpace() }
        }
        if CommandLine.arguments.contains("--settings") { openSettings() }
        // Для проверки вида окна: Oboi --snapshot /путь.png — сохраняет снимок окна настроек и выходит.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
            openSettings()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                self.settingsWindow?.makeFirstResponder(nil)
                func scrollTop(_ v: NSView) {
                    if let sv = v as? NSScrollView, let doc = sv.documentView {
                        doc.scroll(NSPoint(x: 0, y: doc.isFlipped ? 0 : doc.bounds.height))
                    }
                    v.subviews.forEach(scrollTop)
                }
                if let v = self.settingsWindow?.contentView { scrollTop(v); v.layoutSubtreeIfNeeded() }
                if let v = self.settingsWindow?.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                    v.cacheDisplay(in: v.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[i + 1]))
                }
                exit(0)
            }
            return
        }
        if CommandLine.arguments.contains("--change-now") {
            Task { await engine.changeAll() }
        } else {
            engine.tick()
        }
    }

    // Без меню «Правка» в приложении строки меню не работают ⌘V/⌘C в полях ввода (нужно для вставки ключей).
    private func setupEditMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu(); appItem.submenu = appMenu
        appMenu.addItem(withTitle: "Закрыть окно", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(withTitle: "Выйти", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: "Правка"); editItem.submenu = edit
        edit.addItem(withTitle: "Отменить", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Вырезать", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Копировать", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Вставить", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Выбрать всё", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        NSApp.mainMenu = main
    }

    // MARK: меню в строке меню

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let s = Settings.shared

        let head: String
        if engine.busy {
            head = "Подбираю фото…"
        } else if !engine.status.isEmpty {
            head = engine.status
        } else if let next = engine.nextChange {
            let f = DateFormatter(); f.locale = Locale(identifier: "ru_RU")
            f.dateFormat = Calendar.current.isDateInToday(next) ? "HH:mm" : (s.interval == .week ? "EEEE, d MMMM, HH:mm" : "d MMMM, HH:mm")
            head = "\(s.interval.title) · следующие: \(f.string(from: max(next, Date())))"
        } else {
            head = "Смена обоев вручную"
        }
        let headItem = NSMenuItem(title: head.count > 48 ? String(head.prefix(47)) + "…" : head, action: nil, keyEquivalent: "")
        headItem.isEnabled = false
        menu.addItem(headItem)
        menu.addItem(item("Следующие обои", key: "n") { Task { await Engine.shared.changeAll() } })
        menu.addItem(.separator())

        var screens = NSScreen.screens
        // если на всех экранах одно и то же фото — показываем его один раз, без «Экран 1/2»
        let files = Set(screens.compactMap { engine.current[Engine.screenKey($0)]?.file })
        if files.count == 1, screens.allSatisfy({ engine.current[Engine.screenKey($0)] != nil }) { screens = Array(screens.prefix(1)) }
        for (i, screen) in screens.enumerated() {
            let key = Engine.screenKey(screen)
            if screens.count > 1 {
                let t = NSMenuItem(title: "Экран \(i + 1): \(screen.localizedName)", action: nil, keyEquivalent: "")
                t.isEnabled = false; menu.addItem(t)
            }
            if let info = engine.current[key] {
                var credit = info.author == info.sourceTitle ? info.author : "\(info.author) — \(info.sourceTitle)"
                if credit.count > 48 { credit = String(credit.prefix(47)) + "…" }
                menu.addItem(item("Фото: \(credit)") {
                    if let u = info.pageURL.flatMap(URL.init(string:)) { NSWorkspace.shared.open(u) }
                })
                if engine.isFavorite(screenKey: key) {
                    let f = NSMenuItem(title: "♥ В Избранном", action: nil, keyEquivalent: ""); f.isEnabled = false
                    menu.addItem(f)
                } else {
                    menu.addItem(item("♡ Сохранить в Избранное") { Engine.shared.saveFavorite(screenKey: key) })
                }
            } else {
                let f = NSMenuItem(title: "Обои ещё не ставились", action: nil, keyEquivalent: ""); f.isEnabled = false
                menu.addItem(f)
            }
        }
        menu.addItem(.separator())
        menu.addItem(item("Открыть папку с обоями") {
            try? FileManager.default.createDirectory(at: Engine.shared.favorites, withIntermediateDirectories: true)
            NSWorkspace.shared.open(Engine.shared.folder)
        })
        menu.addItem(item("Настройки…", key: ",") { [weak self] in self?.openSettings() })
        menu.addItem(.separator())
        menu.addItem(item("Выйти", key: "q") { NSApp.terminate(nil) })
    }

    private func item(_ title: String, key: String = "", _ action: @escaping () -> Void) -> NSMenuItem {
        let i = ClosureMenuItem(title: title, action: #selector(ClosureMenuItem.fire), keyEquivalent: key)
        i.target = i; i.handler = action
        return i
    }

    func openSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 580, height: 720),
                             styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "Обои — настройки"
            w.contentView = NSHostingView(rootView: SettingsView())
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}

final class ClosureMenuItem: NSMenuItem {
    var handler: (() -> Void)?
    @objc func fire() { handler?() }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
