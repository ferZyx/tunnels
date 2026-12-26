import Foundation

/// Кто занимает нужный порт.
public struct PortHolder: Equatable, Sendable {
    public var port: Int
    /// `nil`, если процесс принадлежит системе или другому пользователю и его имя скрыто.
    public var processName: String?
    public var pid: Int32?

    /// Создаёт описание занятого порта.
    public init(port: Int, processName: String? = nil, pid: Int32? = nil) {
        self.port = port
        self.processName = processName
        self.pid = pid
    }

    /// Готовая фраза для интерфейса.
    public var text: String { "Порт \(port) занимает \(processName ?? "другая программа")" }
}

/// Состояние туннеля.
public enum TunnelPhase: Equatable, Sendable {
    case stopped
    case connecting
    case waitingPort(PortHolder)
    case up(since: Date)
    case retrying(at: Date, SSHFailure)
    case failed(SSHFailure)
}

/// Паузы между попытками переподключения.
public struct ReconnectPolicy: Sendable {
    public var delays: [TimeInterval] = [1, 2, 4, 8, 15, 30, 60]
    /// Пауза после отвергнутого ключа.
    public var slowDelay: TimeInterval = 300
    /// Как часто проверять, не освободился ли порт.
    public var portPollInterval: TimeInterval = 5
    /// Столько туннель должен проработать, чтобы паузы снова начались с короткой.
    public var stableAfter: TimeInterval = 60

    /// Создаёт правила с обычными паузами.
    public init() {}

    /// Пауза перед попыткой с данным номером (с нуля).
    public func delay(attempt: Int) -> TimeInterval { delays[min(max(attempt, 0), delays.count - 1)] }
}

/// Логика туннеля без процессов и таймеров: событие на входе, список действий на выходе.
///
/// Вынесена отдельно, чтобы обрывы, занятый порт и сон можно было проверить тестами.
public struct TunnelMachine: Sendable {
    /// Что произошло.
    public enum Event: Equatable, Sendable {
        case start
        case stop
        case portsFree
        case portsBusy(PortHolder)
        case established
        case exited(SSHFailure)
        case timerFired
        /// Сеть появилась: ждать остаток паузы незачем.
        case networkRestored
        /// Mac проснулся после долгого сна: старое соединение, скорее всего, мертво.
        case wokeAfterLongSleep
    }

    /// Что нужно сделать.
    public enum Effect: Equatable, Sendable {
        case checkPorts
        case launch
        case terminate
        case schedule(TimeInterval)
        case cancelTimer
    }

    public private(set) var phase: TunnelPhase = .stopped
    public private(set) var attempt = 0
    let policy: ReconnectPolicy

    /// Создаёт остановленный туннель.
    public init(policy: ReconnectPolicy = ReconnectPolicy()) { self.policy = policy }

    /// Должен ли туннель работать (сейчас или как только получится).
    public var isWanted: Bool {
        switch phase {
        case .stopped, .failed: false
        default: true
        }
    }

    /// Подхватывает уже работающий ssh после перезапуска приложения.
    public mutating func adopt(since: Date?) {
        phase = since.map { .up(since: $0) } ?? .connecting
    }

    /// Обрабатывает событие и возвращает действия в нужном порядке.
    public mutating func handle(_ event: Event, now: Date = .now) -> [Effect] {
        switch event {
        case .start:
            attempt = 0
            phase = .connecting
            return [.cancelTimer, .terminate, .checkPorts]
        case .stop:
            attempt = 0
            phase = .stopped
            return [.cancelTimer, .terminate]
        case .portsFree:
            guard isWanted else { return [] }
            phase = .connecting
            return [.launch]
        case .portsBusy(let holder):
            guard isWanted else { return [] }
            phase = .waitingPort(holder)
            return [.schedule(policy.portPollInterval)]
        case .established:
            guard phase == .connecting else { return [] }
            phase = .up(since: now)
            return []
        case .exited(let failure):
            return handleExit(failure, now: now)
        case .timerFired:
            // Пока порт занят, состояние не меняем, иначе строка мигала бы каждые пять секунд.
            switch phase {
            case .waitingPort: return [.checkPorts]
            case .retrying:
                phase = .connecting
                return [.checkPorts]
            default: return []
            }
        case .networkRestored:
            guard case .retrying(_, let failure) = phase, failure.recovery == .retry else { return [] }
            attempt = 0
            phase = .connecting
            return [.cancelTimer, .checkPorts]
        case .wokeAfterLongSleep:
            guard isWanted else { return [] }
            attempt = 0
            phase = .connecting
            return [.cancelTimer, .terminate, .checkPorts]
        }
    }

    /// Решает, что делать после выхода ssh.
    private mutating func handleExit(_ failure: SSHFailure, now: Date) -> [Effect] {
        guard isWanted else { return [] }
        if case .up(let since) = phase, now.timeIntervalSince(since) >= policy.stableAfter { attempt = 0 }
        switch failure.recovery {
        case .needsUser:
            phase = .failed(failure)
            return [.cancelTimer]
        case .waitForPort:
            // Порт заняли между проверкой и запуском; кто именно, покажет ближайшая проверка.
            let delay = policy.delay(attempt: attempt)
            attempt += 1
            phase = .retrying(at: now + delay, failure)
            return [.schedule(delay)]
        case .retrySlowly:
            phase = .retrying(at: now + policy.slowDelay, failure)
            return [.schedule(policy.slowDelay)]
        case .retry:
            let delay = policy.delay(attempt: attempt)
            attempt += 1
            phase = .retrying(at: now + delay, failure)
            return [.schedule(delay)]
        }
    }
}
