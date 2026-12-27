import Foundation

/// Проверяет туннель до сохранения и до запуска ssh.
///
/// Проверка нужна не только для подсказок: файл импорта мог написать кто угодно, а значение,
/// похожее на параметр ssh (`-oProxyCommand=…`), превратилось бы в запуск чужой команды.
public enum TunnelValidator {
    /// Возвращает понятные замечания; пустой список означает, что туннель можно запускать.
    public static func issues(in tunnel: Tunnel) -> [String] {
        var issues: [String] = []
        if tunnel.name.trimmingCharacters(in: .whitespaces).isEmpty { issues.append("Укажите название") }
        if tunnel.server.host.isEmpty {
            issues.append("Укажите адрес сервера")
        } else if !isSafeHost(tunnel.server.host) {
            issues.append("Адрес сервера содержит недопустимые символы")
        }
        if !tunnel.server.user.isEmpty, !isSafeUser(tunnel.server.user) {
            issues.append("Имя пользователя содержит недопустимые символы")
        }
        if let port = tunnel.server.port, !isPort(port) { issues.append("Порт SSH: от 1 до 65535") }
        if !tunnel.server.jumpHost.isEmpty, parseJumpHosts(tunnel.server.jumpHost) == nil {
            issues.append("Промежуточный сервер: формат user@host:port, несколько через запятую")
        }
        if tunnel.server.keyPath.contains(where: \.isNewline) { issues.append("Путь к ключу содержит перенос строки") }
        if tunnel.forwards.isEmpty { issues.append("Добавьте хотя бы один проброс") }
        for (index, forward) in tunnel.forwards.enumerated() {
            let prefix = tunnel.forwards.count > 1 ? "Проброс \(index + 1): " : ""
            issues += self.issues(in: forward).map { prefix + $0 }
        }
        issues += duplicatePorts(in: tunnel.forwards).map { "Порт \($0) указан дважды" }
        return issues
    }

    /// Замечания к одному пробросу.
    static func issues(in forward: Forward) -> [String] {
        var issues: [String] = []
        if !isPort(forward.listenPort) {
            issues.append(forward.kind == .remote ? "укажите порт на сервере" : "укажите порт на этом Mac")
        }
        if forward.listenAddress != "*", !isSafeHost(forward.listenAddress) {
            issues.append("недопустимый адрес, на котором открывается порт")
        }
        if forward.kind != .dynamic {
            if !isSafeHost(forward.targetHost) { issues.append("укажите адрес назначения") }
            if !isPort(forward.targetPort) { issues.append("укажите порт назначения") }
        }
        return issues
    }

    /// Порты, которые внутри одного туннеля заняты дважды. Порты на сервере и на Mac считаются отдельно.
    ///
    /// Адреса сравниваются не как строки: `localhost` и `127.0.0.1` занимают один и тот же порт,
    /// поэтому сравнение идёт через пересечение адресов, а не через равенство текста.
    static func duplicatePorts(in forwards: [Forward]) -> [Int] {
        // Почему список, а не Set: порядок замечаний должен соответствовать первому обнаруженному повтору.
        // Храним по ключу «сторона:порт» все уже встреченные адреса: пересечение не обязательно
        // с последним адресом (например, `localhost` и `::1` конфликтуют, а `127.0.0.1` и `::1` — нет).
        var seen: [String: [String]] = [:]
        var duplicates: [Int] = []
        for forward in forwards where isPort(forward.listenPort) {
            let side = forward.kind == .remote ? "server" : "mac"
            let key = "\(side):\(forward.listenPort)"
            let address = normalizedAddress(forward.listenAddress)
            if (seen[key] ?? []).contains(where: { addressesConflict($0, address) }),
               !duplicates.contains(forward.listenPort) {
                duplicates.append(forward.listenPort)
            }
            seen[key, default: []].append(address)
        }
        return duplicates
    }

    /// Приводит адрес к сравниваемому виду: нижний регистр и IPv6 без скобок.
    ///
    /// `[::1]` в конфиге и `::1` — один и тот же адрес; регистр `LocalHost` не меняет смысл.
    static func normalizedAddress(_ address: String) -> String {
        let lower = address.lowercased()
        if lower.hasPrefix("["), lower.hasSuffix("]") { return String(lower.dropFirst().dropLast()) }
        return lower
    }

