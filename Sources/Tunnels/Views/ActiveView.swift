import SwiftUI
import TunnelsCore

/// Вкладка «Активные»: свои туннели сверху, ниже — пробросы других программ.
struct ActiveView: View {
    @Bindable var model: WindowModel
    let manager: TunnelManager

    var body: some View {
        let own = manager.activeTunnels.filter { $0.matches(model.search) }
        let foreign = manager.foreign.filter { $0.matches(model.search) }
        if own.isEmpty, foreign.isEmpty {
            EmptyActiveView(model: model, manager: manager)
        } else {
            ActiveHeader()
            Divider()
            List(selection: $model.selection) {
                if !own.isEmpty {
                    Section("Избранные") {
                        ForEach(own) { tunnel in
                            let row = ActiveRow.own(tunnel, manager.runtime(for: tunnel.id))
                            ActiveRowView(row: row, model: model, manager: manager).tag(row.id)
                        }
                    }
                }
                if !foreign.isEmpty {
                    Section("Другие программы") {
                        ForEach(foreign) { tunnel in
                            let row = ActiveRow.foreign(tunnel)
                            ActiveRowView(row: row, model: model, manager: manager).tag(row.id)
                        }
                    }
                }
            }
            .listStyle(.inset)
            .contextMenu(forSelectionType: String.self) { ids in
                if let tunnel = manager.config.tunnels.first(where: { ids.contains($0.id.uuidString) }) {
                    TunnelMenu(tunnel: tunnel, model: model, manager: manager)
                } else if let item = manager.foreign.first(where: { ids.contains("foreign-\($0.id)") }) {
                    ForeignMenu(foreign: item, model: model)
                }
            } primaryAction: { ids in
                if let tunnel = manager.config.tunnels.first(where: { ids.contains($0.id.uuidString) }) { model.edit(tunnel) }
            }
        }
    }
}

/// Заглушка, когда ничего не поднято или ничего не нашлось.
struct EmptyActiveView: View {
    let model: WindowModel
    let manager: TunnelManager

    var body: some View {
        if !model.search.isEmpty {
            ContentUnavailableView.search(text: model.search)
        } else if manager.config.tunnels.isEmpty {
            ContentUnavailableView {
                Label("Пробросов пока нет", systemImage: "point.3.connected.trianglepath.dotted")
            } description: {
                Text("Создайте первый: укажите сервер и порт, остальное приложение сделает само.")
            } actions: {
                Button("Новый проброс", action: model.createTunnel).buttonStyle(.borderedProminent)
            }
        } else {
            ContentUnavailableView {
                Label("Всё выключено", systemImage: "point.3.connected.trianglepath.dotted")
            } description: {
                Text("Включите нужные пробросы в избранных или все сразу.")
            } actions: {
                Button("Включить все", action: manager.startAll).buttonStyle(.borderedProminent)
                Button("Открыть избранные") { model.tab = .favorites }
            }
        }
    }
}
