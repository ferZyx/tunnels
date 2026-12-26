import Foundation

/// Чтение и запись настроек и списка запущенных процессов.
public enum Storage {
    /// Файл списка туннелей для обмена.
    struct ExportFile: Codable {
        var version = 1
        var tunnels: [Tunnel]
    }

    /// Ошибка чтения файла обмена.
    public struct ImportError: LocalizedError {
        let text: String
        public var errorDescription: String? { text }
    }

    /// Запись о работающем ssh, по которой его узнаёт следующий экземпляр приложения.
    struct RunningProcess: Codable, Equatable {
        var identity: ProcessInspector.Identity
        /// `nil`, если туннель ещё подключался.
        var upSince: Date?
    }

    /// Что работало в момент записи. Файл существует, только пока приложение запущено (или упало).
    struct RuntimeState: Codable, Equatable {
        var wanted: [UUID] = []
        var processes: [UUID: RunningProcess] = [:]
    }

    /// Читает настройки. Испорченный файл откладывается в сторону, а не затирается.
    static func loadConfig(from url: URL) -> AppConfig {
        guard let data = try? Data(contentsOf: url) else { return AppConfig() }
        if let config = try? JSONDecoder().decode(AppConfig.self, from: data) { return config }
        let backup = url.deletingPathExtension().appendingPathExtension("broken-\(Int(Date.now.timeIntervalSince1970)).json")
        try? FileManager.default.moveItem(at: url, to: backup)
        return AppConfig()
    }

    /// Записывает JSON целиком и закрывает его от других пользователей.
    static func save(_ value: some Encodable, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(value).write(to: url, options: .atomic)
        chmod(url.path, 0o600)
    }

    /// Читает список запущенных процессов прошлого экземпляра.
    static func loadRuntime(from url: URL) -> RuntimeState? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(RuntimeState.self, from: $0) }
    }

    /// Готовит файл для переноса туннелей на другой Mac. Путей к ключам в нём нет: они у каждого свои.
    public static func exportData(_ tunnels: [Tunnel]) throws -> Data {
        let portable = tunnels.map { tunnel in
            var copy = tunnel
            copy.server.keyPath = ""
            return copy
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(ExportFile(tunnels: portable))
    }

    /// Читает файл обмена. Идентификаторы выдаются заново, автозапуск выключается:
    /// чужой файл не должен сам открывать подключения.
    public static func importTunnels(from data: Data) throws -> [Tunnel] {
        guard let file = try? JSONDecoder().decode(ExportFile.self, from: data) else {
            throw ImportError(text: "Это не файл со списком пробросов.")
        }
        return try file.tunnels.map { source in
            var tunnel = source
            tunnel.id = UUID()
            tunnel.autoStart = false
            tunnel.forwards = source.forwards.map { forward in
                var copy = forward
                copy.id = UUID()
                return copy
            }
            if let issue = TunnelValidator.issues(in: tunnel).first {
                throw ImportError(text: "«\(tunnel.name)»: \(issue)")
            }
            return tunnel
        }
    }
}
