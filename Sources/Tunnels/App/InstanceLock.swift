import AppKit

/// Замок единственного экземпляра: два приложения не должны управлять одними туннелями.
///
/// Замок держит ядро и снимает его при любом завершении процесса, даже аварийном.
final class InstanceLock {
    private let url: URL
    private var descriptor: Int32 = -1

    /// Захватывает замок; `nil`, если за `wait` секунд он не освободился.
    init?(url: URL, wait: TimeInterval) {
        self.url = url
        let deadline = Date.now + wait
        while !acquire() {
            guard Date.now < deadline else { return nil }
            usleep(50_000)
        }
    }

    /// Пробует захватить замок один раз.
    func acquire() -> Bool {
        let opened = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard opened >= 0 else { return false }
        guard flock(opened, LOCK_EX | LOCK_NB) == 0 else {
            close(opened)
            return false
        }
        descriptor = opened
        return true
    }

    /// Освобождает замок перед передачей дел.
    func release() {
        if descriptor >= 0 { close(descriptor) }
        descriptor = -1
    }

    /// Просит уже работающий экземпляр показать окно.
    static func activateRunningInstance() {
        DistributedNotificationCenter.default().postNotificationName(
            .showTunnelsWindow, object: nil, userInfo: nil, deliverImmediately: true)
    }
}

extension Notification.Name {
    /// Просьба показать окно от второго запущенного экземпляра.
    static let showTunnelsWindow = Notification.Name("io.github.ferzyx.tunnels.show-window")
}
