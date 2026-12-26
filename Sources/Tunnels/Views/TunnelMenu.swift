import SwiftUI
import TunnelsCore

/// Контекстное меню сохранённого туннеля, одинаковое на обеих вкладках.
struct TunnelMenu: View {
    let tunnel: Tunnel
    let model: WindowModel
    let manager: TunnelManager

    var body: some View {
        let runtime = manager.runtime(for: tunnel.id)
        Button(runtime.isWanted ? "Выключить" : "Включить") { manager.toggle(tunnel.id) }
        if runtime.phase == .failed(.hostKeyUnknown) {
            Button("Проверить ключ сервера…") { model.sheet = .hostKey(tunnel) }
        }
        Button("Проверить ответ") { manager.checkHealth(tunnel.id) }.disabled(!runtime.isUp)
        Divider()
        Button("Копировать адрес") { model.copyAddress(tunnel) }
        Button("Копировать команду ssh") { model.copyCommand(tunnel) }
        Divider()
        Button("Изменить…") { model.edit(tunnel) }
        Button("Дублировать…") { model.duplicate(tunnel) }
        Toggle("Поднимать при запуске", isOn: autoStart)
        Button("Журнал ssh") { model.sheet = .log(tunnel) }
        Divider()
        Button("Удалить", role: .destructive) { model.delete(tunnel) }
    }

    /// Привязка к настройке автоподъёма.
    private var autoStart: Binding<Bool> {
        Binding { tunnel.autoStart } set: { manager.setAutoStart($0, for: tunnel.id) }
    }
}

/// Контекстное меню чужого проброса.
struct ForeignMenu: View {
    let foreign: ForeignTunnel
    let model: WindowModel

    var body: some View {
        Button("Копировать адрес") { model.copy(foreign.forwards.map(\.clientAddress).joined(separator: "\n")) }
        Button("Добавить в избранное…") { model.saveForeign(foreign) }.disabled(foreign.asTunnel == nil)
        Divider()
        if foreign.canStop {
            Button("Остановить…", role: .destructive) { model.foreignToStop = foreign }
        } else {
            Button("Показать \(foreign.owner)") { model.reveal(foreign) }
        }
    }
}
