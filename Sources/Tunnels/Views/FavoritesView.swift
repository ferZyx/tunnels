import SwiftUI
import TunnelsCore

/// Вкладка «Избранные»: сохранённые туннели по группам, с переключателями.
struct FavoritesView: View {
    @Bindable var model: WindowModel
    let manager: TunnelManager

    var body: some View {
        let tunnels = manager.config.tunnels.filter { $0.matches(model.search) }
        if tunnels.isEmpty {
            EmptyActiveView(model: model, manager: manager)
        } else {
            List(selection: $model.selection) {
                ForEach([""] + manager.groups, id: \.self) { group in
                    let members = tunnels.filter { $0.group == group }
                    if !members.isEmpty {
                        Section(title(of: group)) {
                            ForEach(members) { tunnel in
                                FavoriteRow(tunnel: tunnel, runtime: manager.runtime(for: tunnel.id), model: model, manager: manager)
                                    .tag(tunnel.id.uuidString)
                            }
                            .onMove { move($0, to: $1, in: members) }
                        }
                    }
                }
            }
            .listStyle(.inset)
            .contextMenu(forSelectionType: String.self) { ids in
                if let tunnel = tunnels.first(where: { ids.contains($0.id.uuidString) }) {
                    TunnelMenu(tunnel: tunnel, model: model, manager: manager)
                } else {
                    Button("Новый проброс…", action: model.createTunnel)
                }
            } primaryAction: { ids in
                if let tunnel = tunnels.first(where: { ids.contains($0.id.uuidString) }) { model.edit(tunnel) }
            }
            .onDeleteCommand { model.withSelected(model.delete) }
        }
    }

    /// Заголовок раздела. Пока групп нет, слово «Без группы» только сбивало бы с толку.
    private func title(of group: String) -> String {
        guard group.isEmpty else { return group }
        return manager.groups.isEmpty ? "Все пробросы" : "Без группы"
    }

    /// Переставляет туннель внутри группы.
    private func move(_ source: IndexSet, to destination: Int, in members: [Tunnel]) {
        guard let index = source.first else { return }
        // «Перед кем поставить»; в конце группы — перед тем, кто идёт за ней в общем списке.
        let target = destination < members.count ? members[destination].id : nil
        manager.move(members[index].id, before: target)
    }
}
