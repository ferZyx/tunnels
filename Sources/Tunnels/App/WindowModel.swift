import AppKit
import Observation
import TunnelsCore
import UniformTypeIdentifiers

/// Состояние главного окна: вкладка, выбор, поиск, открытые формы.
@Observable
final class WindowModel {
    /// Вкладки окна.
    enum Tab: String, CaseIterable {
        case active, favorites
    }

    /// Что показано поверх окна.
    enum Sheet: Identifiable {
        case editor(Tunnel, isNew: Bool)
        case hostKey(Tunnel)
        case log(Tunnel)

        var id: String {
            switch self {
            case .editor(let tunnel, _): "editor-\(tunnel.id)"
            case .hostKey(let tunnel): "key-\(tunnel.id)"
            case .log(let tunnel): "log-\(tunnel.id)"
            }
        }
    }

    let manager: TunnelManager
    var tab: Tab { didSet { UserDefaults.standard.set(tab.rawValue, forKey: Self.tabKey) } }
    var search = ""
    var isSearchPresented = false
    /// Выбранная строка: идентификатор сохранённого туннеля или чужого проброса.
    var selection: String?
    var sheet: Sheet?
    var errorText: String?
    /// Чужой проброс, остановку которого нужно подтвердить.
    var foreignToStop: ForeignTunnel?
    /// Адрес, который только что скопировали: рядом с ним на секунду появляется галочка.
    private(set) var copiedAddress: String?
    @ObservationIgnored let undoManager = UndoManager()
    @ObservationIgnored private(set) lazy var commands = CommandResponder(model: self)
    @ObservationIgnored private var copiedReset: Task<Void, Never>?
    private static let tabKey = "selectedTab"

    /// Создаёт состояние окна и вспоминает последнюю вкладку.
    init(manager: TunnelManager) {
        self.manager = manager
        tab = UserDefaults.standard.string(forKey: Self.tabKey).flatMap(Tab.init) ?? .active
    }

    /// Выбранный сохранённый туннель.
    var selectedTunnel: Tunnel? { manager.config.tunnels.first { $0.id.uuidString == selection } }

    /// Выполняет действие с выбранным туннелем.
    func withSelected(_ action: (Tunnel) -> Void) {
        if let selectedTunnel { action(selectedTunnel) }
    }

    /// Открывает форму нового туннеля.
    func createTunnel() { sheet = .editor(Tunnel(), isNew: true) }

    /// Открывает правку туннеля.
    func edit(_ tunnel: Tunnel) { sheet = .editor(tunnel, isNew: false) }

    /// Открывает форму с копией туннеля.
    func duplicate(_ tunnel: Tunnel) { sheet = .editor(tunnel.duplicated(), isNew: true) }

    /// Предлагает сохранить чужой проброс в избранное.
    func saveForeign(_ foreign: ForeignTunnel) {
        if let tunnel = foreign.asTunnel { sheet = .editor(tunnel, isNew: true) }
    }

    /// Сохраняет туннель из формы.
    func save(_ tunnel: Tunnel, start: Bool) {
        manager.save(tunnel)
        selection = tunnel.id.uuidString
        if start { manager.start(tunnel.id) }
    }

    /// Удаляет туннель. Вопрос не нужен: действие отменяется через ⌘Z.
    func delete(_ tunnel: Tunnel) {
        let wasRunning = manager.runtime(for: tunnel.id).isWanted
        guard let removed = manager.remove(tunnel.id) else { return }
        undoManager.registerUndo(withTarget: self) { model in
            model.manager.restore(removed.tunnel, at: removed.index)
            if wasRunning { model.manager.start(tunnel.id) }
            model.undoManager.registerUndo(withTarget: model) { $0.delete(removed.tunnel) }
        }
        undoManager.setActionName("удаление «\(tunnel.name)»")
    }

    /// Копирует адреса туннеля.
    func copyAddress(_ tunnel: Tunnel) { copy(tunnel.forwards.map(\.clientAddress).joined(separator: "\n")) }

    /// Копирует команду для терминала.
    func copyCommand(_ tunnel: Tunnel) { copy(SSHArguments.shellCommand(for: tunnel)) }

    /// Копирует текст и ненадолго запоминает его, чтобы показать подтверждение.
    func copy(_ text: String) {
        Clipboard.copy(text)
        copiedAddress = text
        copiedReset?.cancel()
        copiedReset = Task {
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { copiedAddress = nil }
        }
    }

    /// Выводит вперёд программу, которая держит проброс.
    func reveal(_ foreign: ForeignTunnel) {
        guard let path = ProcessInspector.path(of: foreign.identity.pid),
            let end = path.range(of: ".app/")
        else { return }
        NSWorkspace.shared.open(URL(filePath: String(path[..<end.upperBound])))
    }

    /// Загружает пробросы из файла.
    func importFromFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.message = "Выберите файл, сохранённый командой «Экспортировать»"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            manager.add(try Storage.importTunnels(from: Data(contentsOf: url)))
            tab = .favorites
        } catch {
            errorText = error.localizedDescription
        }
    }

    /// Сохраняет пробросы в файл.
    func exportToFile() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Пробросы.tunnels.json"
        panel.message = "В файле будут адреса серверов и имена пользователей. Ключей и путей к ним нет."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try Storage.exportData(manager.config.tunnels).write(to: url, options: .atomic) } catch {
            errorText = error.localizedDescription
        }
    }
}
