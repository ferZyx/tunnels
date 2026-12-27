import Foundation

/// Понимает готовую команду `ssh …`: из буфера обмена или из списка процессов.
public enum SSHCommandParser {
    /// Что удалось узнать из команды.
    public struct Result: Equatable, Sendable {
        public var server = Server()
        public var forwards: [Forward] = []
    }

    /// Ключи ssh, после которых идёт значение.
    private static let optionsWithValue = Set("BbcDEeFIiJLlmOoPpQRSWw")

    /// Разбирает строку из терминала; `nil`, если это не команда ssh с адресом сервера.
    public static func parse(command: String) -> Result? {
        var words = shellWords(command)
        // Из инструкции копируют команду вместе с приглашением, `sudo` и переменными окружения.
        while let first = words.first, first == "$" || first == "%" || first == "#" || first == "sudo" || isAssignment(first) {
            words.removeFirst()
        }
        // Программа должна стоять первой: `echo ssh host` — не команда ssh.
        guard let program = words.first.map({ ($0 as NSString).lastPathComponent }), ["ssh", "autossh"].contains(program) else { return nil }
        words.removeFirst()
        return parseArguments(words, program: program)
    }

    /// Разбирает аргументы без имени программы.
    public static func parse(arguments: [String]) -> Result? {
        parseArguments(arguments, program: "ssh")
    }

