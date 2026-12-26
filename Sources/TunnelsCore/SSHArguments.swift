import Foundation

/// Собирает аргументы для системного `/usr/bin/ssh`.
///
/// Аргументы всегда передаются массивом, без командной оболочки, поэтому пробелы
/// и спецсимволы в значениях не могут превратиться в отдельную команду.
public enum SSHArguments {
    public static let executable = "/usr/bin/ssh"

    /// Настройки, одинаковые для всех туннелей.
    static let commonOptions = [
        // Никаких вопросов в никуда: нет ключа — сразу понятная ошибка.
        "BatchMode=yes",
        // Незнакомый сервер ssh не примет сам, ключ подтверждает пользователь в приложении.
        "StrictHostKeyChecking=yes",
        // Не удалось открыть порт — это ошибка, а не «живой» туннель без проброса.
        "ExitOnForwardFailure=yes",
        // Обрыв связи замечаем примерно за 45 секунд.
        "ServerAliveInterval=15",
        "ServerAliveCountMax=3",
        "ConnectTimeout=15",
        // Отдельное соединение: чужой общий канал из ~/.ssh/config не должен забрать наши порты.
        "ControlMaster=no",
        "ControlPath=none",
        // Процесс обязан оставаться нашим, а не уходить в фон.
        "ForkAfterAuthentication=no",
        "PermitLocalCommand=no",
        "ForwardAgent=no",
        "ForwardX11=no",
        // На этом уровне ssh пишет «Authenticated to …» и причину каждого отказа за туннелем.
        "LogLevel=VERBOSE",
    ]

    /// Аргументы запуска туннеля. `knownHostsFile` подменяет список знакомых серверов в тестах.
    public static func arguments(for tunnel: Tunnel, knownHostsFile: String? = nil) -> [String] {
        var arguments = ["-N", "-T"]
        for option in commonOptions { arguments += ["-o", option] }
        if let knownHostsFile { arguments += ["-o", "UserKnownHostsFile=\"\(knownHostsFile)\""] }
        arguments += connectionArguments(for: tunnel.server)
        for forward in tunnel.forwards { arguments += forwardArguments(for: forward) }
        return arguments + ["--", tunnel.server.host]
    }

    /// Порт, пользователь, ключ и промежуточные серверы.
    static func connectionArguments(for server: Server) -> [String] {
        var arguments: [String] = []
        if let port = server.port { arguments += ["-p", String(port)] }
        if !server.user.isEmpty { arguments += ["-l", server.user] }
        if !server.keyPath.isEmpty {
            // IdentitiesOnly: сервер увидит только выбранный ключ, а не все ключи агента подряд.
            arguments += ["-i", expandingTilde(server.keyPath), "-o", "IdentitiesOnly=yes"]
        }
        if !server.jumpHost.isEmpty {
            arguments += ["-J", server.jumpHost.replacing(" ", with: "")]
        }
        return arguments
    }

    /// Аргументы одного проброса.
    static func forwardArguments(for forward: Forward) -> [String] {
        let listen = "\(Forward.bracketed(forward.listenAddress)):\(forward.listenPort)"
        let target = "\(Forward.bracketed(forward.targetHost)):\(forward.targetPort)"
        return switch forward.kind {
        case .local: ["-L", "\(listen):\(target)"]
        case .remote: ["-R", "\(listen):\(target)"]
        case .dynamic: ["-D", listen]
        }
    }

    /// Короткая команда для терминала: без служебных настроек, с экранированием.
    public static func shellCommand(for tunnel: Tunnel) -> String {
        var arguments = ["ssh", "-N"] + connectionArguments(for: tunnel.server)
        for forward in tunnel.forwards { arguments += forwardArguments(for: forward) }
        return (arguments + [tunnel.server.host]).map(shellQuoted).joined(separator: " ")
    }

    /// Заключает аргумент в кавычки, если в нём есть символы, важные для оболочки.
    static func shellQuoted(_ argument: String) -> String {
        let safe = argument.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0) || "@%+=:,./-_".unicodeScalars.contains($0)
        }
        return safe && !argument.isEmpty ? argument : "'\(argument.replacing("'", with: "'\\''"))'"
    }

    /// Раскрывает `~` в пути: ssh получает аргументы без оболочки и сам этого не сделает.
    static func expandingTilde(_ path: String) -> String {
        (path as NSString).expandingTildeInPath
    }

    /// Окружение для ssh: только нужное. Окно запроса пароля запрещено, паролей приложение не знает.
    public static func environment() -> [String: String] {
        let inherited = ProcessInfo.processInfo.environment
        var result = ["LC_ALL": "C", "SSH_ASKPASS_REQUIRE": "never"]
        for key in ["HOME", "USER", "LOGNAME", "PATH", "TMPDIR", "SSH_AUTH_SOCK"] {
            result[key] = inherited[key]
        }
        return result
    }
}
