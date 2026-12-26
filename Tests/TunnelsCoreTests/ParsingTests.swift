import Foundation
import Testing

@testable import TunnelsCore

/// Разбор команд, настроек ssh, ключей и файлов обмена.
struct ParsingTests {
    /// Обычная команда из терминала разбирается целиком.
    @Test func parsesCommand() throws {
        let result = try #require(SSHCommandParser.parse(
            command: "ssh -fN -p 2222 -i '~/.ssh/my key' \\\n -L 5433:db.internal:5432 -D1080 deploy@db.example.com uptime -L 1:a:1"))
        #expect(result.server == Server(host: "db.example.com", user: "deploy", port: 2222, keyPath: "~/.ssh/my key"))
        #expect(result.forwards.map(\.listenPort) == [5433, 1080])
        #expect(result.forwards.map(\.kind) == [.local, .dynamic])
        #expect(result.forwards[0].targetHost == "db.internal")
    }

    /// Настройки через `-o`, склеенные ключи, адрес `ssh://` и IPv6.
    @Test func parsesOptionsAndIPv6() throws {
        let result = try #require(SSHCommandParser.parse(arguments: [
            "-NTL", "[::1]:8080:[2001:db8::1]:80", "-o", "RemoteForward=9000 localhost:3000",
            "-oProxyJump=jump.example.com", "ssh://root@192.0.2.10:2200",
        ]))
        #expect(result.server.port == 2200 && result.server.jumpHost == "jump.example.com" && result.server.user == "root")
        #expect(result.forwards[0].listenAddress == "::1" && result.forwards[0].targetHost == "2001:db8::1")
        #expect(result.forwards[1].kind == .remote && result.forwards[1].targetPort == 3000)
    }

    /// Не команда ssh — не результат.
    @Test func rejectsOtherCommands() {
        #expect(SSHCommandParser.parse(command: "scp a b") == nil)
        #expect(SSHCommandParser.parse(command: "ssh -N") == nil)
    }

    /// Команда, собранная приложением, читается обратно без потерь.
    @Test func roundTripsOwnArguments() throws {
        let tunnel = Tunnel(
            name: "t", server: Server(host: "h.example.com", user: "u", port: 22, keyPath: "/k", jumpHost: "j"),
            forwards: [Forward(listenPort: 1, targetHost: "a", targetPort: 2), Forward(kind: .dynamic, listenPort: 3)])
        let result = try #require(SSHCommandParser.parse(arguments: SSHArguments.arguments(for: tunnel)))
        #expect(result.server == tunnel.server)
        #expect(zip(result.forwards, tunnel.forwards).allSatisfy { $0.isEquivalent(to: $1) })
        #expect(SSHCommandParser.parse(command: SSHArguments.shellCommand(for: tunnel))?.server == tunnel.server)
    }

    /// Из `~/.ssh/config` берутся имена, но не шаблоны и не опасные значения.
    @Test func parsesConfigHosts() {
        let text = """
            # Host commented
            Host web db
                HostName 192.0.2.1
            Host *.example.com !bad *
            host=quoted
            Include extra
            Match host other
            """
        #expect(SSHConfigHosts.parse(text) { $0 == "extra" ? ["included", "web"] : [] } == ["web", "db", "quoted", "included"])
    }

    /// `Include` читает файлы по шаблону и не зацикливается на самом себе.
    @Test func followsIncludes() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home.appending(path: ".ssh/conf.d"), withIntermediateDirectories: true)
        try "Include conf.d/*\nHost main".write(to: home.appending(path: ".ssh/config"), atomically: true, encoding: .utf8)
        try "Include config\nHost nested".write(to: home.appending(path: ".ssh/conf.d/a"), atomically: true, encoding: .utf8)
        #expect(Set(SSHConfigHosts.load(home: home)) == ["main", "nested"])
    }

    /// Отпечаток совпадает с тем, что печатает `ssh-keygen -l`.
    @Test func computesFingerprint() throws {
        let key = "AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl"
        let hostKey = try #require(HostKey(line: "example.com ssh-ed25519 \(key)"))
        #expect(hostKey.fingerprint == "SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU")
        #expect(hostKey.algorithm == "ED25519")
        #expect(HostKey(line: "мусор") == nil)
    }

    /// Подтверждённый ключ не склеивается с последней строкой без перевода.
    @Test func appendsTrustedKey() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try "old line".write(to: file, atomically: true, encoding: .utf8)
        try HostKeyService.trust(#require(HostKey(line: "h ssh-ed25519 AAAA")), knownHosts: file)
        #expect(try String(contentsOf: file, encoding: .utf8) == "old line\nh ssh-ed25519 AAAA\n")
    }

    /// Вспомогательный процесс называется по приложению, а инструмент из Xcode — своим именем.
    @Test func namesProcesses() {
        #expect(ProcessInspector.displayName(path: "/Applications/A.app/Contents/Frameworks/A Helper.app/Contents/MacOS/A Helper") == "A")
        #expect(ProcessInspector.displayName(path: "/Applications/Xcode.app/Contents/Developer/usr/bin/python3") == "python3")
        #expect(ProcessInspector.displayName(path: "/usr/bin/ssh") == "ssh")
    }

    /// Аргументы процесса достаются из ответа ядра, пустой аргумент не теряется.
    @Test func parsesKernelArguments() {
        let buffer: [UInt8] = [3, 0, 0, 0] + Array("/usr/bin/ssh\0\0\0ssh\0\0host\0PATH=/bin\0".utf8)
        #expect(ProcessInspector.parseArguments(buffer) == ["ssh", "", "host"])
        #expect(ProcessInspector.arguments(of: getpid())?.isEmpty == false)
    }
}

