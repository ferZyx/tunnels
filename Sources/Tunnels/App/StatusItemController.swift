import AppKit
import TunnelsCore

/// Значок в строке меню: общее состояние и быстрые переключатели. Только AppKit, ради памяти.
final class StatusItemController: NSObject, NSMenuDelegate {
    private let manager: TunnelManager
    private let openWindow: () -> Void
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private(set) var isMenuOpen = false
    private var currentSymbol = ""

    #if DEBUG_HOOKS
        /// Положение значка на экране.
        var frame: NSRect? { item.button?.window?.frame }
    #endif

    /// Ставит значок и подписывается на перемены.
    init(manager: TunnelManager, openWindow: @escaping () -> Void) {
        self.manager = manager
        self.openWindow = openWindow
        super.init()
        item.autosaveName = "TunnelsStatusItem"
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        manager.onChange = { [weak self] in self?.refresh() }
        refresh()
    }

    /// Обновляет значок и, если меню открыто, его строки.
    private func refresh() {
        let (symbol, text) = summary()
        if symbol != currentSymbol {
            currentSymbol = symbol
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Tunnels")
            image?.isTemplate = true
            item.button?.image = image
        }
        item.button?.toolTip = "Tunnels: \(text)"
        item.button?.setAccessibilityLabel("Tunnels: \(text)")
        if isMenuOpen { rebuildMenu() }
    }

    /// Значок и краткое описание состояния.
    private func summary() -> (symbol: String, text: String) {
        let up = manager.upCount
        if manager.hasFailures { return ("exclamationmark.triangle", "нужно ваше внимание") }
        if manager.hasPending { return ("arrow.triangle.2.circlepath", up > 0 ? "работает: \(up), остальные подключаются" : "подключение") }
        return up > 0 ? ("point.3.filled.connected.trianglepath.dotted", "работает: \(up)")
            : ("point.3.connected.trianglepath.dotted", "пробросы выключены")
    }

    /// Меню собирается заново при каждом открытии, между открытиями память не занимает.
    func menuNeedsUpdate(_ menu: NSMenu) { rebuildMenu() }

    /// Меню открылось.
    func menuWillOpen(_ menu: NSMenu) { isMenuOpen = true }

    /// Меню закрылось.
    func menuDidClose(_ menu: NSMenu) { isMenuOpen = false }

    /// Собирает строки меню.
    private func rebuildMenu() {
        menu.removeAllItems()
        let tunnels = manager.config.tunnels
        menu.addItem(.sectionHeader(title: tunnels.isEmpty ? "Нет сохранённых пробросов" : "Пробросы"))
        for tunnel in tunnels {
            let row = add(title: tunnel.name, action: #selector(toggleTunnel))
            row.representedObject = tunnel.id
            row.state = manager.runtime(for: tunnel.id).isWanted ? .on : .off
            row.subtitle = subtitle(for: tunnel)
            // С клавишей Option строка копирует адрес вместо переключения.
            let copy = add(title: "Копировать адрес: \(tunnel.name)", action: #selector(copyAddress))
            copy.representedObject = tunnel.forwards.first?.clientAddress
            copy.subtitle = tunnel.forwards.first?.clientAddress
            copy.keyEquivalentModifierMask = .option
            copy.isAlternate = true
        }
        if !tunnels.isEmpty {
            menu.addItem(.separator())
            add(title: "Включить все", action: #selector(startAll)).isEnabled = tunnels.contains { !manager.runtime(for: $0.id).isWanted }
            add(title: "Выключить все", action: #selector(stopAll)).isEnabled = !manager.activeTunnels.isEmpty
        }
        menu.addItem(.separator())
        add(title: "Открыть Tunnels", action: #selector(open))
        let quit = add(title: "Завершить Tunnels", action: #selector(AppDelegate.quitWithConfirmation), key: "q")
        quit.target = NSApp.delegate
    }

    /// Добавляет строку меню с действием этого объекта.
    @discardableResult
    private func add(title: String, action: Selector, key: String = "") -> NSMenuItem {
        let row = NSMenuItem(title: title, action: action, keyEquivalent: key)
        row.target = self
        menu.addItem(row)
        return row
    }

    /// Вторая строка: порты и состояние, если оно необычное.
    private func subtitle(for tunnel: Tunnel) -> String {
        let ports = tunnel.forwards.map { ":\($0.listenPort)" }.joined(separator: ", ")
        let phase = manager.runtime(for: tunnel.id).phase
        return switch phase {
        case .stopped, .up: ports
        default: "\(ports) · \(PhaseText.short(phase))"
        }
    }

    /// Переключает туннель.
    @objc private func toggleTunnel(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        manager.toggle(id)
    }

    /// Копирует адрес проброса.
    @objc private func copyAddress(_ sender: NSMenuItem) {
        if let address = sender.representedObject as? String { Clipboard.copy(address) }
    }

    /// Включает все туннели.
    @objc private func startAll() { manager.startAll() }

    /// Выключает все туннели.
    @objc private func stopAll() { manager.stopAll() }

    /// Открывает окно.
    @objc private func open() { openWindow() }
}
