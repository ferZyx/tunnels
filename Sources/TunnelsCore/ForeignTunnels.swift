import Foundation

/// Проброс, который держит другая программа: терминал, Termius и подобные.
public struct ForeignTunnel: Identifiable, Equatable, Sendable {
    public let identity: ProcessInspector.Identity
    /// Кто держит: «ssh» или название приложения.
    public let owner: String
    /// Сервер, если его видно в аргументах ssh.
    public let server: Server?
    public let forwards: [Forward]
    /// Известно ли, куда ведёт проброс. У Termius снаружи виден только порт.
    public let isTargetKnown: Bool
    public var id: String { "\(identity.pid)-\(forwards.map { String($0.listenPort) }.joined(separator: ","))" }

    /// Можно ли остановить этот проброс, не закрывая целое приложение.
    public var canStop: Bool { owner == "ssh" }

    /// Заготовка для сохранения в избранное; `nil`, если сервер неизвестен.
    public var asTunnel: Tunnel? {
        guard let server, isTargetKnown, !forwards.isEmpty else { return nil }
        return Tunnel(name: server.host, server: server, forwards: forwards)
    }

    /// Подходит ли проброс под строку поиска.
    public func matches(_ query: String) -> Bool {
        guard !query.isEmpty else { return true }
        let haystack = [owner, server?.displayName ?? ""] + forwards.flatMap { [$0.clientAddress, $0.targetDescription] }
        return haystack.contains { $0.localizedStandardContains(query) }
    }
}

/// Поиск чужих пробросов среди процессов.
enum ForeignTunnelScanner {
    /// С этого номера система раздаёт временные порты. Приложения открывают их для внутренних нужд.
    private static let firstEphemeralPort = 49152

    /// Просматривает процессы. `ownPIDs` — наши ssh, `knownPorts` — порты сохранённых туннелей:
    /// если такой порт занят любой программой, её тоже стоит показать.
    static func scan(ownPIDs: Set<Int32>, knownPorts: Set<Int>) -> [ForeignTunnel] {
        ProcessInspector.allPIDs().flatMap { pid -> [ForeignTunnel] in
            guard !ownPIDs.contains(pid), let path = ProcessInspector.path(of: pid) else { return [] }
            if (path as NSString).lastPathComponent == "ssh" { return sshTunnel(pid: pid).map { [$0] } ?? [] }
            return applicationTunnels(pid: pid, path: path, knownPorts: knownPorts)
        }
        .sorted { ($0.forwards.first?.listenPort ?? 0, $0.identity.pid) < ($1.forwards.first?.listenPort ?? 0, $1.identity.pid) }
    }

    /// Проброс, который держит ssh, запущенный не нами.
    private static func sshTunnel(pid: Int32) -> ForeignTunnel? {
        guard let identity = ProcessInspector.identity(of: pid) else { return nil }
        let parsed = ProcessInspector.arguments(of: pid).flatMap { SSHCommandParser.parse(arguments: Array($0.dropFirst())) }
        var forwards = parsed?.forwards ?? []
        var isTargetKnown = true
        if forwards.isEmpty {
            // Проброс мог быть описан в ~/.ssh/config: тогда видны только открытые порты.
            forwards = ProcessInspector.listeners(of: pid).map(portOnly)
            isTargetKnown = false
        }
        guard !forwards.isEmpty else { return nil }
        return ForeignTunnel(
            identity: identity, owner: "ssh", server: parsed?.server,
            forwards: stableIDs(forwards), isTargetKnown: isTargetKnown)
    }

    /// Пробросы, которые держит обычное приложение. Каждый порт отдельно: у них разные назначения.
    private static func applicationTunnels(pid: Int32, path: String, knownPorts: Set<Int>) -> [ForeignTunnel] {
        let name = ProcessInspector.displayName(path: path)
        let isSSHClient = name.hasPrefix("Termius")
        let listeners = ProcessInspector.listeners(of: pid).filter {
            knownPorts.contains($0.port) || (isSSHClient && $0.port < firstEphemeralPort)
        }
        guard !listeners.isEmpty, let identity = ProcessInspector.identity(of: pid) else { return [] }
        return listeners.map { listener in
            ForeignTunnel(
                identity: identity, owner: name, server: nil,
                forwards: stableIDs([portOnly(listener)]), isTargetKnown: false)
        }
    }

    /// Проброс, о котором известен только порт.
    private static func portOnly(_ listener: ProcessInspector.Listener) -> Forward {
        Forward(listenAddress: listener.address, listenPort: listener.port, targetHost: "", targetPort: 0)
    }

    /// Даёт пробросам постоянные идентификаторы, чтобы таблица не считала каждый просмотр новыми данными.
    private static func stableIDs(_ forwards: [Forward]) -> [Forward] {
        forwards.sorted { $0.listenPort < $1.listenPort }.enumerated().map { index, source in
            var forward = source
            forward.id = UUID(uuidString: "00000000-0000-0000-\(hex(index))-\(hex(0))\(hex(0))\(hex(source.listenPort))")
                ?? source.id
            return forward
        }
    }

    /// Четыре шестнадцатеричные цифры.
    private static func hex(_ value: Int) -> String {
        let digits = String(value & 0xFFFF, radix: 16)
        return String(repeating: "0", count: 4 - digits.count) + digits
    }
}
