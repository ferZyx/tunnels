import Foundation
import Testing

@testable import TunnelsCore

/// Состояния туннеля, паузы и разбор ошибок ssh.
struct MachineTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    /// Доводит туннель до рабочего состояния.
    private func running() -> TunnelMachine {
        var machine = TunnelMachine()
        _ = machine.handle(.start, now: now)
        _ = machine.handle(.portsFree, now: now)
        _ = machine.handle(.established, now: now)
        return machine
    }

    /// Обычный путь: старт, проверка портов, запуск, работа, остановка.
    @Test func normalLifecycle() {
        var machine = TunnelMachine()
        #expect(machine.handle(.start, now: now) == [.cancelTimer, .terminate, .checkPorts])
        #expect(machine.handle(.portsFree, now: now) == [.launch])
        #expect(machine.phase == .connecting)
        #expect(machine.handle(.established, now: now).isEmpty)
        #expect(machine.phase == .up(since: now))
        #expect(machine.handle(.stop, now: now) == [.cancelTimer, .terminate])
        #expect(machine.phase == .stopped)
    }

    /// После обрывов паузы растут и упираются в минуту.
    @Test func backoffGrows() {
        var machine = running()
        var delays: [TimeInterval] = []
        for _ in 0..<9 {
            if case .schedule(let delay) = machine.handle(.exited(.connectionLost), now: now).first { delays.append(delay) }
            #expect(machine.handle(.timerFired, now: now) == [.checkPorts])
            _ = machine.handle(.portsFree, now: now)
        }
        #expect(delays == [1, 2, 4, 8, 15, 30, 60, 60, 60])
    }

    /// Долгая устойчивая работа возвращает короткую паузу, мгновенный обрыв — нет.
    @Test func stableRunResetsBackoff() {
        var machine = running()
        for _ in 0..<4 {
            _ = machine.handle(.exited(.connectionLost), now: now)
            _ = machine.handle(.timerFired, now: now)
        }
        _ = machine.handle(.established, now: now)
        var unstable = machine
        #expect(unstable.handle(.exited(.connectionLost), now: now + 5) == [.schedule(15)])
        #expect(machine.handle(.exited(.connectionLost), now: now + 61) == [.schedule(1)])
    }

    /// Занятый порт — это спокойное ожидание, а не ошибка; освободился — запускаемся.
    @Test func waitsForBusyPort() {
        var machine = TunnelMachine()
        let holder = PortHolder(port: 5433, processName: "Termius")
        _ = machine.handle(.start, now: now)
        for _ in 0..<3 {
            #expect(machine.handle(.portsBusy(holder), now: now) == [.schedule(5)])
            #expect(machine.phase == .waitingPort(holder) && machine.isWanted)
            #expect(machine.handle(.timerFired, now: now) == [.checkPorts])
            #expect(machine.phase == .waitingPort(holder))
        }
        #expect(machine.handle(.portsFree, now: now) == [.launch])
        #expect(holder.text == "Порт 5433 занимает Termius")
    }

    /// Ошибки, где нужен человек, останавливают попытки; отвергнутый ключ повторяется редко.
    @Test func respectsRecoveryKind() {
        for failure in [SSHFailure.hostKeyUnknown, .hostKeyChanged, .keyUnusable, .invalidSettings("x")] {
            var machine = TunnelMachine()
            _ = machine.handle(.start, now: now)
            #expect(machine.handle(.exited(failure), now: now) == [.cancelTimer])
            #expect(machine.phase == .failed(failure) && !machine.isWanted)
        }
        var machine = running()
        #expect(machine.handle(.exited(.authRejected), now: now) == [.schedule(300)])
        #expect(machine.handle(.networkRestored, now: now).isEmpty)
    }

    /// Появление сети и долгий сон запускают попытку сразу; остановленный туннель не оживает.
    @Test func reactsToNetworkAndSleep() {
        var machine = running()
        #expect(machine.handle(.networkRestored, now: now).isEmpty)
        #expect(machine.handle(.wokeAfterLongSleep, now: now) == [.cancelTimer, .terminate, .checkPorts])
        _ = machine.handle(.exited(.unreachable), now: now)
        #expect(machine.handle(.networkRestored, now: now) == [.cancelTimer, .checkPorts])
        _ = machine.handle(.stop, now: now)
        for event in [TunnelMachine.Event.wokeAfterLongSleep, .networkRestored, .portsFree, .timerFired, .exited(.timeout), .established] {
            #expect(machine.handle(event, now: now).isEmpty)
            #expect(machine.phase == .stopped)
        }
    }

    /// Подхваченный процесс сразу считается рабочим и сохраняет время начала.
    @Test func adoptsRunningProcess() {
        var machine = TunnelMachine()
        machine.adopt(since: now)
        #expect(machine.phase == .up(since: now))
        #expect(machine.handle(.exited(.connectionLost), now: now + 100) == [.schedule(1)])
    }

    /// Сообщения настоящего ssh превращаются в понятные причины.
    @Test(arguments: [
        ("bind [127.0.0.1]:5433: Address already in use\r\nCould not request local forwarding.", SSHFailure.portBusy),
        ("bind [0.0.0.0]:80: Permission denied\ncannot listen to port: 80", .portForbidden),
        ("deploy@192.0.2.1: Permission denied (publickey).", .authRejected),
        ("No ED25519 host key is known for example.com and you have requested strict checking.\nHost key verification failed.", .hostKeyUnknown),
        ("@ WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED! @\nHost key verification failed.", .hostKeyChanged),
        ("ssh: Could not resolve hostname nope.example.com: nodename nor servname provided", .nameNotResolved),
        ("ssh: connect to host 192.0.2.1 port 22: Operation timed out", .timeout),
        ("ssh: connect to host 192.0.2.1 port 22: Connection refused", .refused),
        ("ssh: connect to host 192.0.2.1 port 22: No route to host", .unreachable),
        ("Authenticated to h ([192.0.2.1]:22) using \"publickey\".\nTimeout, server h not responding.", .connectionLost),
        ("Error: remote port forwarding failed for listen port 9000", .remotePortDenied),
        ("Warning: Identity file /k not accessible: No such file or directory.\nu@h: Permission denied (publickey).", .keyUnusable),
        ("Load key \"/k\": bad permissions\nu@h: Permission denied (publickey).", .keyUnusable),
        ("Authenticated to h ([192.0.2.1]:22) using \"publickey\".\nchannel 2: open failed: connect failed: Connection refused", .connectionLost),
        ("", .connectionLost),
        ("что-то новое", .other("что-то новое")),
    ])
    func classifiesLog(log: String, expected: SSHFailure) {
        #expect(SSHFailure.classify(log: log) == expected)
        #expect(!expected.title.isEmpty && !expected.advice.isEmpty)
    }
}

