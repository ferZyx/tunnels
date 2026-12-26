import SwiftUI
import TunnelsCore

/// Строка сохранённого туннеля.
struct FavoriteRow: View {
    let tunnel: Tunnel
    let runtime: TunnelRuntime
    let model: WindowModel
    let manager: TunnelManager

    var body: some View {
        HStack(spacing: Style.columnSpacing) {
            Toggle("Включить «\(tunnel.name)»", isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .help(runtime.isWanted ? "Выключить" : "Включить")
            VStack(alignment: .leading, spacing: 2) {
                Text(tunnel.name).font(.headline).lineLimit(1)
                FavoriteStatus(tunnel: tunnel, runtime: runtime, model: model)
            }
            .frame(minWidth: Style.nameMinimum, maxWidth: .infinity, alignment: .leading)
            RouteCell(forwards: tunnel.forwards, model: model)
                .frame(minWidth: Style.routeMinimum, maxWidth: Style.routeMaximum, alignment: .leading)
            Text(tunnel.server.displayName)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(tunnel.server.displayName)
                .frame(width: Style.serverWidth, alignment: .leading)
            Toggle("При запуске", isOn: autoStart)
                .toggleStyle(.checkbox)
                .fixedSize()
                .help("Поднимать этот проброс при запуске приложения")
            HStack(spacing: 2) {
                Button("Изменить", systemImage: "pencil") { model.edit(tunnel) }.help("Изменить (⌘E)")
                Button("Копировать адрес", systemImage: "doc.on.doc") { model.copyAddress(tunnel) }
                    .help("Копировать адрес (⇧⌘C)")
            }
            .buttonStyle(RowButtonStyle())
        }
        .padding(.vertical, Style.rowPadding)
    }

    /// Привязка главного переключателя.
    private var isOn: Binding<Bool> {
        Binding { runtime.isWanted } set: { $0 ? manager.start(tunnel.id) : manager.stop(tunnel.id) }
    }

    /// Привязка к настройке автоподъёма.
    private var autoStart: Binding<Bool> {
        Binding { tunnel.autoStart } set: { manager.setAutoStart($0, for: tunnel.id) }
    }
}

/// Состояние под именем: значок, слово и причина.
struct FavoriteStatus: View {
    let tunnel: Tunnel
    let runtime: TunnelRuntime
    let model: WindowModel

    var body: some View {
        HStack(spacing: 6) {
            let appearance = PhaseAppearance(runtime.phase, health: runtime.health)
            Image(systemName: appearance.symbol).foregroundStyle(appearance.color).imageScale(.small)
            Text(PhaseText.detail(runtime.phase) ?? problem ?? appearance.text)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .help(PhaseText.detail(runtime.phase) ?? problem ?? appearance.text)
            if runtime.phase == .failed(.hostKeyUnknown) {
                Button("Проверить ключ…") { model.sheet = .hostKey(tunnel) }.buttonStyle(.link)
            }
        }
        .font(.callout)
    }

    /// Проблема с назначением у работающего туннеля.
    private var problem: String? { runtime.health.isProblem ? runtime.health.text : nil }
}
