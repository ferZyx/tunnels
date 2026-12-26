import Foundation

/// Вид проброса порта.
public enum ForwardKind: String, Codable, CaseIterable, Sendable {
    /// Порт на этом Mac ведёт к адресу за сервером (`ssh -L`).
    case local
    /// Порт на сервере ведёт к адресу на этом Mac (`ssh -R`).
    case remote
    /// SOCKS-прокси на этом Mac, адрес выбирает программа (`ssh -D`).
    case dynamic
}

/// Один проброс порта внутри туннеля.
public struct Forward: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var kind: ForwardKind
    /// Адрес, на котором открывается порт. По умолчанию только этот компьютер.
    public var listenAddress: String
    public var listenPort: Int
    public var targetHost: String
    public var targetPort: Int

    /// Создаёт проброс; значения по умолчанию безопасны: слушаем только `127.0.0.1`.
    public init(
        id: UUID = UUID(), kind: ForwardKind = .local, listenAddress: String = "127.0.0.1",
        listenPort: Int = 0, targetHost: String = "127.0.0.1", targetPort: Int = 0
    ) {
        self.id = id
        self.kind = kind
        self.listenAddress = listenAddress
        self.listenPort = listenPort
        self.targetHost = targetHost
        self.targetPort = targetPort
    }

    /// Читает проброс, подставляя значения по умолчанию вместо пропущенных полей.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = try values.decodeIfPresent(ForwardKind.self, forKey: .kind) ?? .local
        listenAddress = try values.decodeIfPresent(String.self, forKey: .listenAddress) ?? "127.0.0.1"
        listenPort = try values.decode(Int.self, forKey: .listenPort)
        targetHost = try values.decodeIfPresent(String.self, forKey: .targetHost) ?? "127.0.0.1"
        targetPort = try values.decodeIfPresent(Int.self, forKey: .targetPort) ?? 0
    }

    /// Открыт ли порт только для этого компьютера.
    public var isLoopbackOnly: Bool {
        ["127.0.0.1", "localhost", "::1"].contains(listenAddress)
    }

    /// Адрес, который вставляют в программу: `127.0.0.1:5432`.
    public var clientAddress: String {
        let host = ["*", "0.0.0.0", "::", ""].contains(listenAddress) ? "127.0.0.1" : listenAddress
        return "\(Self.bracketed(host)):\(listenPort)"
    }

    /// Куда ведёт проброс, для показа в интерфейсе.
    public var targetDescription: String {
        kind == .dynamic ? "SOCKS-прокси" : "\(Self.bracketed(targetHost)):\(targetPort)"
    }

    /// Совпадают ли пробросы по смыслу (без учёта внутреннего идентификатора).
    public func isEquivalent(to other: Forward) -> Bool {
        kind == other.kind && listenAddress == other.listenAddress && listenPort == other.listenPort
            && (kind == .dynamic || (targetHost == other.targetHost && targetPort == other.targetPort))
    }

    /// Берёт адрес IPv6 в квадратные скобки, как того требует ssh.
    static func bracketed(_ host: String) -> String {
        host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
    }
}

/// Сервер SSH, через который идут пробросы.
public struct Server: Codable, Hashable, Sendable {
    /// Адрес, имя или псевдоним из `~/.ssh/config`.
    public var host: String
    /// Пустая строка: пользователя выберет ssh по своим настройкам.
    public var user: String
    /// `nil`: порт выберет ssh (22 или значение из `~/.ssh/config`).
    public var port: Int?
    /// Путь к ключу; пустая строка: ключ выберет ssh или агент.
    public var keyPath: String
    /// Промежуточные серверы в формате ssh: `user@host:port`, через запятую.
    public var jumpHost: String

    /// Создаёт описание сервера.
    public init(host: String = "", user: String = "", port: Int? = nil, keyPath: String = "", jumpHost: String = "") {
        self.host = host
        self.user = user
        self.port = port
        self.keyPath = keyPath
        self.jumpHost = jumpHost
    }

