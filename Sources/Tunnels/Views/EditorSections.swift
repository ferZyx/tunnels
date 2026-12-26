import SwiftUI
import TunnelsCore
import UniformTypeIdentifiers

/// Раздел формы о сервере.
struct ServerSection: View {
    @Binding var server: Server
    let hosts: [String]

    var body: some View {
        Section("Сервер") {
            HStack {
                TextField("Адрес", text: $server.host, prompt: Text("example.com"))
                if !hosts.isEmpty {
                    Menu("Из ~/.ssh/config", systemImage: "list.bullet.rectangle") {
                        ForEach(hosts, id: \.self) { host in Button(host) { choose(host) } }
                    }
                    .labelStyle(.iconOnly)
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("Выбрать сервер из ~/.ssh/config")
                }
            }
            TextField("Пользователь", text: $server.user, prompt: Text(NSUserName()))
            TextField("Порт SSH", value: $server.port, format: .number.grouping(.never), prompt: Text("22"))
        }
    }

    /// Берёт псевдоним; остальное очищаем, чтобы сработали настройки из файла.
    private func choose(_ host: String) { server = Server(host: host) }
}

/// Раздел формы с редкими настройками входа: ключ и промежуточный сервер.
struct AccessSection: View {
    @Binding var server: Server
    let keys: [String]
    @State private var isChoosingKey = false

    var body: some View {
        Section("Вход на сервер") {
            Picker("Ключ", selection: $server.keyPath) {
                Text("Выбрать автоматически").tag("")
                ForEach(knownKeys, id: \.self) { Text($0).tag($0) }
            }
            Button("Другой файл ключа…") { isChoosingKey = true }
                .buttonStyle(.link)
                .fileImporter(isPresented: $isChoosingKey, allowedContentTypes: [.item], onCompletion: chooseKey)
                .fileDialogDefaultDirectory(.homeDirectory.appending(path: ".ssh"))
            TextField("Через сервер", text: $server.jumpHost, prompt: Text("Не нужен"))
                .help("Промежуточный сервер: user@example.com:22, несколько через запятую")
            if !server.jumpHost.isEmpty {
                FormNote(text: "Ключ для промежуточного сервера ssh берёт из ssh-agent, ~/.ssh/config или стандартных файлов.")
            }
        }
    }

    /// Ключи из `~/.ssh` и выбранный файл, если он лежит в другом месте.
    private var knownKeys: [String] {
        server.keyPath.isEmpty || keys.contains(server.keyPath) ? keys : keys + [server.keyPath]
    }

    /// Запоминает путь к выбранному ключу. Сам файл приложение не читает.
    private func chooseKey(_ result: Result<URL, any Error>) {
        if case .success(let url) = result { server.keyPath = (url.path as NSString).abbreviatingWithTildeInPath }
    }
}

/// Раздел формы об одном пробросе.
struct ForwardSection: View {
    @Binding var forward: Forward
    let canRemove: Bool
    let remove: () -> Void

    var body: some View {
        Section {
            Picker("Вид", selection: $forward.kind) {
                ForEach(ForwardKind.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            PortField(title: forward.kind == .remote ? "Порт на сервере" : "Порт на этом Mac", port: $forward.listenPort)
            if forward.kind != .dynamic {
                TextField("Адрес назначения", text: $forward.targetHost, prompt: Text("127.0.0.1"))
                PortField(title: "Порт назначения", port: $forward.targetPort)
            }
            Picker("Кому доступен порт", selection: $forward.listenAddress) {
                Text(forward.kind == .remote ? "Только самому серверу" : "Только этому Mac").tag("127.0.0.1")
                Text("Всем в сети").tag("*")
                if !["127.0.0.1", "*"].contains(forward.listenAddress) {
                    Text(forward.listenAddress).tag(forward.listenAddress)
                }
            }
            if !forward.isLoopbackOnly {
                Label("К порту сможет подключиться любой, кто видит этот компьютер в сети.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        } header: {
            HStack {
                Text("Проброс")
                Spacer()
                if canRemove {
                    Button("Убрать", role: .destructive, action: remove).buttonStyle(.link)
                }
            }
        } footer: {
            FormNote(text: forward.kind.explanation)
        }
    }
}

/// Поле порта: пустое вместо нуля и без разделителя тысяч.
struct PortField: View {
    let title: String
    @Binding var port: Int

    var body: some View {
        TextField(title, value: optionalPort, format: .number.grouping(.never), prompt: Text("Например, 5432"))
    }

    /// Ноль означает «не указан».
    private var optionalPort: Binding<Int?> {
        Binding { port == 0 ? nil : port } set: { port = $0 ?? 0 }
    }
}

/// Пояснение под разделом формы.
struct FormNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
