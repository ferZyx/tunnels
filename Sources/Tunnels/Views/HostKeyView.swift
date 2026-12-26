import SwiftUI
import TunnelsCore

/// Подтверждение ключа незнакомого сервера.
struct HostKeyView: View {
    let tunnel: Tunnel
    let manager: TunnelManager
    @State private var key: HostKey?
    @State private var errorText: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Этот Mac ещё не знаком с сервером", systemImage: "key.fill").font(.title3.bold())
            Text("Сверьте отпечаток с тем, что показывает владелец сервера. Если они разные, вас могли направить на чужой компьютер.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            GroupBox {
                // Невидимая линейка растягивает рамку на всю ширину окна.
                Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                if let key {
                    VStack(alignment: .leading, spacing: Style.spacing) {
                        LabeledContent("Сервер", value: key.host)
                        LabeledContent("Тип ключа", value: key.algorithm)
                        Text(key.fingerprint).font(.body.monospaced()).textSelection(.enabled)
                    }
                    .padding(Style.spacing)
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else if let errorText {
                    Label(errorText, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).padding(Style.spacing)
                } else {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("Спрашиваю ключ у сервера…")
                    }
                    .padding(Style.spacing)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                // Кнопка не нажимается клавишей Return: доверие должно быть осознанным.
                Button("Доверять и подключиться", action: trust).disabled(key == nil)
            }
        }
        .padding(20)
        .frame(width: 520)
        .task(load)
    }

    /// Запрашивает ключ.
    private func load() async {
        do { key = try await manager.fetchHostKey(for: tunnel.id) } catch { errorText = error.localizedDescription }
    }

    /// Запоминает ключ и подключается.
    private func trust() {
        guard let key else { return }
        do {
            try manager.trust(key, for: tunnel.id)
            dismiss()
        } catch {
            self.key = nil
            errorText = "Не удалось записать ключ: \(error.localizedDescription)"
        }
    }
}
