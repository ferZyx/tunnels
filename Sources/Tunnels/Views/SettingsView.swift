import SwiftUI
import TunnelsCore

/// Окно настроек.
struct SettingsView: View {
    let manager: TunnelManager
    @State private var launchesAtLogin = LoginItem.isEnabled
    @State private var needsApproval = LoginItem.needsApproval
    @State private var errorText: String?

    var body: some View {
        Form {
            Section {
                Toggle("Запускать при входе в систему", isOn: $launchesAtLogin)
                    .onChange(of: launchesAtLogin, applyLoginItem)
                if needsApproval {
                    LabeledContent("Нужно разрешение в «Системных настройках»") {
                        Button("Открыть…", action: LoginItem.openSystemSettings)
                    }
                }
                if let errorText { Text(errorText).foregroundStyle(.red) }
                Toggle("Открывать окно при запуске", isOn: opensWindow)
            } footer: {
                FormNote(text: "При запуске поднимаются пробросы с отметкой «При запуске». Если порт занят, приложение спокойно ждёт, пока он освободится.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize()
    }

    /// Привязка к настройке окна.
    private var opensWindow: Binding<Bool> {
        Binding { manager.config.openWindowOnLaunch } set: { manager.setOpenWindowOnLaunch($0) }
    }

    /// Применяет запуск при входе и показывает, что решила система.
    private func applyLoginItem() {
        guard launchesAtLogin != LoginItem.isEnabled else { return }
        do {
            try LoginItem.setEnabled(launchesAtLogin)
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
        needsApproval = LoginItem.needsApproval
        launchesAtLogin = LoginItem.isEnabled || needsApproval
    }
}