    /// Разбирает аргументы; у `autossh` ключ `-M` принимает значение, у `ssh` — нет.
    private static func parseArguments(_ arguments: [String], program: String) -> Result? {
        var result = Result()
        var destination: String?
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            index += 1
            if argument == "--" { continue }
            guard argument.hasPrefix("-"), argument.count > 1 else {
                // Первое слово без дефиса — адрес, следующее — уже команда на сервере.
                if destination != nil { break }
                destination = argument
                continue
            }
            // Ключи без значения можно склеивать: -fNL 8080:db:80.
            var flags = argument.dropFirst()
            while let flag = flags.first {
                flags = flags.dropFirst()
                // autossh мониторит соединение через `-M порт`.
                let takesValue = optionsWithValue.contains(flag) || (program == "autossh" && flag == "M")
                guard takesValue else { continue }
                var value = String(flags)
                if value.isEmpty, index < arguments.count {
                    value = arguments[index]
                    index += 1
                }
                apply(flag: flag, value: value, to: &result)
                break
            }
        }
        guard var destination else { return nil }
        if destination.hasPrefix("ssh://") {
            destination.removeFirst(6)
            guard let parsed = TunnelValidator.parseDestination(destination) else { return nil }
            result.server.host = parsed.host
            if !parsed.user.isEmpty { result.server.user = parsed.user }
            if let port = parsed.port { result.server.port = port }
        } else if let at = destination.lastIndex(of: "@") {
            result.server.user = String(destination[..<at])
            result.server.host = String(destination[destination.index(after: at)...])
        } else {
            result.server.host = destination
        }
        return result
    }

    /// Применяет один ключ со значением.
    private static func apply(flag: Character, value: String, to result: inout Result) {
        switch flag {
        case "L": if let forward = parseForward(value, kind: .local) { result.forwards.append(forward) }
        case "R": if let forward = parseForward(value, kind: .remote) { result.forwards.append(forward) }
        case "D": if let forward = parseForward(value, kind: .dynamic) { result.forwards.append(forward) }
        case "p": result.server.port = Int(value)
        case "l": result.server.user = value
        case "i": result.server.keyPath = value
        case "J": result.server.jumpHost = value
        case "o": applyOption(value, to: &result)
        default: break
        }
    }

    /// Слово вида `ИМЯ=значение` — переменная окружения перед командой.
    private static func isAssignment(_ word: String) -> Bool {
        guard let equal = word.firstIndex(of: "="), equal > word.startIndex else { return false }
        let name = word[..<equal]
        guard name.first! != "-" else { return false }
        return name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    /// Применяет настройку вида `-o Port=2222`.
    private static func applyOption(_ option: String, to result: inout Result) {
        // Название может быть отделено от значения «=» или пробелом, вокруг — любые пробелы.
        guard let separator = option.firstIndex(where: { $0 == "=" || $0.isWhitespace }) else { return }
        let name = String(option[..<separator]).trimmingCharacters(in: .whitespaces)
        // После пробела значение может начинаться с «=»: `Port = 2222`.
        let value = String(String(option[option.index(after: separator)...]).drop(while: { $0 == "=" || $0.isWhitespace }))
        guard !name.isEmpty, !value.isEmpty else { return }
        // В настройках назначение отделено пробелом, в ключах — двоеточием; пробелов может быть несколько.
        let forward = collapseSpaces(value)
        switch name.lowercased() {
        case "port": result.server.port = Int(value)
        case "user": result.server.user = value
        case "identityfile": result.server.keyPath = value
        case "proxyjump": result.server.jumpHost = value
        case "localforward": apply(flag: "L", value: forward, to: &result)
        case "remoteforward": apply(flag: "R", value: forward, to: &result)
        case "dynamicforward": apply(flag: "D", value: forward, to: &result)
        default: break
        }
    }

    /// Разбирает `[адрес:]порт:хост:порт` или `[адрес:]порт` для SOCKS. Сокеты-файлы не поддерживаются.
    static func parseForward(_ text: String, kind: ForwardKind) -> Forward? {
        guard let parts = splitAddress(text) else { return nil }
        if kind == .dynamic {
            guard parts.count == 1 || parts.count == 2, let port = Int(parts[parts.count - 1]) else { return nil }
            // Пустое слово перед «:» — слушать на всех адресах, как и в `-L :порт:адрес:порт`.
            let address = parts.count == 2 ? (parts[0].isEmpty ? "*" : parts[0]) : "127.0.0.1"
            return Forward(kind: kind, listenAddress: address, listenPort: port)
        }
        guard parts.count == 3 || parts.count == 4,
            let listenPort = Int(parts[parts.count - 3]), let targetPort = Int(parts[parts.count - 1])
        else { return nil }
        let address = parts.count == 4 ? (parts[0].isEmpty ? "*" : parts[0]) : "127.0.0.1"
        return Forward(
            kind: kind, listenAddress: address, listenPort: listenPort,
            targetHost: parts[parts.count - 2], targetPort: targetPort)
    }

    /// Меняет каждую группу пробелов на одно двоеточие: `8080   db:80` → `8080:db:80`.
    private static func collapseSpaces(_ text: String) -> String {
        var result = ""
        var inSpaces = false
        for character in text {
            if character.isWhitespace {
                inSpaces = true
            } else {
                if inSpaces, !result.isEmpty { result.append(":") }
                inSpaces = false
                result.append(character)
            }
        }
        return result
    }

    /// Делит адрес по двоеточиям, не трогая IPv6 в квадратных скобках.
    private static func splitAddress(_ text: String) -> [String]? {
        guard !text.contains("/") else { return nil }
        var parts = [""]
        var insideBrackets = false
        for character in text {
            switch character {
            case "[": insideBrackets = true
            case "]": insideBrackets = false
            case ":" where !insideBrackets: parts.append("")
            default: parts[parts.count - 1].append(character)
            }
        }
        return insideBrackets ? nil : parts
    }

    /// Делит строку на слова по правилам оболочки: кавычки, обратная косая черта, перенос строки.
    static func shellWords(_ text: String) -> [String] {
        var words: [String] = []
        var current: String?
        var quote: Character?
        var escaped = false
        for character in text {
            if escaped {
                escaped = false
                // «\» перед переносом строки просто продолжает команду.
                if !character.isNewline { current = (current ?? "") + String(character) }
            } else if character == "\\", quote != "'" {
                escaped = true
            } else if let open = quote {
                if character == open { quote = nil } else { current = (current ?? "") + String(character) }
            } else if character == "'" || character == "\"" {
                quote = character
                current = current ?? ""
            } else if character.isWhitespace {
                if let word = current { words.append(word) }
                current = nil
            } else {
                current = (current ?? "") + String(character)
            }
        }
        if let word = current { words.append(word) }
        return words
    }
}
