import AppKit
import SwiftUI
import TunnelsCore

/// Создаёт окна по требованию и полностью разбирает их при закрытии.
final class WindowCoordinator: NSObject, NSWindowDelegate {
    private let manager: TunnelManager
    private(set) var mainWindow: NSWindow?
    private var settingsWindow: NSWindow?
    /// Состояние главного окна живёт вместе с окном.
    private(set) var model: WindowModel?
    var onAllClosed: (() -> Void)?
    var onOpened: (() -> Void)?

    /// Создаёт координатор без окон.
    init(manager: TunnelManager) { self.manager = manager }

    /// Показывает главное окно, создавая его при первой необходимости.
    func showMain() {
        if mainWindow == nil {
            let model = WindowModel(manager: manager)
            let controller = NSHostingController(rootView: RootView(model: model, manager: manager))
            // Панель инструментов и заголовок описаны в SwiftUI, окно создаёт AppKit.
            controller.sceneBridgingOptions = [.toolbars, .title]
            controller.sizingOptions = [.minSize]
            let window = NSWindow(contentViewController: controller)
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.toolbarStyle = .unified
            window.collectionBehavior.insert(.fullScreenPrimary)
            window.setContentSize(NSSize(width: 1060, height: 620))
            window.center()
            window.setFrameAutosaveName("MainWindow")
            prepare(window)
            // Команды меню, которые никто в окне не обработал, доходят до этого объекта.
            window.nextResponder = model.commands
            self.model = model
            mainWindow = window
            manager.setObserving(true)
        }
        present(mainWindow)
    }

    /// Показывает окно настроек.
    func showSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(manager: manager)))
            window.title = "Настройки"
            window.styleMask = [.titled, .closable]
            window.center()
            prepare(window)
            settingsWindow = window
        }
        present(settingsWindow)
    }

    /// Закрывает все окна.
    func closeAll() {
        settingsWindow?.close()
        mainWindow?.close()
    }

    /// Общие настройки окон.
    private func prepare(_ window: NSWindow) {
        // Окном владеет ARC, повторное освобождение привело бы к падению.
        window.isReleasedWhenClosed = false
        window.delegate = self
    }

    /// Выводит окно вперёд. Значок в Dock и меню нужны, только пока окно открыто.
    private func present(_ window: NSWindow?) {
        onOpened?()
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// Отмена (⌘Z) в главном окне относится к списку пробросов.
    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        window === mainWindow ? model?.undoManager : nil
    }

    /// Открытая форма по умолчанию запрещает программе завершиться, а вместе с ней не выключился бы и Mac.
    func windowWillBeginSheet(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        Task { window.attachedSheet?.preventsApplicationTerminationWhenModal = false }
    }

    /// Чужие пробросы не ищем, пока окно свёрнуто или полностью закрыто другими.
    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let window = mainWindow, notification.object as? NSWindow === window else { return }
        manager.setObserving(window.occlusionState.contains(.visible))
    }

    /// Разбирает закрытое окно; после последнего убирает значок из Dock.
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        window.delegate = nil
        if window === mainWindow {
            manager.setObserving(false)
            mainWindow = nil
            model = nil
        } else if window === settingsWindow {
            settingsWindow = nil
        }
        // Содержимое убираем на следующем шаге: сейчас AppKit ещё закрывает окно.
        Task { window.contentViewController = nil }
        guard mainWindow == nil, settingsWindow == nil else { return }
        NSApp.setActivationPolicy(.accessory)
        onAllClosed?()
    }
}
