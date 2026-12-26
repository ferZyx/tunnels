import Foundation

/// Причина, по которой туннель не работает, понятным языком.
public enum SSHFailure: Equatable, Sendable {
    case portBusy
    case portForbidden
    case remotePortDenied
    case authRejected
    case keyUnusable
    case hostKeyUnknown
    case hostKeyChanged
    case nameNotResolved
    case timeout
    case refused
    case unreachable
    case connectionLost
    case invalidSettings(String)
    case other(String)

    /// Определяет причину по тому, что ssh написал перед выходом.
    public static func classify(log: String) -> SSHFailure {
        // Строки «channel N: open failed» — отказ одного подключения за туннелем, а не самого туннеля.
        let lines = log.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.hasPrefix("channel ") }
        /// Есть ли в выводе хотя бы одна из фраз.
        func has(_ needles: String...) -> Bool {
            lines.contains { line in needles.contains { line.localizedCaseInsensitiveContains($0) } }
        }
        // Порядок важен: сначала точные причины, потом общие последствия вроде «Connection closed».
        if has("IDENTIFICATION HAS CHANGED") { return .hostKeyChanged }
        if has("host key is known for", "Host key verification failed") { return .hostKeyUnknown }
        if lines.contains(where: { $0.hasPrefix("bind [") && $0.contains("Permission denied") }) { return .portForbidden }
        if has("Address already in use", "cannot listen to port") { return .portBusy }
        if has("remote port forwarding failed") { return .remotePortDenied }
        if has("UNPROTECTED PRIVATE KEY", "no such identity", "Identity file", "Load key") { return .keyUnusable }
        if has("Permission denied (", "Too many authentication failures", "No supported authentication methods") {
            return .authRejected
        }
        if has("Could not resolve hostname") { return .nameNotResolved }
        if has("Timeout, server") { return .connectionLost }
        if has("timed out") { return .timeout }
        if has("Connection refused") { return .refused }
        if has("No route to host", "Network is unreachable", "Host is down", "Network is down") { return .unreachable }
        if has("Connection closed", "Connection reset", "Broken pipe", "Connection to") { return .connectionLost }
        // Служебные сообщения об успехе причиной быть не могут.
        let last = lines.last { !$0.hasPrefix("Authenticated to") && !$0.hasPrefix("Authenticated using") }
        return last.map { .other($0) } ?? .connectionLost
    }

    /// Короткая причина для строки таблицы.
    public var title: String {
        switch self {
        case .portBusy: "Порт занят"
        case .portForbidden: "Порт до 1024 занимать нельзя"
        case .remotePortDenied: "Сервер не открыл порт"
        case .authRejected: "Ключ не принят"
        case .keyUnusable: "Не удалось использовать ключ"
        case .hostKeyUnknown: "Незнакомый сервер"
        case .hostKeyChanged: "Ключ сервера изменился"
        case .nameNotResolved: "Адрес не найден"
        case .timeout: "Сервер не отвечает"
        case .refused: "Сервер отклонил подключение"
        case .unreachable: "Нет пути до сервера"
        case .connectionLost: "Связь оборвалась"
        case .invalidSettings: "Ошибка в настройках"
        case .other: "Ошибка ssh"
        }
    }

    /// Что с этим делать.
    public var advice: String {
        switch self {
        case .portBusy: "Порт уже занимает другая программа."
        case .portForbidden: "Порты до 1024 система бережёт для служб. Выберите порт больше 1024."
        case .remotePortDenied: "Порт на сервере занят или сервер запрещает обратные пробросы."
        case .authRejected: "Сервер не принял ключ. Проверьте пользователя и ключ, а ключ с паролем добавьте в ssh-agent."
        case .keyUnusable: "Файл ключа не найден, открыт для чужих или закрыт паролем. Проверьте путь или добавьте ключ в ssh-agent."
        case .hostKeyUnknown: "Этот Mac ещё не подключался к серверу. Сверьте отпечаток ключа и подтвердите его."
        case .hostKeyChanged:
            "Ключ не совпадает с запомненным. Так бывает после переустановки сервера или при подмене. Уточните у администратора."
        case .nameNotResolved: "Проверьте адрес сервера и подключение к интернету."
        case .timeout: "Проверьте адрес, порт SSH и VPN."
        case .refused: "По этому адресу никто не принимает SSH. Проверьте порт."
        case .unreachable: "Проверьте сеть или VPN."
        case .connectionLost: "Приложение подключится снова само."
        case .invalidSettings(let text), .other(let text): text
        }
    }

    /// Как поступать после такой ошибки.
    var recovery: Recovery {
        switch self {
        case .hostKeyUnknown, .hostKeyChanged, .invalidSettings, .portForbidden, .keyUnusable: .needsUser
        // Частые попытки с отвергнутым ключом сервер может принять за подбор и заблокировать адрес.
        case .authRejected, .remotePortDenied: .retrySlowly
        case .portBusy: .waitForPort
        default: .retry
        }
    }

    /// Варианты поведения после ошибки.
    enum Recovery { case retry, retrySlowly, waitForPort, needsUser }
}
