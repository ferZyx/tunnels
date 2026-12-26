import AppKit
import TunnelsCore

/// Принимает команды главного меню и передаёт их окну. Встраивается в цепочку сразу за окном.
final class CommandResponder: NSResponder, NSMenuItemValidation {
    private let model: WindowModel

    /// Создаёт получателя для окна с данным состоянием.
    init(model: WindowModel) {
        self.model = model
        super.init()
    }

    /// Из файла интерфейса этот объект не создаётся.
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Не используется") }

    /// Включает только уместные команды и подбирает названия по состоянию.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let selected = model.selectedTunnel
        let isSheetOpen = model.sheet != nil
        switch item.action {
        case #selector(showActive), #selector(showFavorites):
            item.state = (item.action == #selector(showActive)) == (model.tab == .active) ? .on : .off
            return !isSheetOpen
        case #selector(toggleSelected):
            let isWanted = selected.map { model.manager.runtime(for: $0.id).isWanted } ?? false
            item.title = isWanted ? "Выключить" : "Включить"
            return selected != nil && !isSheetOpen
        case #selector(checkSelected):
            return selected.map { model.manager.runtime(for: $0.id).isUp } ?? false
        case #selector(deleteSelected):
            // В поле ввода ⌘⌫ стирает текст, а не удаляет проброс.
            return selected != nil && !isSheetOpen && !(NSApp.keyWindow?.firstResponder is NSText)
        case #selector(copySelectedAddress), #selector(copySelectedCommand), #selector(editSelected),
            #selector(duplicateSelected), #selector(showSelectedLog):
            return selected != nil && !isSheetOpen
        case #selector(exportTunnels), #selector(startAll): return !model.manager.config.tunnels.isEmpty && !isSheetOpen
        case #selector(stopAll): return !model.manager.activeTunnels.isEmpty
        default: return !isSheetOpen
        }
    }

    /// Открывает форму нового проброса.
    @objc func newTunnel(_ sender: Any?) { model.createTunnel() }
    /// Загружает пробросы из файла.
    @objc func importTunnels(_ sender: Any?) { model.importFromFile() }
    /// Сохраняет пробросы в файл.
    @objc func exportTunnels(_ sender: Any?) { model.exportToFile() }
    /// Ставит курсор в поиск.
    @objc func focusSearch(_ sender: Any?) { model.isSearchPresented = true }
    /// Показывает вкладку «Активные».
    @objc func showActive(_ sender: Any?) { model.tab = .active }
    /// Показывает вкладку «Избранные».
    @objc func showFavorites(_ sender: Any?) { model.tab = .favorites }
    /// Включает или выключает выбранный проброс.
    @objc func toggleSelected(_ sender: Any?) { model.withSelected { model.manager.toggle($0.id) } }
    /// Проверяет, отвечает ли назначение.
    @objc func checkSelected(_ sender: Any?) { model.withSelected { model.manager.checkHealth($0.id) } }
    /// Копирует адрес выбранного проброса.
    @objc func copySelectedAddress(_ sender: Any?) { model.withSelected(model.copyAddress) }
    /// Копирует команду ssh.
    @objc func copySelectedCommand(_ sender: Any?) { model.withSelected(model.copyCommand) }
    /// Открывает правку.
    @objc func editSelected(_ sender: Any?) { model.withSelected(model.edit) }
    /// Открывает форму с копией.
    @objc func duplicateSelected(_ sender: Any?) { model.withSelected(model.duplicate) }
    /// Удаляет выбранный проброс.
    @objc func deleteSelected(_ sender: Any?) { model.withSelected(model.delete) }
    /// Показывает журнал ssh.
    @objc func showSelectedLog(_ sender: Any?) { model.withSelected { model.sheet = .log($0) } }
    /// Включает все пробросы.
    @objc func startAll(_ sender: Any?) { model.manager.startAll() }
    /// Выключает все пробросы.
    @objc func stopAll(_ sender: Any?) { model.manager.stopAll() }
}
