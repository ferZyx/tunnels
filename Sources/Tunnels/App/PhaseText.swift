import AppKit
import TunnelsCore

/// Короткие подписи состояний, общие для окна и меню.
enum PhaseText {
    /// Состояние в двух-трёх словах.
    static func short(_ phase: TunnelPhase) -> String {
        switch phase {
        case .stopped: "Выключен"
        case .connecting: "Подключение…"
        case .waitingPort: "Ждёт порт"
        case .up: "Работает"
        case .retrying: "Повтор…"
        case .failed: "Ошибка"
        }
    }

    /// Пояснение к состоянию, если оно нужно.
    static func detail(_ phase: TunnelPhase) -> String? {
        switch phase {
        case .waitingPort(let holder): "\(holder.text). Подключится, когда порт освободится"
        case .retrying(_, let failure), .failed(let failure): failure.title
        default: nil
        }
    }
}

/// Работа с буфером обмена.
enum Clipboard {
    /// Кладёт строку в буфер обмена.
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
