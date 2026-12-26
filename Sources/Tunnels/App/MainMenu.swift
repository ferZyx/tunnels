import AppKit

/// Главное меню. Все действия окна доступны отсюда и с клавиатуры.
///
/// У команд окна нет получателя: они идут по цепочке к `CommandResponder`, и если окна нет,
/// AppKit сам делает их недоступными.
enum MainMenu {
    /// Собирает меню.
    static func build(target: AppDelegate) -> NSMenu {
        let main = NSMenu()
        for menu in [appMenu(target), fileMenu(target), editMenu(), viewMenu(), tunnelMenu()] { attach(menu, to: main) }

        let window = NSMenu(title: "Окно")
        window.addItem(withTitle: "Свернуть", action: #selector(NSWindow.performMiniaturize), keyEquivalent: "m")
        window.addItem(withTitle: "Изменить масштаб", action: #selector(NSWindow.performZoom), keyEquivalent: "")
        window.addItem(.separator())
        add("Tunnels", #selector(AppDelegate.showMainWindow), "0", to: window, target: target)
        attach(window, to: main)
        NSApp.windowsMenu = window

        let help = NSMenu(title: "Справка")
        add("Справка Tunnels", #selector(AppDelegate.showHelp), "?", to: help, target: target)
        attach(help, to: main)
        NSApp.helpMenu = help
        return main
    }

    /// Добавляет подменю в строку меню.
    private static func attach(_ menu: NSMenu, to main: NSMenu) {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        main.addItem(item)
    }

    /// Добавляет команду.
    @discardableResult
    private static func add(
        _ title: String, _ action: Selector, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command,
        to menu: NSMenu, target: AnyObject? = nil
    ) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = target
        return item
    }

    /// Меню приложения.
    private static func appMenu(_ target: AppDelegate) -> NSMenu {
        let menu = NSMenu(title: "Tunnels")
        menu.addItem(withTitle: "О программе Tunnels", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        add("Настройки…", #selector(AppDelegate.showSettings), ",", to: menu, target: target)
        menu.addItem(.separator())
        let services = NSMenu(title: "Службы")
        menu.addItem(withTitle: "Службы", action: nil, keyEquivalent: "").submenu = services
        NSApp.servicesMenu = services
        menu.addItem(.separator())
        add("Скрыть Tunnels", #selector(NSApplication.hide), "h", to: menu)
        add("Скрыть остальные", #selector(NSApplication.hideOtherApplications), "h", [.command, .option], to: menu)
        add("Показать все", #selector(NSApplication.unhideAllApplications), to: menu)
        menu.addItem(.separator())
        add("Завершить Tunnels", #selector(AppDelegate.quitWithConfirmation), "q", to: menu, target: target)
        return menu
    }

    /// Меню «Файл».
    private static func fileMenu(_ target: AppDelegate) -> NSMenu {
        let menu = NSMenu(title: "Файл")
        add("Новый проброс…", #selector(CommandResponder.newTunnel), "n", to: menu)
        menu.addItem(.separator())
        add("Импортировать…", #selector(CommandResponder.importTunnels), "o", to: menu)
        add("Экспортировать…", #selector(CommandResponder.exportTunnels), "s", [.command, .shift], to: menu)
        menu.addItem(.separator())
        add("Закрыть окно", #selector(NSWindow.performClose), "w", to: menu)
        return menu
    }

    /// Меню «Правка»: стандартные команды для полей ввода и отмены.
    private static func editMenu() -> NSMenu {
        let menu = NSMenu(title: "Правка")
        add("Отменить", Selector(("undo:")), "z", to: menu)
        add("Повторить", Selector(("redo:")), "z", [.command, .shift], to: menu)
        menu.addItem(.separator())
        add("Вырезать", #selector(NSText.cut), "x", to: menu)
        add("Копировать", #selector(NSText.copy(_:)), "c", to: menu)
        add("Вставить", #selector(NSText.paste), "v", to: menu)
        add("Выбрать все", #selector(NSText.selectAll), "a", to: menu)
        menu.addItem(.separator())
        add("Найти", #selector(CommandResponder.focusSearch), "f", to: menu)
        return menu
    }

    /// Меню «Вид».
    private static func viewMenu() -> NSMenu {
        let menu = NSMenu(title: "Вид")
        add("Активные", #selector(CommandResponder.showActive), "1", to: menu)
        add("Избранные", #selector(CommandResponder.showFavorites), "2", to: menu)
        menu.addItem(.separator())
        add("Во весь экран", #selector(NSWindow.toggleFullScreen), "f", [.command, .control], to: menu)
        return menu
    }

    /// Меню «Проброс»: действия с выбранной строкой и со всеми сразу.
    private static func tunnelMenu() -> NSMenu {
        let menu = NSMenu(title: "Проброс")
        add("Включить", #selector(CommandResponder.toggleSelected), "\r", to: menu)
        add("Проверить ответ", #selector(CommandResponder.checkSelected), "r", to: menu)
        add("Копировать адрес", #selector(CommandResponder.copySelectedAddress), "c", [.command, .shift], to: menu)
        add("Копировать команду ssh", #selector(CommandResponder.copySelectedCommand), "c", [.command, .option], to: menu)
        menu.addItem(.separator())
        add("Изменить…", #selector(CommandResponder.editSelected), "e", to: menu)
        add("Дублировать…", #selector(CommandResponder.duplicateSelected), "d", to: menu)
        add("Журнал ssh", #selector(CommandResponder.showSelectedLog), "l", to: menu)
        add("Удалить", #selector(CommandResponder.deleteSelected), "\u{8}", to: menu)
        menu.addItem(.separator())
        add("Включить все", #selector(CommandResponder.startAll), "\r", [.command, .shift], to: menu)
        add("Выключить все", #selector(CommandResponder.stopAll), ".", [.command, .shift], to: menu)
        return menu
    }
}
