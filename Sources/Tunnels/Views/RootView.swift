import SwiftUI
import TunnelsCore

/// Содержимое главного окна: вкладки, поиск, формы и сообщения.
struct RootView: View {
    @Bindable var model: WindowModel
    let manager: TunnelManager

    var body: some View {
        VStack(spacing: 0) {
            switch model.tab {
            case .active: ActiveView(model: model, manager: manager)
            case .favorites: FavoritesView(model: model, manager: manager)
            }
        }
        .frame(minWidth: Style.minimumWindow.width, minHeight: Style.minimumWindow.height)
        .navigationTitle("Tunnels")
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Раздел", selection: $model.tab) {
                    Text("Активные").tag(WindowModel.Tab.active)
                    Text("Избранные").tag(WindowModel.Tab.favorites)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Новый проброс", systemImage: "plus", action: model.createTunnel)
                    .help("Новый проброс (⌘N)")
            }
        }
        .searchable(text: $model.search, isPresented: $model.isSearchPresented, placement: .toolbar, prompt: "Имя, порт, сервер")
        .sheet(item: $model.sheet) { sheet in
            switch sheet {
            case .editor(let tunnel, let isNew): EditorView(tunnel: tunnel, isNew: isNew, model: model)
            case .hostKey(let tunnel): HostKeyView(tunnel: tunnel, manager: manager)
            case .log(let tunnel): LogView(tunnel: tunnel, manager: manager)
            }
        }
        .alert("Не получилось", isPresented: isErrorPresented) {} message: { Text(model.errorText ?? "") }
        .alert("Остановить чужой проброс?", isPresented: isStopPresented, presenting: model.foreignToStop) { foreign in
            Button("Остановить", role: .destructive) { Task { await manager.stopForeign(foreign) } }
            Button("Отмена", role: .cancel) {}
        } message: { foreign in
            Text("Процесс ssh (PID \(String(foreign.identity.pid))) запустило не это приложение. Всё, что работает через него, потеряет связь.")
        }
        .onChange(of: manager.storageError) { _, error in
            if let error { model.errorText = error }
        }
    }

    /// Строка под заголовком окна.
    private var subtitle: String {
        let up = manager.upCount
        return up == 0 ? "Нет работающих пробросов" : "Работает: \(up) из \(manager.config.tunnels.count)"
    }

    /// Показано ли сообщение об ошибке.
    private var isErrorPresented: Binding<Bool> {
        Binding { model.errorText != nil } set: { if !$0 { model.errorText = nil } }
    }

    /// Показан ли вопрос об остановке чужого проброса.
    private var isStopPresented: Binding<Bool> {
        Binding { model.foreignToStop != nil } set: { if !$0 { model.foreignToStop = nil } }
    }
}
