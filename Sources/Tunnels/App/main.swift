import AppKit
import TunnelsCore

// Точка входа на AppKit, а не `App` из SwiftUI: пока окно закрыто, SwiftUI не загружается
// в работу вовсе, и приложение занимает в разы меньше памяти.
let application = NSApplication.shared
let launchArguments = LaunchArguments(CommandLine.arguments)

if launchArguments.enablesLoginItem {
    do {
        try LoginItem.setEnabled(true)
        print(LoginItem.isEnabled ? "Автозапуск включён" : "Нужно разрешение: Системные настройки → Основные → Объекты входа")
        exit(0)
    } catch {
        print("Не удалось включить автозапуск: \(error.localizedDescription)")
        exit(1)
    }
}

do {
    let paths = try AppPaths.standard()
    // Новый экземпляр после передачи дел ждёт, пока старый освободит замок.
    guard let lock = InstanceLock(url: paths.lock, wait: launchArguments.isBackground ? 15 : 0) else {
        InstanceLock.activateRunningInstance()
        exit(0)
    }
    let delegate = AppDelegate(manager: TunnelManager(paths: paths), lock: lock, arguments: launchArguments)
    application.delegate = delegate
    application.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { application.run() }
} catch {
    let alert = NSAlert()
    alert.messageText = "Tunnels не может запуститься"
    alert.informativeText = "Нет доступа к папке настроек: \(error.localizedDescription)"
    alert.runModal()
    exit(1)
}