    /// Читает сервер, подставляя значения по умолчанию вместо пропущенных полей.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        host = try values.decode(String.self, forKey: .host)
        user = try values.decodeIfPresent(String.self, forKey: .user) ?? ""
        port = try values.decodeIfPresent(Int.self, forKey: .port)
        keyPath = try values.decodeIfPresent(String.self, forKey: .keyPath) ?? ""
        jumpHost = try values.decodeIfPresent(String.self, forKey: .jumpHost) ?? ""
    }

    /// Короткая запись `user@host:port` для интерфейса.
    public var displayName: String {
        let base = user.isEmpty ? host : "\(user)@\(host)"
        guard let port, port != 22 else { return base }
        return "\(base):\(port)"
    }
}

/// Сохранённый туннель: одно SSH-подключение и его пробросы.
public struct Tunnel: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    /// Группа в списке; пустая строка: без группы.
    public var group: String
    public var server: Server
    public var forwards: [Forward]
    /// Поднимать ли туннель при запуске приложения.
    public var autoStart: Bool

    /// Создаёт туннель.
    public init(
        id: UUID = UUID(), name: String = "", group: String = "", server: Server = Server(),
        forwards: [Forward] = [Forward()], autoStart: Bool = false
    ) {
        self.id = id
        self.name = name
        self.group = group
        self.server = server
        self.forwards = forwards
        self.autoStart = autoStart
    }

    /// Читает туннель, подставляя значения по умолчанию вместо пропущенных полей.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        server = try values.decode(Server.self, forKey: .server)
        name = try values.decodeIfPresent(String.self, forKey: .name) ?? server.displayName
        group = try values.decodeIfPresent(String.self, forKey: .group) ?? ""
        forwards = try values.decode([Forward].self, forKey: .forwards)
        autoStart = try values.decodeIfPresent(Bool.self, forKey: .autoStart) ?? false
    }

    /// Нужно ли переподключаться после правки: имя и группа на само соединение не влияют.
    public func needsRestart(comparedTo other: Tunnel) -> Bool {
        server != other.server || forwards.count != other.forwards.count
            || !zip(forwards, other.forwards).allSatisfy { $0.isEquivalent(to: $1) }
    }

    /// Копия с новыми идентификаторами и пометкой в имени. Автозапуск выключен, чтобы копия не заняла тот же порт.
    public func duplicated() -> Tunnel {
        Tunnel(
            name: "\(name) (копия)", group: group, server: server,
            forwards: forwards.map { source in
                var copy = source
                copy.id = UUID()
                return copy
            })
    }

    /// Подходит ли туннель под строку поиска: имя, группа, сервер, порты и адреса.
    public func matches(_ query: String) -> Bool {
        guard !query.isEmpty else { return true }
        let haystack = [name, group, server.displayName, server.jumpHost]
            + forwards.flatMap { [$0.clientAddress, $0.targetDescription] }
        return haystack.contains { $0.localizedStandardContains(query) }
    }
}

/// Всё, что приложение хранит на диске.
public struct AppConfig: Codable, Equatable, Sendable {
    public var version: Int
    public var tunnels: [Tunnel]
    /// Показывать ли окно при запуске.
    public var openWindowOnLaunch: Bool

    /// Создаёт пустые настройки.
    public init(version: Int = 1, tunnels: [Tunnel] = [], openWindowOnLaunch: Bool = true) {
        self.version = version
        self.tunnels = tunnels
        self.openWindowOnLaunch = openWindowOnLaunch
    }

    /// Читает настройки, подставляя значения по умолчанию вместо пропущенных полей.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decodeIfPresent(Int.self, forKey: .version) ?? 1
        tunnels = try values.decodeIfPresent([Tunnel].self, forKey: .tunnels) ?? []
        openWindowOnLaunch = try values.decodeIfPresent(Bool.self, forKey: .openWindowOnLaunch) ?? true
    }
}
