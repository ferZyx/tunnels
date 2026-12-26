import Foundation
import Observation

/// Живое состояние одного сохранённого туннеля. Отдельный объект на туннель нужен, чтобы
/// перемена в одном не перерисовывала строки остальных.
@MainActor
@Observable
public final class TunnelRuntime: Identifiable {
    public let id: UUID
    public internal(set) var phase: TunnelPhase = .stopped
    public internal(set) var health: TunnelHealth = .unknown

    @ObservationIgnored var machine = TunnelMachine()
    @ObservationIgnored var process: SSHProcess?
    /// Номер текущей попытки. Отложенные задачи сверяются с ним и молча уходят, если устарели.
    @ObservationIgnored var epoch = 0
    @ObservationIgnored var timer: Task<Void, Never>?
    /// Остановка прошлого процесса: новый не запускается, пока старый не освободит порт.
    @ObservationIgnored var termination: Task<Void, Never>?

    /// Создаёт состояние остановленного туннеля.
    init(id: UUID) { self.id = id }

    /// Работает ли туннель сейчас.
    public var isUp: Bool {
        if case .up = phase { true } else { false }
    }

    /// Включён ли туннель (работает, подключается или ждёт).
    public var isWanted: Bool {
        switch phase {
        case .stopped, .failed: false
        default: true
        }
    }
}
