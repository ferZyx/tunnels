import Darwin
import Foundation

/// Сведения о процессах и их портах напрямую от ядра (`libproc`), без запуска `lsof` и `ps`.
public enum ProcessInspector {
    /// Порт, который процесс слушает.
    public struct Listener: Hashable, Sendable {
        public var address: String
        public var port: Int
        /// Слушает ли процесс сразу все адреса.
        public var isWildcard: Bool { address == "*" }
    }

    /// Отпечаток процесса: PID система выдаёт повторно, а пара «PID + время запуска» уникальна.
    public struct Identity: Codable, Equatable, Sendable {
        public var pid: Int32
        public var startSeconds: UInt64
        public var startMicroseconds: UInt64

        /// Время запуска процесса.
        public var startDate: Date { Date(timeIntervalSince1970: TimeInterval(startSeconds)) }
    }

    /// PID всех процессов, видимых пользователю.
    public static func allPIDs() -> [Int32] {
        let capacity = Int(proc_listallpids(nil, 0)) + 64
        var pids = [Int32](repeating: 0, count: capacity)
        let count = proc_listallpids(&pids, Int32(capacity * MemoryLayout<Int32>.stride))
        return pids.prefix(max(0, Int(count))).filter { $0 > 0 }
    }

    /// Полный путь к программе процесса.
    public static func path(of pid: Int32) -> String? {
        var buffer = [UInt8](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : nil
    }

    /// Имя, понятное человеку: название приложения вместо имени вспомогательного процесса.
    public static func displayName(path: String) -> String {
        // Инструменты внутри Xcode (python, git) — самостоятельные программы, а не сам Xcode.
        if path.contains("/Contents/Developer/") { return (path as NSString).lastPathComponent }
        for component in path.split(separator: "/") where component.hasSuffix(".app") {
            return String(component.dropLast(4))
        }
        return (path as NSString).lastPathComponent
    }

    /// Отпечаток живого процесса; `nil`, если процесса нет или он уже завершился.
    public static func identity(of pid: Int32) -> Identity? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_status != UInt32(SZOMB) else {
            return nil
        }
        return Identity(pid: pid, startSeconds: info.pbi_start_tvsec, startMicroseconds: info.pbi_start_tvusec)
    }

    /// Порты TCP, которые слушает процесс.
    public static func listeners(of pid: Int32) -> [Listener] {
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard size > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / stride + 8)
        let used = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &descriptors, Int32(descriptors.count * stride))
        guard used > 0 else { return [] }
        var result: [Listener] = []
        for descriptor in descriptors.prefix(Int(used) / stride)
        where descriptor.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            if let listener = listener(pid: pid, descriptor: descriptor.proc_fd), !result.contains(listener) {
                result.append(listener)
            }
        }
        return result
    }

    /// Описание одного слушающего сокета; `nil` для всех остальных сокетов.
    private static func listener(pid: Int32, descriptor: Int32) -> Listener? {
        var info = socket_fdinfo()
        let size = Int32(MemoryLayout<socket_fdinfo>.stride)
        guard proc_pidfdinfo(pid, descriptor, PROC_PIDFDSOCKETINFO, &info, size) == size,
            info.psi.soi_kind == Int32(SOCKINFO_TCP)
        else { return nil }
        let tcp = info.psi.soi_proto.pri_tcp
        guard tcp.tcpsi_state == Int32(TSI_S_LISTEN) else { return nil }
        // Порт лежит в сетевом порядке байт.
        let port = Int(UInt16(truncatingIfNeeded: tcp.tcpsi_ini.insi_lport).byteSwapped)
        return Listener(address: address(of: tcp.tcpsi_ini), port: port)
    }

    /// Адрес сокета текстом; `*`, если открыты все адреса.
    private static func address(of info: in_sockinfo) -> String {
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        if info.insi_vflag & UInt8(INI_IPV4) != 0 {
            var address = info.insi_laddr.ina_46.i46a_addr4
            if address.s_addr == 0 { return "*" }
            inet_ntop(AF_INET, &address, &buffer, socklen_t(buffer.count))
        } else {
            var address = info.insi_laddr.ina_6
            inet_ntop(AF_INET6, &address, &buffer, socklen_t(buffer.count))
        }
        let text = String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
        return text == "::" ? "*" : text
    }

    /// Аргументы, с которыми запущен процесс (первый — имя программы).
    public static func arguments(of pid: Int32) -> [String]? {
        var name = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        return parseArguments(Array(buffer.prefix(size)))
    }

    /// Разбирает ответ ядра: число аргументов, путь, нули для выравнивания, затем сами аргументы.
    static func parseArguments(_ buffer: [UInt8]) -> [String]? {
        guard buffer.count > 4 else { return nil }
        let count = buffer.prefix(4).enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
        var index = 4
        while index < buffer.count, buffer[index] != 0 { index += 1 }
        while index < buffer.count, buffer[index] == 0 { index += 1 }
        var arguments: [String] = []
        while arguments.count < count, index < buffer.count {
            let end = buffer[index...].firstIndex(of: 0) ?? buffer.count
            arguments.append(String(decoding: buffer[index..<end], as: UTF8.self))
            index = end + 1
        }
        return arguments.count == count ? arguments : nil
    }
}
