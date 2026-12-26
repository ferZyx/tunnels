import SwiftUI
import TunnelsCore

/// Единые размеры и цвета интерфейса.
enum Style {
    static let rowPadding = 6.0
    static let spacing = 8.0
    static let sheetWidth = 580.0
    static let columnSpacing = 12.0
    /// Самое узкое окно, в котором строки помещаются целиком.
    static let minimumWindow = CGSize(width: 900, height: 400)
    /// Ширины колонок. Свободное место делят только имя и проброс, поэтому шапка и строки всегда совпадают.
    static let statusWidth = 124.0
    static let nameMinimum = 130.0
    static let routeMinimum = 236.0
    static let routeMaximum = 380.0
    static let serverWidth = 172.0
    static let uptimeWidth = 84.0
    static let actionsWidth = 56.0
    static let logSize = CGSize(width: 720, height: 420)
}

/// Как показать состояние: цвет всегда продублирован формой значка и словом.
struct PhaseAppearance {
    let symbol: String
    let color: Color
    let text: String

    /// Подбирает вид для своего туннеля. Туннель, за которым никто не отвечает, зелёным не показываем.
    init(_ phase: TunnelPhase, health: TunnelHealth) {
        if case .up = phase, health.isProblem {
            (symbol, color, text) = ("exclamationmark.circle.fill", .orange, "Нет ответа")
            return
        }
        text = PhaseText.short(phase)
        (symbol, color) = switch phase {
        case .stopped: ("circle", .secondary)
        case .connecting: ("arrow.triangle.2.circlepath.circle.fill", .blue)
        case .waitingPort: ("hourglass.circle.fill", .yellow)
        case .up: ("checkmark.circle.fill", .green)
        case .retrying: ("arrow.clockwise.circle.fill", .orange)
        case .failed: ("exclamationmark.triangle.fill", .red)
        }
    }
}

extension TunnelHealth {
    /// Подпись под именем работающего туннеля; `nil`, если сказать нечего.
    var text: String? {
        switch self {
        case .unknown: nil
        case .checking: "Проверяю ответ…"
        case .answering: "Назначение отвечает"
        case .refused: "Сервер не видит адрес назначения"
        case .silent: "Порт открыт, но назначение молчит"
        }
    }

    /// Стоит ли обратить внимание.
    var isProblem: Bool { self == .refused || self == .silent }
}

extension ForwardKind {
    /// Название вида проброса.
    var title: String {
        switch self {
        case .local: "Локальный"
        case .remote: "Обратный"
        case .dynamic: "SOCKS-прокси"
        }
    }

    /// Объяснение простыми словами.
    var explanation: String {
        switch self {
        case .local: "Порт на этом Mac ведёт к адресу, который виден с сервера."
        case .remote: "Порт на сервере ведёт к адресу, который виден с этого Mac."
        case .dynamic: "Программы на этом Mac выходят в сеть через сервер."
        }
    }

    /// Стрелка: в какую сторону идут подключения.
    var symbol: String {
        switch self {
        case .local: "arrow.right"
        case .remote: "arrow.left"
        case .dynamic: "globe"
        }
    }
}