    /// Пересекаются ли два нормализованных адреса: займут ли они один порт.
    static func addressesConflict(_ a: String, _ b: String) -> Bool {
        // `*` слушает все интерфейсы и пересекается с любым адресом.
        if a == "*" || b == "*" { return true }
        if a == b { return true }
        // `0.0.0.0` пересекается с любым IPv4 и с `localhost` (его IPv4-часть).
        if a == "0.0.0.0" || b == "0.0.0.0" {
            let other = a == "0.0.0.0" ? b : a
            return isIPv4Literal(other) || other == "localhost"
        }
        // `::` пересекается с любым IPv6 и с `localhost` (его IPv6-частью).
        if a == "::" || b == "::" {
            let other = a == "::" ? b : a
            return other.contains(":") || other == "localhost"
        }
        // `localhost` занимает и `127.0.0.1`, и `::1`; сами лупбэки друг другу не мешают.
        if a == "localhost" || b == "localhost" {
            let other = a == "localhost" ? b : a
            return other == "127.0.0.1" || other == "::1"
        }
        return false
    }

    /// Похожа ли строка на адрес IPv4: только цифры и точки.
    ///
    /// Точной проверки не нужно: здесь важно лишь отличить IPv4 от имени и от IPv6.
    static func isIPv4Literal(_ address: String) -> Bool {
        !address.isEmpty && address.contains(".") && address.allSatisfy { $0 == "." || $0.isNumber }
    }

    /// Допустим ли номер порта.
    static func isPort(_ value: Int) -> Bool { (1...65535).contains(value) }

    /// Безопасно ли передавать строку в ssh как адрес.
    static func isSafeHost(_ host: String) -> Bool {
        guard !host.isEmpty, !host.hasPrefix("-") else { return false }
        return host.unicodeScalars.allSatisfy { scalar in
            CharacterSet.alphanumerics.contains(scalar) || "._:-[]".unicodeScalars.contains(scalar)
        }
    }

    /// Безопасно ли передавать строку в ssh как имя пользователя.
    static func isSafeUser(_ user: String) -> Bool {
        guard !user.isEmpty, !user.hasPrefix("-") else { return false }
        return user.unicodeScalars.allSatisfy { scalar in
            CharacterSet.alphanumerics.contains(scalar) || "._-+\\@".unicodeScalars.contains(scalar)
        }
    }

    /// Разбирает цепочку промежуточных серверов; `nil`, если запись неверна.
    public static func parseJumpHosts(_ text: String) -> [Server]? {
        var servers: [Server] = []
        for part in text.split(separator: ",", omittingEmptySubsequences: false) {
            guard let server = parseDestination(part.trimmingCharacters(in: .whitespaces)) else { return nil }
            servers.append(server)
        }
        return servers.isEmpty ? nil : servers
    }

    /// Разбирает `user@host:port`; порт и пользователь необязательны, IPv6 с портом пишется в скобках.
    static func parseDestination(_ text: String) -> Server? {
        var rest = text
        var server = Server()
        if let at = rest.lastIndex(of: "@") {
            server.user = String(rest[..<at])
            rest = String(rest[rest.index(after: at)...])
            guard isSafeUser(server.user) else { return nil }
        }
        if rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
            server.host = String(rest[rest.index(after: rest.startIndex)..<close])
            let tail = rest[rest.index(after: close)...]
            if !tail.isEmpty {
                guard tail.hasPrefix(":"), let port = Int(tail.dropFirst()), isPort(port) else { return nil }
                server.port = port
            }
        } else if rest.count(where: { $0 == ":" }) == 1, let colon = rest.firstIndex(of: ":") {
            server.host = String(rest[..<colon])
            guard let port = Int(rest[rest.index(after: colon)...]), isPort(port) else { return nil }
            server.port = port
        } else {
            server.host = rest
        }
        return isSafeHost(server.host) ? server : nil
    }
}
