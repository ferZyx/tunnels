import SwiftUI
import TunnelsCore

/// Журнал ssh одного туннеля.
struct LogView: View {
    let tunnel: Tunnel
    let manager: TunnelManager
    @State private var text = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Журнал ssh: \(tunnel.name)").font(.headline)
            ScrollView {
                Text(text.isEmpty ? "Пока пусто: ssh ничего не сообщил." : text)
                    .font(.callout.monospaced())
                    .foregroundStyle(text.isEmpty ? .secondary : .primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Style.spacing)
            }
            .background(.background.secondary, in: .rect(cornerRadius: 8))
            HStack {
                Button("Обновить", action: load)
                Button("Копировать") { Clipboard.copy(text) }.disabled(text.isEmpty)
                Spacer()
                Button("Готово") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: Style.logSize.width, height: Style.logSize.height)
        .task { load() }
    }

    /// Читает журнал с диска.
    private func load() { text = manager.log(for: tunnel.id) }
}
