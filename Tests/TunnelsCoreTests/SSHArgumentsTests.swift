import Foundation
import Testing

@testable import TunnelsCore

/// Сборка аргументов ssh и защита от подстановки чужих параметров.
struct SSHArgumentsTests {
    /// Туннель-образец с одним локальным пробросом.
    private func sample() -> Tunnel {
        Tunnel(
            name: "База", server: Server(host: "db.example.com", user: "deploy"),
            forwards: [Forward(listenPort: 5433, targetHost: "10.0.0.5", targetPort: 5432)])
    }

    /// Обязательные настройки безопасности присутствуют всегда.
    @Test func includesSafetyOptions() {
        let arguments = SSHArguments.arguments(for: sample())
        for option in ["BatchMode=yes", "StrictHostKeyChecking=yes", "ExitOnForwardFailure=yes", "ServerAliveInterval=15"] {
            #expect(arguments.contains(option))
        }
        #expect(arguments.suffix(2) == ["--", "db.example.com"])
    }

    /// Локальный проброс по умолчанию слушает только этот компьютер.
    @Test func localForwardListensOnLoopback() {
        #expect(SSHArguments.arguments(for: sample()).contains("127.0.0.1:5433:10.0.0.5:5432"))
    }

    /// Все виды пробросов на одном сервере попадают в одну команду.
    @Test func combinesForwardKinds() {
        var tunnel = sample()
        tunnel.forwards = [
            Forward(kind: .local, listenPort: 8080, targetHost: "::1", targetPort: 80),
            Forward(kind: .remote, listenPort: 9000, targetPort: 3000),
            Forward(kind: .dynamic, listenPort: 1080),
        ]
        let text = SSHArguments.arguments(for: tunnel).joined(separator: " ")
        #expect(text.contains("-L 127.0.0.1:8080:[::1]:80 -R 127.0.0.1:9000:127.0.0.1:3000 -D 127.0.0.1:1080"))
    }

    /// Порт, пользователь, ключ и промежуточный сервер передаются отдельными аргументами.
    @Test func passesConnectionSettings() {
        let server = Server(host: "h", user: "u", port: 2222, keyPath: "/keys/my key", jumpHost: "a@one.example.com, two.example.com:23")
        #expect(SSHArguments.connectionArguments(for: server) == [
            "-p", "2222", "-l", "u", "-i", "/keys/my key", "-o", "IdentitiesOnly=yes",
            "-J", "a@one.example.com,two.example.com:23",
        ])
    }

    /// Команда для терминала экранирует пробелы.
    @Test func quotesShellCommand() {
        var tunnel = sample()
        tunnel.server.keyPath = "/keys/my key"
        #expect(SSHArguments.shellCommand(for: tunnel).contains("-i '/keys/my key'"))
    }

    /// Значения, похожие на параметры ssh, не проходят проверку.
    @Test(arguments: ["-oProxyCommand=evil", "host name", "a;b", "$(id)", ""])
    func rejectsDangerousHosts(host: String) {
        var tunnel = sample()
        tunnel.server.host = host
        #expect(!TunnelValidator.issues(in: tunnel).isEmpty)
        tunnel = sample()
        tunnel.forwards[0].targetHost = host
        #expect(!TunnelValidator.issues(in: tunnel).isEmpty)
        #expect(TunnelValidator.parseJumpHosts(host) == nil)
    }

    /// Проверка находит неверные и повторяющиеся порты.
    @Test func validatesPorts() {
        var tunnel = sample()
        #expect(TunnelValidator.issues(in: tunnel).isEmpty)
        tunnel.forwards.append(Forward(listenPort: 5433, targetPort: 1))
        #expect(TunnelValidator.issues(in: tunnel) == ["Порт 5433 указан дважды"])
        tunnel.forwards = [Forward(listenPort: 70000, targetPort: 0)]
        #expect(TunnelValidator.issues(in: tunnel).count == 2)
    }

    /// Имя и группа на соединение не влияют, порт — влияет.
    @Test func detectsRestartNeed() {
        var changed = sample()
        let original = changed
        changed.name = "Другое"
        changed.group = "Группа"
        #expect(!changed.needsRestart(comparedTo: original))
        changed.forwards[0].listenPort = 1
        #expect(changed.needsRestart(comparedTo: original))
    }
}