/// Проверка портов на настоящих сокетах этого компьютера.
struct PortTests {
    /// Открывает слушающий сокет на случайном порту.
    private func listen(on address: String) throws -> (descriptor: Int32, port: Int) {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        var socketAddress = sockaddr_in()
        socketAddress.sin_family = sa_family_t(AF_INET)
        inet_pton(AF_INET, address, &socketAddress.sin_addr)
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let status = withUnsafeMutablePointer(to: &socketAddress) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, length) + Darwin.listen(descriptor, 4) + getsockname(descriptor, $0, &length)
            }
        }
        try #require(status == 0)
        return (descriptor, Int(socketAddress.sin_port.byteSwapped))
    }

    /// Занятый порт находится вместе с именем владельца, освобождённый — снова свободен.
    @Test(arguments: ["127.0.0.1", "0.0.0.0"])
    func detectsBusyPort(address: String) throws {
        let (descriptor, port) = try listen(on: address)
        let forward = Forward(listenPort: port, targetPort: 1)
        guard case .busy(let holder) = PortInspector.check([forward]) else {
            Issue.record("Порт должен быть занят")
            return
        }
        #expect(holder.pid == getpid() && holder.port == port && holder.processName != nil)
        // Обратный проброс занимает порт на сервере, а не здесь.
        #expect(PortInspector.check([Forward(kind: .remote, listenPort: port, targetPort: 1)]) == .free)
        close(descriptor)
        #expect(PortInspector.check([forward]) == .free)
    }

    /// Проверка назначения отличает молчащий порт от закрытого.
    @Test func probesHealth() async throws {
        let (descriptor, port) = try listen(on: "127.0.0.1")
        #expect(await HealthProbe.run(host: "127.0.0.1", port: port, timeout: 0.3) == .silent)
        close(descriptor)
        #expect(await HealthProbe.run(host: "127.0.0.1", port: port, timeout: 0.3) == .cannotConnect)
    }
}
