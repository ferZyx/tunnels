#if DEBUG_HOOKS
    import AppKit
    import TunnelsCore

    /// Команды для автоматической проверки; есть только в отладочной сборке (`TUNNELS_DEBUG_HOOKS=1`).
    ///
    /// Проверяющий пишет команду в файл `debug-command` в папке настроек и посылает сигнал SIGUSR1.
    enum DebugHooks {
        private static var source: (any DispatchSourceSignal)?
        private static weak var delegate: AppDelegate?

        /// Начинает слушать сигнал.
        static func install(delegate: AppDelegate) {
            self.delegate = delegate
            signal(SIGUSR1, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
            source.setEventHandler { MainActor.assumeIsolated { run() } }
            source.activate()
            self.source = source
        }

        /// Выполняет команду из файла.
        private static func run() {
            guard let delegate, let paths = try? AppPaths.standard(),
                let text = try? String(contentsOf: paths.directory.appending(path: "debug-command"), encoding: .utf8)
            else { return }
            let words = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ", maxSplits: 1).map(String.init)
            let argument = words.count > 1 ? words[1] : ""
            let model = delegate.windows.model
            let tunnel = delegate.manager.config.tunnels.first { $0.name == argument }
            switch words.first {
            case "open": delegate.windows.showMain()
            case "settings": delegate.windows.showSettings()
            case "close": delegate.windows.closeAll()
            case "active": model?.tab = .active
            case "favorites": model?.tab = .favorites
            case "search": model?.search = argument
            case "new": model?.createTunnel()
            case "edit": if let tunnel { model?.edit(tunnel) }
            case "key": if let tunnel { model?.sheet = .hostKey(tunnel) }
            case "log": if let tunnel { model?.sheet = .log(tunnel) }
            case "dismiss": model?.sheet = nil
            case "toggle": if let tunnel { delegate.manager.toggle(tunnel.id) }
            case "delete": if let tunnel { model?.delete(tunnel) }
            case "undo": model?.undoManager.undo()
            case "trust":
                if let tunnel {
                    Task {
                        guard let key = try? await delegate.manager.fetchHostKey(for: tunnel.id) else { return }
                        try? delegate.manager.trust(key, for: tunnel.id)
                    }
                }
            case "size":
                let numbers = argument.split(separator: " ").compactMap { Double($0) }
                if numbers.count == 2 { delegate.windows.mainWindow?.setContentSize(NSSize(width: numbers[0], height: numbers[1])) }
            case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
            case "light": NSApp.appearance = NSAppearance(named: .aqua)
            case "snapshot": snapshot(to: argument)
            case "demo": delegate.manager.showDemo()
            case "status":
                let frame = delegate.statusFrame.map { "\($0)" } ?? "нет"
                try? frame.write(toFile: argument, atomically: true, encoding: .utf8)
            case "phases":
                let lines = delegate.manager.config.tunnels.map { tunnel in
                    let runtime = delegate.manager.runtime(for: tunnel.id)
                    return "\(tunnel.name): \(runtime.phase) \(runtime.health)"
                }
                try? lines.joined(separator: "\n").write(toFile: argument, atomically: true, encoding: .utf8)
            default: break
            }
        }

        /// Снимает окна самого приложения; разрешение на запись экрана для этого не нужно.
        private static func snapshot(to path: String) {
            typealias Function = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
            guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return }
            let create = unsafeBitCast(symbol, to: Function.self)
            for (index, window) in NSApp.windows.filter({ $0.isVisible && $0.frame.width > 300 }).enumerated() {
                // 8 — только это окно, 1 — без тени.
                guard let image = create(.null, 8, UInt32(window.windowNumber), 1)?.takeRetainedValue() else { continue }
                let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
                try? data?.write(to: URL(filePath: "\(path)-\(index).png"))
            }
        }
    }
#endif
