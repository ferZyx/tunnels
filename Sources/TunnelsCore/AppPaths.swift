import Foundation

/// Где приложение хранит свои файлы.
public struct AppPaths: Sendable {
    public let directory: URL
    /// Подмена `~/.ssh/known_hosts` для проверок, чтобы не трогать настоящий файл.
    public let knownHostsOverride: String?

    /// Создаёт набор путей; недостающие папки появляются сразу и закрыты для других пользователей.
    public init(directory: URL, knownHostsOverride: String? = nil) throws {
        self.directory = directory
        self.knownHostsOverride = knownHostsOverride
        try FileManager.default.createDirectory(
            at: directory.appending(path: "logs"), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        chmod(directory.path, 0o700)
    }

    /// Пути по умолчанию. `TUNNELS_HOME` и `TUNNELS_KNOWN_HOSTS` нужны для проверок рядом с рабочей копией.
    public static func standard() throws -> AppPaths {
        let environment = ProcessInfo.processInfo.environment
        let directory = environment["TUNNELS_HOME"].map { URL(filePath: $0, directoryHint: .isDirectory) }
            ?? URL.applicationSupportDirectory.appending(path: "Tunnels", directoryHint: .isDirectory)
        return try AppPaths(directory: directory, knownHostsOverride: environment["TUNNELS_KNOWN_HOSTS"])
    }

    public var config: URL { directory.appending(path: "config.json") }
    public var runtime: URL { directory.appending(path: "runtime.json") }
    public var lock: URL { directory.appending(path: "app.lock") }
    /// Список знакомых серверов, куда добавляются подтверждённые ключи.
    public var knownHosts: URL {
        knownHostsOverride.map { URL(filePath: $0) } ?? URL.homeDirectory.appending(path: ".ssh/known_hosts")
    }

    /// Журнал ssh одного туннеля.
    func log(for id: UUID) -> URL { directory.appending(path: "logs/\(id.uuidString).log") }
}
