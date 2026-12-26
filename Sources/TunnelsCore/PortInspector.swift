import Darwin
import Foundation

/// Проверяет, свободны ли порты туннеля на этом Mac.
enum PortInspector {
    /// Итог проверки.
    enum Result: Equatable, Sendable {
        case free
        case busy(PortHolder)
    }

    /// Проверяет все локальные порты туннеля. Сами порты при этом не занимаются.
    static func check(_ forwards: [Forward]) -> Result {
        let wanted = forwards.filter { $0.kind != .remote }
        guard !wanted.isEmpty else { return .free }
        for pid in ProcessInspector.allPIDs() {
            for listener in ProcessInspector.listeners(of: pid) {
                guard wanted.contains(where: { conflicts($0, with: listener) }) else { continue }
                let name = ProcessInspector.path(of: pid).map(ProcessInspector.displayName)
                return .busy(PortHolder(port: listener.port, processName: name, pid: pid))
            }
        }
        // Процессы других пользователей не видны, поэтому напоследок пробуем открыть порт сами.
        for forward in wanted where !canBind(forward) { return .busy(PortHolder(port: forward.listenPort)) }
        return .free
    }

    /// Мешает ли чужой порт нашему. Открытый на всех адресах порт считается помехой:
    /// macOS позволит занять `127.0.0.1` поверх него и молча увести чужие подключения.
    static func conflicts(_ forward: Forward, with listener: ProcessInspector.Listener) -> Bool {
        guard forward.listenPort == listener.port else { return false }
        let address = numericAddress(forward.listenAddress)
        return listener.isWildcard || address == "0.0.0.0" || address == "::" || address == listener.address
    }

    /// Приводит адрес из настроек к числовому виду.
    private static func numericAddress(_ address: String) -> String {
        switch address {
        case "localhost": "127.0.0.1"
        case "*", "": "0.0.0.0"
        default: address
        }
    }

    /// Пробует занять порт и сразу отпускает. Прочие ошибки (например, порт до 1024) оставляет ssh:
    /// он сообщит о них точнее.
    private static func canBind(_ forward: Forward) -> Bool {
        let address = numericAddress(forward.listenAddress)
        let isIPv6 = address.contains(":")
        let descriptor = socket(isIPv6 ? AF_INET6 : AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return true }
        defer { close(descriptor) }
        var enabled: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &enabled, socklen_t(MemoryLayout<Int32>.size))
        let status = isIPv6
            ? bindIPv6(descriptor, address: address, port: forward.listenPort)
            : bindIPv4(descriptor, address: address, port: forward.listenPort)
        return status == 0 || errno != EADDRINUSE
    }

    /// Привязывает сокет к адресу IPv4.
    private static func bindIPv4(_ descriptor: Int32, address: String, port: Int) -> Int32 {
        var socketAddress = sockaddr_in()
        socketAddress.sin_family = sa_family_t(AF_INET)
        socketAddress.sin_port = UInt16(truncatingIfNeeded: port).bigEndian
        guard inet_pton(AF_INET, address, &socketAddress.sin_addr) == 1 else { return 0 }
        return withUnsafePointer(to: &socketAddress) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
    }

    /// Привязывает сокет к адресу IPv6.
    private static func bindIPv6(_ descriptor: Int32, address: String, port: Int) -> Int32 {
        var socketAddress = sockaddr_in6()
        socketAddress.sin6_family = sa_family_t(AF_INET6)
        socketAddress.sin6_port = UInt16(truncatingIfNeeded: port).bigEndian
        guard inet_pton(AF_INET6, address, &socketAddress.sin6_addr) == 1 else { return 0 }
        return withUnsafePointer(to: &socketAddress) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
            }
        }
    }
}
