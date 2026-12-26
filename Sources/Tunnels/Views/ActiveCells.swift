import SwiftUI
import TunnelsCore

/// Значок и название состояния.
struct PhaseLabel: View {
    let runtime: TunnelRuntime

    var body: some View {
        let appearance = PhaseAppearance(runtime.phase, health: runtime.health)
        Label {
            Text(appearance.text)
        } icon: {
            Image(systemName: appearance.symbol).foregroundStyle(appearance.color)
        }
        .lineLimit(1)
    }
}

/// Ячейка «Статус».
struct StatusCell: View {
    let row: ActiveRow

    var body: some View {
        switch row {
        case .own(_, let runtime): PhaseLabel(runtime: runtime)
        case .foreign:
            Label {
                Text("Открыт")
            } icon: {
                Image(systemName: "arrow.up.forward.app.fill").foregroundStyle(Color.secondary)
            }
            .help("Этот порт открыла другая программа")
        }
    }
}

/// Ячейка «Название»: имя и пояснение, если оно нужно.
struct NameCell: View {
    let row: ActiveRow
    let manager: TunnelManager

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            switch row {
            case .own(let tunnel, let runtime):
                Text(tunnel.name).bold().lineLimit(1)
                DetailText(runtime: runtime)
            case .foreign(let foreign):
                Text(foreignName(foreign)).bold().lineLimit(1)
                Text("Держит \(foreign.owner)").font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.vertical, Style.rowPadding)
    }

    /// Имя чужого проброса: берём из избранного, если там есть такой же порт.
    private func foreignName(_ foreign: ForeignTunnel) -> String {
        let ports = Set(foreign.forwards.map(\.listenPort))
        let names = manager.config.tunnels
            .filter { $0.forwards.contains { $0.kind != .remote && ports.contains($0.listenPort) } }.map(\.name)
        return names.isEmpty ? foreign.server?.host ?? "Порт \(String(foreign.forwards.first?.listenPort ?? 0))" : names.joined(separator: ", ")
    }
}

/// Пояснение под именем: причина ошибки, ожидание порта или ответ назначения.
struct DetailText: View {
    let runtime: TunnelRuntime

    var body: some View {
        if let text = PhaseText.detail(runtime.phase) {
            Text(text).font(.callout).foregroundStyle(.secondary).lineLimit(2).help(advice ?? text)
        } else if let text = runtime.health.text {
            Text(text)
                .font(.callout)
                .foregroundStyle(runtime.health.isProblem ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                .lineLimit(2)
                .help(text)
        }
    }

    /// Совет для всплывающей подсказки.
    private var advice: String? {
        switch runtime.phase {
        case .retrying(_, let failure), .failed(let failure): failure.advice
        default: nil
        }
    }
}

/// Ячейка «Проброс»: порт, стрелка, назначение. Щелчок по адресу копирует его.
struct RouteCell: View {
    let forwards: [Forward]
    let model: WindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(forwards) { ForwardRoute(forward: $0, model: model) }
        }
        .padding(.vertical, Style.rowPadding)
    }
}

/// Один проброс строкой: `127.0.0.1:5433 → db:5432`.
struct ForwardRoute: View {
    let forward: Forward
    let model: WindowModel

    var body: some View {
        HStack(spacing: Style.spacing) {
            Button {
                model.copy(forward.clientAddress)
            } label: {
                HStack(spacing: 4) {
                    Text(forward.isLoopbackOnly ? ":\(String(forward.listenPort))" : forward.clientAddress)
                        .font(.body.monospaced())
                        .bold()
                    if model.copiedAddress == forward.clientAddress {
                        Image(systemName: "checkmark").foregroundStyle(.green)
                    }
                }
            }
            .buttonStyle(.plain)
            .help("Скопировать \(forward.clientAddress)")
            .accessibilityLabel("Скопировать адрес \(forward.clientAddress)")
            if forward.kind == .dynamic || !forward.targetHost.isEmpty {
                Image(systemName: forward.kind.symbol).foregroundStyle(.tertiary).accessibilityLabel("ведёт к")
                Text(forward.targetDescription)
                    .font(.body.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help("\(forward.kind.title): \(forward.targetDescription)")
            }
        }
    }
}

/// Ячейка «Сервер».
struct ServerCell: View {
    let row: ActiveRow

    var body: some View {
        Text(text).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(text)
    }

    /// Сервер или прочерк, если снаружи его не видно.
    private var text: String {
        switch row {
        case .own(let tunnel, _): tunnel.server.displayName
        case .foreign(let foreign): foreign.server?.displayName ?? "—"
        }
    }
}

/// Ячейка «Работает»: время без секунд, чтобы строка не перерисовывалась постоянно.
struct UptimeCell: View {
    let row: ActiveRow

    var body: some View {
        if let since {
            TimelineView(.periodic(from: since, by: 60)) { context in
                Text(Self.format(context.date.timeIntervalSince(since))).monospacedDigit()
            }
            .help("С \(since.formatted(date: .abbreviated, time: .shortened))")
        } else {
            Text("—").foregroundStyle(.tertiary)
        }
    }

    /// Время начала работы.
    private var since: Date? {
        switch row {
        case .own(_, let runtime): if case .up(let since) = runtime.phase { since } else { nil }
        case .foreign(let foreign): foreign.identity.startDate
        }
    }

    /// Длительность словами: «5 мин», «2 ч 10 мин», «3 дн 4 ч».
    static func format(_ interval: TimeInterval) -> String {
        let minutes = max(0, Int(interval) / 60)
        return switch minutes {
        case 0: "< 1 мин"
        case ..<60: "\(minutes) мин"
        case ..<1440: "\(minutes / 60) ч \(minutes % 60) мин"
        default: "\(minutes / 1440) дн \(minutes % 1440 / 60) ч"
        }
    }
}

/// Кнопки в конце строки.
struct ActionsCell: View {
    let row: ActiveRow
    let model: WindowModel
    let manager: TunnelManager

    var body: some View {
        HStack(spacing: 4) {
            switch row {
            case .own(let tunnel, let runtime):
                if runtime.phase == .failed(.hostKeyUnknown) {
                    Button("Проверить ключ сервера", systemImage: "key") { model.sheet = .hostKey(tunnel) }.help("Проверить ключ сервера")
                } else if runtime.isUp {
                    Button("Проверить ответ", systemImage: "waveform.path.ecg") { manager.checkHealth(tunnel.id) }.help("Проверить ответ")
                } else {
                    Button("Подключить сейчас", systemImage: "arrow.clockwise") { manager.start(tunnel.id) }.help("Подключить сейчас")
                }
                Button("Выключить", systemImage: "stop.fill") { manager.stop(tunnel.id) }.help("Выключить")
            case .foreign(let foreign):
                if foreign.asTunnel != nil {
                    Button("Добавить в избранное", systemImage: "star") { model.saveForeign(foreign) }.help("Добавить в избранное")
                }
                if foreign.canStop {
                    Button("Остановить…", systemImage: "stop") { model.foreignToStop = foreign }.help("Остановить…")
                } else {
                    Button("Показать \(foreign.owner)", systemImage: "arrow.up.forward.app") { model.reveal(foreign) }.help("Показать \(foreign.owner)")
                }
            }
        }
        .buttonStyle(RowButtonStyle())
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}
