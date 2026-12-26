import Foundation

/// Читает имена серверов из `~/.ssh/config`, чтобы предложить их в форме.
///
/// Разбираются только имена: остальные настройки применит сам ssh, когда получит псевдоним.
public enum SSHConfigHosts {
    /// Имена из настоящего файла пользователя вместе с подключёнными через `Include`.
    public static func load(home: URL = .homeDirectory) -> [String] {
        let directory = home.appending(path: ".ssh")
        return hosts(in: directory.appending(path: "config"), sshDirectory: directory, depth: 0)
    }

    /// Рекурсивно читает файл; глубина ограничена, чтобы файлы, включающие друг друга, не зациклили разбор.
    private static func hosts(in file: URL, sshDirectory: URL, depth: Int) -> [String] {
        guard depth < 8, let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return parse(text) { pattern in
            includedFiles(pattern, sshDirectory: sshDirectory).flatMap {
                hosts(in: $0, sshDirectory: sshDirectory, depth: depth + 1)
            }
        }
    }

    /// Достаёт имена из текста. Шаблоны (`*`, `?`, `!`) пропускаются: подключиться к ним нельзя.
    static func parse(_ text: String, include: (String) -> [String] = { _ in [] }) -> [String] {
        var result: [String] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let words = line.trimmingCharacters(in: .whitespaces)
                .split { $0 == " " || $0 == "\t" || $0 == "=" }.map { $0.trimmingCharacters(in: ["\""]) }
            guard let keyword = words.first?.lowercased(), !keyword.hasPrefix("#") else { continue }
            let found: [String] = switch keyword {
            case "host": words.dropFirst().filter { !$0.contains { "*?!".contains($0) } }
            case "include": words.dropFirst().flatMap(include)
            default: []
            }
            for host in found where !result.contains(host) && TunnelValidator.isSafeHost(host) { result.append(host) }
        }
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
