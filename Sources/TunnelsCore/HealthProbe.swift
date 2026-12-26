import Darwin
import Foundation

/// Отвечает ли кто-нибудь за туннелем.
public enum TunnelHealth: Equatable, Sendable {
    case unknown
    case checking
    case answering
    /// Сервер не смог подключиться к адресу назначения.
    case refused
    /// Подключение открылось, но за отведённое время никто не отозвался.
    case silent
}

/// Проверка назначения без знания протокола и без передачи данных.
///
/// ssh принимает подключение сам, даже если за сервером никого нет, поэтому открытый порт ничего
/// не доказывает. Подключаемся и закрываем свою половину соединения: живая программа на том конце
/// закроет свою в ответ. Отказ виден по журналу ssh, это проверяет `TunnelManager`.
enum HealthProbe {
    /// Итог на уровне сокета.
    enum Outcome: Equatable, Sendable {
        case closed
        case data
        case silent
        case cannotConnect
    }

    /// Выполняет проверку вне главного потока.
    static func run(host: String, port: Int, timeout: TimeInterval = 6) async -> Outcome {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: probe(host: host, port: port, timeout: timeout))
            }
        }
    }

    /// Синхронная проверка: подключение, короткое ожидание, закрытие своей половины, ожидание ответа.
    private static func probe(host: String, port: Int, timeout: TimeInterval) -> Outcome {
        guard let descriptor = connect(host: host, port: port) else { return .cannotConnect }
        defer { close(descriptor) }
        if let early = waitForAnswer(descriptor, milliseconds: 400) { return early }
        shutdown(descriptor, SHUT_WR)
        return waitForAnswer(descriptor, milliseconds: Int32(timeout * 1000)) ?? .silent
    }

    /// Ждёт данных или закрытия; `nil`, если время вышло.
    private static func waitForAnswer(_ descriptor: Int32, milliseconds: Int32) -> Outcome? {
        var state = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
        guard poll(&state, 1, milliseconds) > 0 else { return nil }
        var byte: UInt8 = 0
        return recv(descriptor, &byte, 1, 0) > 0 ? .data : .closed
    }

    /// Подключается к порту; ждёт не дольше трёх секунд.
    private static func connect(host: String, port: Int) -> Int32? {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &list) == 0 else { return nil }
        defer { freeaddrinfo(list) }
        var candidate = list
        while let info = candidate?.pointee {
            candidate = info.ai_next
            let descriptor = socket(info.ai_family, info.ai_socktype, info.ai_protocol)
            guard descriptor >= 0 else { continue }
            var enabled: Int32 = 1
            setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
            _ = fcntl(descriptor, F_SETFL, O_NONBLOCK)
            if Darwin.connect(descriptor, info.ai_addr, info.ai_addrlen) == 0 { return descriptor }
            if errno == EINPROGRESS {
                var state = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
                var failure: Int32 = 0
                var length = socklen_t(MemoryLayout<Int32>.size)
                if poll(&state, 1, 3000) > 0,
                    getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &failure, &length) == 0, failure == 0 {
                    return descriptor
                }
            }
            close(descriptor)
        }
        return nil
    }
}
