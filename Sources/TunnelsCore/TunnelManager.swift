import Foundation
import Observation

/// Главный объект ядра: хранит туннели, запускает и стережёт процессы ssh.
@MainActor
@Observable
public final class TunnelManager {
    public private(set) var config: AppConfig
    public private(set) var foreign: [ForeignTunnel] = []
    /// Последняя ошибка записи на диск.
    public private(set) var storageError: String?

    private var runtimes: [UUID: TunnelRuntime] = [:]
    @ObservationIgnored private let paths: AppPaths
    @ObservationIgnored private var savedRuntime = Storage.RuntimeState()
    @ObservationIgnored private var maintenance: Timer?
    @ObservationIgnored private var observation: Task<Void, Never>?
    @ObservationIgnored private var isShuttingDown = false
    /// Вызывается при любой перемене состояния; нужен значку в строке меню, который живёт без SwiftUI.
    @ObservationIgnored public var onChange: (() -> Void)?

    /// Читает настройки. Туннели запускает `resume(afterHandoff:)`.
    public init(paths: AppPaths) {
        self.paths = paths
        config = Storage.loadConfig(from: paths.config)
        for tunnel in config.tunnels { runtimes[tunnel.id] = TunnelRuntime(id: tunnel.id) }
        // Редкая и неточная проверка: система совместит её с другими пробуждениями процессора.
        let timer = Timer(timeInterval: 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.trimLogs() }
        }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        maintenance = timer
    }

    // MARK: - Чтение

    /// Состояние туннеля.
    public func runtime(for id: UUID) -> TunnelRuntime {
        // Запасной объект нужен только на миг, пока строка удалённого туннеля исчезает с экрана.
        runtimes[id] ?? TunnelRuntime(id: id)
    }

    /// Включённые туннели и те, что остановились из-за ошибки.
    public var activeTunnels: [Tunnel] {
        config.tunnels.filter { runtime(for: $0.id).phase != .stopped }
    }

    /// Названия групп по алфавиту.
    public var groups: [String] {
        Set(config.tunnels.map(\.group)).subtracting([""]).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Сколько туннелей работает.
    public var upCount: Int { config.tunnels.count { runtime(for: $0.id).isUp } }

    /// Есть ли туннели, которым нужна помощь пользователя.
    public var hasFailures: Bool {
        config.tunnels.contains { if case .failed = runtime(for: $0.id).phase { true } else { false } }
    }

    /// Есть ли включённые туннели, которые сейчас не работают.
    public var hasPending: Bool {
        config.tunnels.contains { runtime(for: $0.id).isWanted && !runtime(for: $0.id).isUp }
    }

    // MARK: - Запуск и остановка

    /// Восстанавливает работу при старте приложения.
    ///
    /// Если прошлый экземпляр упал или передал дела (`afterHandoff`), его процессы ssh ещё живы:
    /// подходящие подхватываются без разрыва, остальные закрываются. При обычном запуске
    /// поднимаются отмеченные туннели.
    public func resume(afterHandoff: Bool) {
        let previous = Storage.loadRuntime(from: paths.runtime)
        for (id, record) in previous?.processes ?? [:] {
            guard let tunnel = config.tunnels.first(where: { $0.id == id }), isOurs(record, tunnel: tunnel) else {
                closeOrphan(record)
                continue
            }
            adopt(record, tunnel: tunnel)
        }
        let wanted = Set(previous?.wanted ?? [])
        for tunnel in config.tunnels where !runtime(for: tunnel.id).isWanted {
            if wanted.contains(tunnel.id) || (tunnel.autoStart && !afterHandoff) { start(tunnel.id) }
        }
        changed()
    }

    /// Проверяет, что под записанным PID работает именно наш ssh с нынешними настройками.
    private func isOurs(_ record: Storage.RunningProcess, tunnel: Tunnel) -> Bool {
        isLiveSSH(record)
            && ProcessInspector.arguments(of: record.identity.pid)?.dropFirst().elementsEqual(arguments(for: tunnel)) == true
    }

    /// Жив ли записанный процесс и ssh ли это.
    private func isLiveSSH(_ record: Storage.RunningProcess) -> Bool {
        ProcessInspector.identity(of: record.identity.pid) == record.identity
            && ProcessInspector.path(of: record.identity.pid) == SSHArguments.executable
    }

    /// Закрывает оставшийся от прошлого запуска ssh, который больше не нужен.
    private func closeOrphan(_ record: Storage.RunningProcess) {
        guard isLiveSSH(record) else { return }
        Task { await SSHProcess.terminate(record.identity) }
    }

    /// Берёт под управление ssh, запущенный прошлым экземпляром.
    private func adopt(_ record: Storage.RunningProcess, tunnel: Tunnel) {
        let runtime = runtime(for: tunnel.id)
        runtime.process = SSHProcess(identity: record.identity, logURL: paths.log(for: tunnel.id)) { [weak self, weak runtime] in
            guard let runtime else { return }
            self?.processExited(runtime)
        }
        runtime.machine.adopt(since: record.upSince)
        runtime.phase = runtime.machine.phase
        if record.upSince == nil { watchConnecting(runtime) }
    }

    /// Аргументы ssh для туннеля.
    private func arguments(for tunnel: Tunnel) -> [String] {
        SSHArguments.arguments(for: tunnel, knownHostsFile: paths.knownHostsOverride)
    }

    /// Включает туннель.
    public func start(_ id: UUID) {
        guard !isShuttingDown, let tunnel = config.tunnels.first(where: { $0.id == id }) else { return }
        if let issue = TunnelValidator.issues(in: tunnel).first {
            // Сначала запуск, потом ошибка: так состояние проходит обычный путь и строка покажет причину.
            let runtime = runtime(for: id)
            _ = runtime.machine.handle(.start)
            _ = runtime.machine.handle(.exited(.invalidSettings(issue)))
            runtime.phase = runtime.machine.phase
            changed()
            return
        }
        send(.start, to: runtime(for: id))
    }

    /// Выключает туннель.
    public func stop(_ id: UUID) { send(.stop, to: runtime(for: id)) }

    /// Переключает туннель.
    public func toggle(_ id: UUID) {
        if runtime(for: id).isWanted { stop(id) } else { start(id) }
    }

    /// Включает все сохранённые туннели.
    public func startAll() {
        for tunnel in config.tunnels where !runtime(for: tunnel.id).isWanted { start(tunnel.id) }
    }

    /// Выключает все туннели.
    public func stopAll() {
        for tunnel in config.tunnels where runtime(for: tunnel.id).phase != .stopped { stop(tunnel.id) }
    }

    /// Останавливает всё перед выходом и ждёт завершения процессов.
    public func shutDown() async {
        isShuttingDown = true
        maintenance?.invalidate()
        setObserving(false)
        stopAll()
        for runtime in runtimes.values { await runtime.termination?.value }
        try? FileManager.default.removeItem(at: paths.runtime)
    }

    /// Готовит передачу дел новому экземпляру: процессы ssh остаются работать.
    /// Возвращает `false`, если список процессов не удалось записать и передавать дела нельзя.
    public func prepareHandoff() -> Bool {
        do {
            try Storage.save(currentRuntimeState(), to: paths.runtime)
        } catch {
            return false
        }
        isShuttingDown = true
        for runtime in runtimes.values {
            runtime.timer?.cancel()
            runtime.process?.detach()
        }
        return true
    }

    /// Можно ли передавать дела прямо сейчас: ни один процесс не запускается и не останавливается.
    public var isSettled: Bool {
        runtimes.values.allSatisfy { $0.phase != .connecting && $0.termination == nil }
    }

    // MARK: - Внешние события

    /// Сеть появилась: туннели, ждущие повтора, пробуют сразу.
    public func networkRestored() {
        for runtime in runtimes.values { send(.networkRestored, to: runtime) }
    }

    /// Mac проснулся. После короткого сна соединения обычно живы, после долгого сервер их уже закрыл.
    public func systemWoke(sleptFor duration: TimeInterval) {
        guard duration > 45 else { return networkRestored() }
        for runtime in runtimes.values { send(.wokeAfterLongSleep, to: runtime) }
    }

    // MARK: - Машина состояний

    /// Передаёт событие машине состояний и выполняет её указания.
    private func send(_ event: TunnelMachine.Event, to runtime: TunnelRuntime) {
        let before = runtime.machine.phase
        let effects = runtime.machine.handle(event)
        if runtime.phase != runtime.machine.phase { runtime.phase = runtime.machine.phase }
        if !runtime.isUp { runtime.health = .unknown }
        for effect in effects { perform(effect, on: runtime) }
        if before != runtime.machine.phase || !effects.isEmpty { changed() }
    }

    /// Выполняет одно действие.
    private func perform(_ effect: TunnelMachine.Effect, on runtime: TunnelRuntime) {
        switch effect {
        case .checkPorts: checkPorts(runtime)
        case .launch: launch(runtime)
        case .terminate: terminate(runtime)
        case .schedule(let delay): schedule(delay, on: runtime)
        case .cancelTimer:
            runtime.timer?.cancel()
            runtime.timer = nil
        }
    }

    /// Дожидается остановки прошлого процесса и проверяет порты вне главного потока.
    private func checkPorts(_ runtime: TunnelRuntime) {
        guard let tunnel = config.tunnels.first(where: { $0.id == runtime.id }) else { return }
        runtime.epoch += 1
        let epoch = runtime.epoch
        Task {
            await runtime.termination?.value
            let result = await Task.detached(priority: .userInitiated) { PortInspector.check(tunnel.forwards) }.value
            guard runtime.epoch == epoch else { return }
            switch result {
            case .free: send(.portsFree, to: runtime)
            case .busy(let holder): send(.portsBusy(holder), to: runtime)
            }
        }
    }

    /// Запускает ssh и начинает следить за подключением.
    private func launch(_ runtime: TunnelRuntime) {
        guard !isShuttingDown, let tunnel = config.tunnels.first(where: { $0.id == runtime.id }) else { return }
        do {
            runtime.process = try SSHProcess.launch(arguments: arguments(for: tunnel), logURL: paths.log(for: tunnel.id)) {
                [weak self, weak runtime] in
                guard let runtime else { return }
                self?.processExited(runtime)
            }
            watchConnecting(runtime)
        } catch {
            send(.exited(.other("Не удалось запустить ssh: \(error)")), to: runtime)
        }
    }

    /// Ждёт, пока ssh войдёт на сервер и откроет порты.
    ///
    /// ssh с ключом `-N` ничего не сообщает о готовности. Локальный порт он открывает только
    /// после входа, поэтому открытый порт и есть признак готовности. У обратных пробросов
    /// ориентир — запись о входе: при отказе открыть порт ssh завершится сам.
    private func watchConnecting(_ runtime: TunnelRuntime) {
        guard let tunnel = config.tunnels.first(where: { $0.id == runtime.id }), let process = runtime.process else { return }
        let localPorts = Set(tunnel.forwards.filter { $0.kind != .remote }.map(\.listenPort))
        let hasRemote = tunnel.forwards.contains { $0.kind == .remote }
        Task {
            for step in 0..<240 {
                try? await Task.sleep(for: .milliseconds(step < 20 ? 100 : 250))
                guard runtime.process === process, runtime.phase == .connecting else { return }
                let open = Set(ProcessInspector.listeners(of: process.pid).map(\.port))
                guard localPorts.isSubset(of: open) else { continue }
                if hasRemote {
                    guard process.log().contains("Authenticated to") else { continue }
                    try? await Task.sleep(for: .seconds(1.5))
                    guard runtime.process === process, runtime.phase == .connecting else { return }
                }
                send(.established, to: runtime)
                checkHealth(runtime.id)
                return
            }
            guard runtime.process === process, runtime.phase == .connecting else { return }
            terminate(runtime)
            send(.exited(.timeout), to: runtime)
        }
    }

    /// ssh завершился сам: выясняем причину по журналу.
    private func processExited(_ runtime: TunnelRuntime) {
        guard let process = runtime.process else { return }
        runtime.process = nil
        let failure = SSHFailure.classify(log: process.log())
        // «Причина неизвестна» у работавшего туннеля — это обрыв связи, а не ошибка настройки.
        if runtime.isUp, case .other = failure {
            send(.exited(.connectionLost), to: runtime)
        } else {
            send(.exited(failure), to: runtime)
        }
    }

    /// Останавливает процесс туннеля, если он есть.
    private func terminate(_ runtime: TunnelRuntime) {
        runtime.epoch += 1
        guard let process = runtime.process else { return }
        runtime.process = nil
        let previous = runtime.termination
        let task = Task {
            await previous?.value
            await process.terminate()
        }
        runtime.termination = task
        Task {
            await task.value
            if runtime.termination == task { runtime.termination = nil }
        }
    }

    /// Заводит таймер повторной попытки.
    private func schedule(_ delay: TimeInterval, on runtime: TunnelRuntime) {
        runtime.timer?.cancel()
        runtime.timer = Task { [weak self, weak runtime] in
            try? await Task.sleep(for: .seconds(delay), tolerance: .seconds(delay / 10))
            guard !Task.isCancelled, let self, let runtime else { return }
            self.send(.timerFired, to: runtime)
        }
    }

    // MARK: - Проверка назначения

    /// Проверяет, отвечает ли кто-нибудь за туннелем.
    public func checkHealth(_ id: UUID) {
        let runtime = runtime(for: id)
        guard runtime.isUp, runtime.health != .checking, let process = runtime.process,
            let tunnel = config.tunnels.first(where: { $0.id == id })
        else { return }
        // У SOCKS адрес выбирает программа, проверять нечего.
        let targets = tunnel.forwards.filter { $0.kind != .dynamic }
        guard !targets.isEmpty else { return }
        runtime.health = .checking
        Task {
            var worst = TunnelHealth.answering
            for forward in targets {
                let result = await probe(forward, process: process)
                if result == .refused || (result == .silent && worst == .answering) { worst = result }
            }
            guard runtime.process === process, runtime.isUp else { return }
            runtime.health = worst
            changed()
        }
    }

    /// Проверяет один проброс. Журнал ssh точнее сокета: в нём прямо записан отказ подключения.
    private func probe(_ forward: Forward, process: SSHProcess) async -> TunnelHealth {
        if forward.kind == .remote {
            // Обратный проброс ведёт на этот Mac, поэтому назначение проверяется напрямую.
            return await HealthProbe.run(host: forward.targetHost, port: forward.targetPort) == .cannotConnect
                ? .refused : .answering
        }
        let host = ["*", "0.0.0.0", "::"].contains(forward.listenAddress) ? "127.0.0.1" : forward.listenAddress
        let offset = process.logSize
        let outcome = await HealthProbe.run(host: host, port: forward.listenPort)
        if process.log(from: offset).contains("open failed") { return .refused }
        return switch outcome {
        case .closed, .data: .answering
        case .silent: .silent
        case .cannotConnect: .refused
        }
    }

    // MARK: - Чужие пробросы

    /// Включает слежение за чужими пробросами. Нужно, только пока окно на экране.
    public func setObserving(_ enabled: Bool) {
        observation?.cancel()
        observation = nil
        guard enabled else { return }
        for tunnel in config.tunnels { checkHealth(tunnel.id) }
        observation = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshForeign()
                try? await Task.sleep(for: .seconds(3), tolerance: .seconds(1))
            }
        }
    }

    /// Обновляет список чужих пробросов.
    public func refreshForeign() async {
        let own = Set(runtimes.values.compactMap { $0.process?.pid })
        let ports = Set(config.tunnels.flatMap(\.forwards).filter { $0.kind != .remote }.map(\.listenPort))
        let found = await Task.detached(priority: .utility) {
            ForeignTunnelScanner.scan(ownPIDs: own, knownPorts: ports)
        }.value
        // Пока шёл просмотр, мог запуститься наш процесс; убираем его, чтобы он не мелькнул как чужой.
        let current = Set(runtimes.values.compactMap { $0.process?.pid })
        let result = found.filter { !current.contains($0.identity.pid) }
        if foreign != result { foreign = result }
    }

    #if DEBUG_HOOKS
        /// Подменяет список чужих пробросов для снимка.
        func setDemoForeign(_ tunnels: [ForeignTunnel]) { foreign = tunnels }
    #endif

    /// Останавливает чужой ssh. Вызывать только после подтверждения пользователя.
    public func stopForeign(_ tunnel: ForeignTunnel) async {
        guard tunnel.canStop else { return }
        await SSHProcess.terminate(tunnel.identity)
        await refreshForeign()
    }

    // MARK: - Правка списка

    /// Сохраняет новый или изменённый туннель. Работающий переподключается, если изменилось соединение.
    public func save(_ tunnel: Tunnel) {
        if let index = config.tunnels.firstIndex(where: { $0.id == tunnel.id }) {
            let old = config.tunnels[index]
            config.tunnels[index] = tunnel
            let runtime = runtime(for: tunnel.id)
            if tunnel.needsRestart(comparedTo: old), runtime.phase != .stopped { start(tunnel.id) }
        } else {
            runtimes[tunnel.id] = TunnelRuntime(id: tunnel.id)
            config.tunnels.append(tunnel)
        }
        saveConfig()
    }

    /// Добавляет туннели из файла.
    public func add(_ tunnels: [Tunnel]) { tunnels.forEach(save) }

    /// Удаляет туннель и возвращает его прежнее место, чтобы удаление можно было отменить.
    @discardableResult
    public func remove(_ id: UUID) -> (tunnel: Tunnel, index: Int)? {
        guard let index = config.tunnels.firstIndex(where: { $0.id == id }) else { return nil }
        stop(id)
        let tunnel = config.tunnels.remove(at: index)
        runtimes[id] = nil
        try? FileManager.default.removeItem(at: paths.log(for: id))
        saveConfig()
        return (tunnel, index)
    }

    /// Возвращает удалённый туннель на место.
    public func restore(_ tunnel: Tunnel, at index: Int) {
        guard !config.tunnels.contains(where: { $0.id == tunnel.id }) else { return }
        runtimes[tunnel.id] = TunnelRuntime(id: tunnel.id)
        config.tunnels.insert(tunnel, at: min(index, config.tunnels.count))
        saveConfig()
    }

    /// Ставит туннель перед другим; `nil` — в конец списка.
    public func move(_ id: UUID, before target: UUID?) {
        guard id != target, let source = config.tunnels.firstIndex(where: { $0.id == id }) else { return }
        let tunnel = config.tunnels.remove(at: source)
        let destination = config.tunnels.firstIndex { $0.id == target } ?? config.tunnels.endIndex
        config.tunnels.insert(tunnel, at: destination)
        saveConfig()
    }

    /// Включает или выключает подъём туннеля при запуске приложения.
    public func setAutoStart(_ enabled: Bool, for id: UUID) {
        guard let index = config.tunnels.firstIndex(where: { $0.id == id }) else { return }
        config.tunnels[index].autoStart = enabled
        saveConfig()
    }

    /// Меняет, открывать ли окно при запуске.
    public func setOpenWindowOnLaunch(_ enabled: Bool) {
        config.openWindowOnLaunch = enabled
        saveConfig()
    }

    // MARK: - Ключи серверов

    /// Узнаёт ключ незнакомого сервера, чтобы показать его пользователю.
    public func fetchHostKey(for id: UUID) async throws -> HostKey {
        guard let tunnel = config.tunnels.first(where: { $0.id == id }) else { throw CancellationError() }
        return try await HostKeyService.fetchUnknownKey(for: tunnel, knownHosts: paths.knownHosts)
    }

    /// Запоминает подтверждённый ключ и включает туннель, а с ним и остальные, ждавшие подтверждения:
    /// часто они ведут на тот же сервер. Незнакомые серверы ssh по-прежнему не примет.
    public func trust(_ key: HostKey, for id: UUID) throws {
        try HostKeyService.trust(key, knownHosts: paths.knownHosts)
        for tunnel in config.tunnels where tunnel.id == id || runtime(for: tunnel.id).phase == .failed(.hostKeyUnknown) {
            start(tunnel.id)
        }
    }

    /// Последние строки журнала ssh для окна подробностей.
    public func log(for id: UUID) -> String {
        guard let data = try? Data(contentsOf: paths.log(for: id)) else { return "" }
        return String(decoding: data.suffix(16 * 1024), as: UTF8.self)
    }

    // MARK: - Запись на диск

    /// Пишет настройки; ошибка показывается в окне.
    private func saveConfig() {
        do {
            try Storage.save(config, to: paths.config)
            storageError = nil
        } catch {
            storageError = "Не удалось сохранить настройки: \(error.localizedDescription)"
        }
        changed()
    }

    /// Собирает список работающих процессов.
    private func currentRuntimeState() -> Storage.RuntimeState {
        var state = Storage.RuntimeState()
        for tunnel in config.tunnels {
            let runtime = runtime(for: tunnel.id)
            if runtime.isWanted { state.wanted.append(tunnel.id) }
            if let process = runtime.process {
                var since: Date?
                if case .up(let date) = runtime.phase { since = date }
                state.processes[tunnel.id] = .init(identity: process.identity, upSince: since)
            }
        }
        return state
    }

    /// Записывает список процессов, если он изменился, и оповещает значок в меню.
    private func changed() {
        if !isShuttingDown {
            let state = currentRuntimeState()
            if state != savedRuntime {
                savedRuntime = state
                try? Storage.save(state, to: paths.runtime)
            }
        }
        onChange?()
    }

    /// Обрезает разросшиеся журналы.
    private func trimLogs() {
        for runtime in runtimes.values { runtime.process?.trimLogIfNeeded() }
    }
}
