import ServiceManagement

/// Запуск приложения при входе в систему.
enum LoginItem {
    /// Включён ли запуск при входе.
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    /// Ждёт ли система разрешения пользователя в «Системных настройках».
    static var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    /// Включает или выключает запуск при входе.
    static func setEnabled(_ enabled: Bool) throws {
        if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }

    /// Открывает нужный раздел «Системных настроек».
    static func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}
