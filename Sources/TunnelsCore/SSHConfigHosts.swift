import Foundation

/// Читает имена серверов из `~/.ssh/config`, чтобы предложить их в форме.
///
/// Разбираются только имена: остальные настройки применит сам ssh, когда получит псевдоним.
public enum SSHConfigHosts {
    /// Имена из настоящего файла пользователя вместе с подключёнными через `Include`.
    public static func load(home: URL = .homeDirectory) -> [String] {
        let directory = home.appending(path: ".ssh")
        var visited: Set<String> = []
        return hosts(in: directory.appending(path: "config"), sshDirectory: directory, visited: &visited)
    }

    /// Рекурсивно читает файл; `visited` хранит уже прочитанные файлы.
    ///
    /// Один файл читается ровно один раз: иначе `Include conf.d/*` в каждом из десятка файлов
    /// раздувает разбор в экспоненциальное число чтений, и форма кажется зависшей.
    private static func hosts(in file: URL, sshDirectory: URL, visited: inout Set<String>) -> [String] {
        // Ключ — разрешённый путь: один и тот же файл через симлинк или разные шаблоны читается один раз.
        guard visited.insert(file.resolvingSymlinksInPath().path).inserted,
              let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return parse(text) { pattern in
            includedFiles(pattern, sshDirectory: sshDirectory).flatMap {
                hosts(in: $0, sshDirectory: sshDirectory, visited: &visited)
            }
        }
    }

    /// Достаёт имена из текста. Шаблоны (`*`, `?`, `!`) пропускаются: подключиться к ним нельзя.
    static func parse(_ text: String, include: (String) -> [String] = { _ in [] }) -> [String] {
        var result: [String] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let words = tokens(String(line))
            guard let keyword = words.first?.lowercased() else { continue }
            let found: [String] = switch keyword {
            case "host": words.dropFirst().filter { !$0.contains { "*?!".contains($0) } }
            case "include": words.dropFirst().flatMap(include)
            default: []
            }
            for host in found where !result.contains(host) && TunnelValidator.isSafeHost(host) { result.append(host) }
        }
        return result
    }

    /// Режет строку на токены: пробелы и `=` разделяют, кавычки держат содержимое целым, `#` открывает комментарий.
    ///
    /// Кавычки нужны для путей с пробелами (`Include "my dir/*.conf"` — это один путь, а не два).
    /// Комментарием считается только `#` на границе токена: решётка внутри кавычек (`"a#b"`)
    /// и внутри слова (`conf#d`) — часть значения.
    private static func tokens(_ line: String) -> [String] {
        var result: [String] = []
        var current = ""
        var quoted = false
        for character in line {
            if character == "\"" {
                quoted.toggle()
            } else if !quoted && character == "#" && current.isEmpty {
                // Дальше строка — комментарий, читать её дальше незачем.
                return result
            } else if !quoted && (character == " " || character == "\t" || character == "=") {
                if !current.isEmpty { result.append(current); current = "" }
            } else {
                current.append(character)
            }
        }
        // Незакрытая кавычка не теряет токен: строка всё равно читается до конца.
        if !current.isEmpty { result.append(current) }
        return result
    }

    /// Раскрывает шаблон `Include`; относительные пути считаются от `~/.ssh`, как в самом ssh.
    private static func includedFiles(_ pattern: String, sshDirectory: URL) -> [URL] {
        let path = pattern.hasPrefix("/") || pattern.hasPrefix("~")
            ? SSHArguments.expandingTilde(pattern) : sshDirectory.appending(path: pattern).path
        var matches = glob_t()
        defer { globfree(&matches) }
        guard glob(path, 0, nil, &matches) == 0 else { return [] }
        return (0..<Int(matches.gl_pathc)).compactMap { index in
            matches.gl_pathv[index].map { URL(filePath: String(cString: $0)) }
        }
    }

    /// Личные ключи в `~/.ssh`: файлы, рядом с которыми лежит `.pub`. Содержимое ключей не читается.
    public static func privateKeys(home: URL = .homeDirectory) -> [String] {
        let directory = home.appending(path: ".ssh")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { $0.hasSuffix(".pub") }.map { String($0.dropLast(4)) }
            .filter(names.contains).sorted().map { "~/.ssh/\($0)" }
    }
}
