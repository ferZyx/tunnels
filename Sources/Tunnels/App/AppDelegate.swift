import AppKit
import Network
import TunnelsCore

/// Связывает ядро, значок в строке меню, окна и события системы.
final class AppDelegate: NSObject, NSApplicationDelegate {
    let manager: TunnelManager
    private let lock: InstanceLock
    private let arguments: LaunchArguments
    private(set) lazy var windows = WindowCoordinator(manager: manager)
    private var statusItem: StatusItemController?
    private var pathMonitor: NWPathMonitor?
    private var isNetworkAvailable = true
    private var sleepDate: Date?
    private var signalSources: [any DispatchSourceSignal] = []
    private var handoff: Task<Void, Never>?

    /// Создаёт делегат; замок хранится до конца работы процесса.
    init(manager: TunnelManager, lock: InstanceLock, arguments: LaunchArguments) {
        self.manager = manager
        self.lock = lock
        self.arguments = arguments
    }

    /// Поднимает туннели, ставит значок и открывает окно.
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.build(target: self)
        statusItem = StatusItemController(manager: manager) { [weak self] in self?.windows.showMain() }
        windows.onAllClosed = { [weak self] in self?.scheduleHandoff() }
        windows.onOpened = { [weak self] in self?.handoff?.cancel() }
        observeSystem()
        manager.resume(afterHandoff: arguments.isBackground)
        if !arguments.isBackground, manager.config.openWindowOnLaunch { windows.showMain() }
        #if DEBUG_HOOKS
            DebugHooks.install(delegate: self)
        #endif
    }

    /// Щелчок по значку в Dock или повторный запуск открывает окно.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        windows.showMain()
        return false
    }

    /// Закрытие окна не завершает приложение: туннели продолжают работать.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Перед выходом останавливает свои ssh, чтобы не оставить их без присмотра.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        handoff?.cancel()
        Task {
            await manager.shutDown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    // MARK: - События системы

    /// Подписывается на сон, сеть, сигналы завершения и просьбы второго экземпляра.
    private func observeSystem() {
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(showWindow), name: .showTunnelsWindow, object: nil)

        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let isAvailable = path.status == .satisfied
            MainActor.assumeIsolated { self?.networkChanged(isAvailable: isAvailable) }
        }
        monitor.start(queue: .main)
        pathMonitor = monitor

        // `kill` и завершение сеанса: выходим обычным путём, а не бросаем процессы ssh.
        for number in [SIGTERM, SIGINT, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            // Не из самого обработчика: `terminate` ждёт задачу главной очереди, а обработчик её занимает,
            // и выход завис бы навсегда.
            source.setEventHandler { RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } } }
            source.activate()
            signalSources.append(source)
        }
    }

    /// Запоминает время засыпания.
    @objc private func willSleep() { sleepDate = .now }

    /// Сообщает ядру, сколько Mac спал.
    @objc private func didWake() {
        manager.systemWoke(sleptFor: sleepDate.map { Date.now.timeIntervalSince($0) } ?? 0)
        sleepDate = nil
    }

    /// Показывает окно по просьбе второго экземпляра.
    @objc private func showWindow() { windows.showMain() }

    /// Реагирует только на появление сети после её отсутствия.
    private func networkChanged(isAvailable: Bool) {
        if isAvailable, !isNetworkAvailable { manager.networkRestored() }
        isNetworkAvailable = isAvailable
    }

    // MARK: - Лёгкий режим

    /// Через несколько секунд после закрытия окна сменяет себя свежим экземпляром без окна.
    ///
    /// SwiftUI не возвращает системе память, которую занял под окно, поэтому единственный способ
    /// её освободить — новый процесс. Туннели при этом не рвутся: ssh работают отдельно.
    private func scheduleHandoff() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        handoff?.cancel()
        handoff = Task {
            try? await Task.sleep(for: .seconds(8))
            // Ждём спокойного момента: туннели не подключаются, меню закрыто.
            while !Task.isCancelled, !manager.isSettled || statusItem?.isMenuOpen == true {
                try? await Task.sleep(for: .seconds(2))
            }
            guard !Task.isCancelled else { return }
            handOff()
        }
    }

    /// Передаёт туннели новому экземпляру и завершается.
    private func handOff() {
        guard manager.prepareHandoff() else { return }
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/open")
        var openArguments = ["-n", "-g", Bundle.main.bundlePath]
        for name in ["TUNNELS_HOME", "TUNNELS_KNOWN_HOSTS"] {
            if let value = ProcessInfo.processInfo.environment[name] { openArguments += ["--env", "\(name)=\(value)"] }
        }
        process.arguments = openArguments + ["--args", LaunchArguments.backgroundFlag]
        lock.release()
        try? process.run()
        if process.isRunning { process.waitUntilExit() }
        if process.terminationReason != .exit || process.terminationStatus != 0 {
            // Запасной путь: без значка в меню и присмотра туннели оставлять нельзя.
            let direct = Process()
            direct.executableURL = Bundle.main.executableURL
            direct.arguments = [LaunchArguments.backgroundFlag]
            try? direct.run()
        }
        exit(0)
    }

    #if DEBUG_HOOKS
        /// Где находится значок в строке меню.
        var statusFrame: NSRect? { statusItem?.frame }
    #endif

    // MARK: - Команды меню

    /// Выход с предупреждением: многие нажимают ⌘Q, чтобы просто убрать окно.
    @objc func quitWithConfirmation(_ sender: Any?) {
        let key = "suppressQuitWarning"
        guard manager.upCount > 0, !UserDefaults.standard.bool(forKey: key) else { return NSApp.terminate(sender) }
        let alert = NSAlert()
        alert.messageText = "Завершить Tunnels и закрыть пробросы?"
        alert.informativeText = "Сейчас работает: \(manager.upCount). Если закрыть только окно, пробросы останутся, а значок будет в строке меню."
        alert.addButton(withTitle: "Закрыть окно")
        alert.addButton(withTitle: "Завершить")
        alert.addButton(withTitle: "Отмена").keyEquivalent = "\u{1b}"
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Больше не спрашивать, сразу завершать"
        NSApp.activate()
        let answer = alert.runModal()
        if answer == .alertSecondButtonReturn {
            if alert.suppressionButton?.state == .on { UserDefaults.standard.set(true, forKey: key) }
            NSApp.terminate(sender)
        } else if answer == .alertFirstButtonReturn {
            windows.closeAll()
        }
    }

    /// Открывает настройки.
    @objc func showSettings(_ sender: Any?) { windows.showSettings() }

    /// Открывает главное окно.
    @objc func showMainWindow(_ sender: Any?) { windows.showMain() }

    /// Открывает страницу проекта.
    @objc func showHelp(_ sender: Any?) {
        if let url = URL(string: "https://github.com/ferZyx/tunnels") { NSWorkspace.shared.open(url) }
    }
}
