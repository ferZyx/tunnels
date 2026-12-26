import Darwin
import Foundation

/// Один запущенный `ssh`: запуск, наблюдение за выходом, остановка, журнал.
///
/// Вывод идёт в файл, а не в канал. Поэтому ssh не зависит от жизни приложения: после аварии
/// или перехода в лёгкий режим новый экземпляр подхватывает работающий процесс и его журнал.
@MainActor
final class SSHProcess {
    /// Больше этого размера журнал обрезается.
    private static let logLimit: UInt64 = 256 * 1024

    let identity: ProcessInspector.Identity
    private let logURL: URL
    private let source: any DispatchSourceProcess
    private var onExit: (() -> Void)?

    var pid: Int32 { identity.pid }

    /// Ошибка запуска.
    struct LaunchError: Error { let code: Int32 }

    /// Берёт под наблюдение процесс, который уже работает.
    init(identity: ProcessInspector.Identity, logURL: URL, onExit: @escaping () -> Void) {
        self.identity = identity
        self.logURL = logURL
        self.onExit = onExit
        // Ядро сообщит о выходе и дочернего, и чужого процесса; опрашивать его не нужно.
        source = DispatchSource.makeProcessSource(identifier: identity.pid, eventMask: .exit, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.processExited() }
        }
        source.activate()
    }

    /// Запускает ssh с отдельным журналом.
    static func launch(arguments: [String], logURL: URL, onExit: @escaping () -> Void) throws -> SSHProcess {
        let pid = try spawn(arguments: arguments, logURL: logURL)
        // Процесс мог завершиться мгновенно; тогда отпечаток условный, а событие выхода всё равно придёт.
        let identity = ProcessInspector.identity(of: pid)
            ?? ProcessInspector.Identity(pid: pid, startSeconds: 0, startMicroseconds: 0)
        return SSHProcess(identity: identity, logURL: logURL, onExit: onExit)
    }

    /// Низкоуровневый запуск: `Process` из Foundation не умеет открепить потомка от сессии приложения.
    private static func spawn(arguments: [String], logURL: URL) throws -> Int32 {
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        // O_APPEND: журнал можно обрезать на ходу, ssh продолжит писать с начала файла.
        posix_spawn_file_actions_addopen(&actions, 1, logURL.path, O_WRONLY | O_CREAT | O_TRUNC | O_APPEND, 0o600)
        posix_spawn_file_actions_adddup2(&actions, 1, 2)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // Файлы приложения (в том числе замок единственного экземпляра) потомку не достаются.
        posix_spawnattr_setflags(
            &attributes,
            Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSID | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
        // Приложение само обрабатывает SIGTERM, а потомок унаследовал бы «не обращать внимания»
        // и закрывался бы только принудительно, через две секунды.
        var defaults = sigset_t()
        sigfillset(&defaults)
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        var mask = sigset_t()
        sigemptyset(&mask)
        posix_spawnattr_setsigmask(&attributes, &mask)

        let argumentPointers = ([SSHArguments.executable] + arguments).map { strdup($0) } + [nil]
        let environmentPointers = SSHArguments.environment().map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (argumentPointers + environmentPointers).forEach { free($0) } }
        var pid: Int32 = 0
        let status = posix_spawn(
            &pid, SSHArguments.executable, &actions, &attributes, argumentPointers, environmentPointers)
        guard status == 0 else { throw LaunchError(code: status) }
        return pid
    }

    /// Процесс завершился: забираем код выхода, чтобы не копить «зомби», и сообщаем владельцу.
    private func processExited() {
        source.cancel()
        waitpid(pid, nil, WNOHANG)
        let handler = onExit
        onExit = nil
        handler?()
    }

    /// Перестаёт наблюдать, оставляя процесс работать.
    func detach() {
        onExit = nil
        source.cancel()
    }

    /// Останавливает процесс и ждёт его выхода, чтобы порт точно освободился.
    func terminate() async {
        detach()
        await Self.terminate(identity)
    }

    /// Останавливает процесс по отпечатку: сначала вежливо, через две секунды принудительно.
    static func terminate(_ identity: ProcessInspector.Identity) async {
        guard identity.startSeconds > 0 else { return }
        send(SIGTERM, to: identity)
        for step in 0..<60 {
            waitpid(identity.pid, nil, WNOHANG)
            // Отпечаток не совпал — нашего процесса уже нет, а PID мог достаться другому.
            guard ProcessInspector.identity(of: identity.pid) == identity else { return }
            if step == 40 { send(SIGKILL, to: identity) }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// Посылает сигнал, только если это всё ещё тот самый процесс.
    static func send(_ signal: Int32, to identity: ProcessInspector.Identity) {
        guard ProcessInspector.identity(of: identity.pid) == identity else { return }
        kill(identity.pid, signal)
    }

    /// Текст журнала, начиная с указанного места.
    func log(from offset: UInt64 = 0) -> String {
        guard let handle = try? FileHandle(forReadingFrom: logURL) else { return "" }
        defer { try? handle.close() }
        try? handle.seek(toOffset: offset)
        return String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self)
    }

    /// Текущий размер журнала.
    var logSize: UInt64 {
        var info = stat()
        return stat(logURL.path, &info) == 0 ? UInt64(info.st_size) : 0
    }

    /// Обрезает разросшийся журнал.
    func trimLogIfNeeded() {
        if logSize > Self.logLimit { truncate(logURL.path, 0) }
    }
}