/// Чтение и запись настроек.
struct StorageTests {
    /// Пропущенные поля получают безопасные значения.
    @Test func decodesMinimalConfig() throws {
        let json = #"{"tunnels":[{"server":{"host":"h"},"forwards":[{"listenPort":1,"targetPort":2}]}]}"#
        let config = try JSONDecoder().decode(AppConfig.self, from: Data(json.utf8))
        let tunnel = try #require(config.tunnels.first)
        #expect(tunnel.name == "h" && !tunnel.autoStart && tunnel.forwards[0].listenAddress == "127.0.0.1")
        #expect(config.openWindowOnLaunch)
    }

    /// Экспорт убирает пути к ключам, импорт выдаёт новые идентификаторы и выключает автозапуск.
    @Test func exportsAndImports() throws {
        let tunnel = Tunnel(
            name: "A", server: Server(host: "h", keyPath: "/private/key"),
            forwards: [Forward(listenPort: 1, targetPort: 2)], autoStart: true)
        let imported = try #require(try Storage.importTunnels(from: Storage.exportData([tunnel])).first)
        #expect(imported.id != tunnel.id && !imported.autoStart && imported.server.keyPath.isEmpty)
        #expect(imported.forwards[0].isEquivalent(to: tunnel.forwards[0]))
    }

    /// Опасный файл импорта отклоняется целиком.
    @Test func rejectsMaliciousImport() {
        let json = #"{"version":1,"tunnels":[{"name":"x","server":{"host":"-oProxyCommand=id"},"forwards":[{"listenPort":1,"targetPort":2}]}]}"#
        #expect(throws: Storage.ImportError.self) { try Storage.importTunnels(from: Data(json.utf8)) }
        #expect(throws: Storage.ImportError.self) { try Storage.importTunnels(from: Data("нет".utf8)) }
    }

    /// Испорченный файл настроек сохраняется рядом, а не теряется. Файл настроек закрыт от чужих.
    @Test func keepsBrokenConfig() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let paths = try AppPaths(directory: directory)
        try Storage.save(AppConfig(), to: paths.config)
        let mode = try FileManager.default.attributesOfItem(atPath: paths.config.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        try Data("{".utf8).write(to: paths.config)
        #expect(Storage.loadConfig(from: paths.config) == AppConfig())
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).contains { $0.contains("broken") })
    }
}
