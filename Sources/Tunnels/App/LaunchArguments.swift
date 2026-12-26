import Foundation

/// Параметры запуска приложения.
struct LaunchArguments {
    static let backgroundFlag = "--background"

    /// Включить запуск при входе в систему и сразу выйти, не трогая туннели.
    let enablesLoginItem: Bool

    /// Экземпляр сменил предыдущий после закрытия окна: окно не открывать, туннели подхватить.
    let isBackground: Bool

    /// Разбирает аргументы командной строки.
    init(_ arguments: [String]) {
        isBackground = arguments.contains(Self.backgroundFlag)
        enablesLoginItem = arguments.contains("--enable-login-item")
    }
}
