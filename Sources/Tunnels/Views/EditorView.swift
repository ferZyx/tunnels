import SwiftUI
import TunnelsCore

/// Форма создания и правки туннеля.
struct EditorView: View {
    @State private var draft: Tunnel
    @State private var command = ""
    @State private var startNow = true
    @State private var showsIssues = false
    @State private var hosts: [String] = []
    @State private var keys: [String] = []
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isNameFocused: Bool
    private let isNew: Bool
    private let model: WindowModel

    /// Открывает форму с заполненными полями.
    init(tunnel: Tunnel, isNew: Bool, model: WindowModel) {
        _draft = State(initialValue: tunnel)
        self.isNew = isNew
        self.model = model
    }

    var body: some View {
        let issues = TunnelValidator.issues(in: draft)
        VStack(spacing: 0) {
            Form {
                if isNew {
                    Section {
                        TextField("Команда ssh", text: $command, prompt: Text("ssh -L 5433:db:5432 user@example.com"))
                            .onChange(of: command, fillFromCommand)
                    } footer: {
                        FormNote(text: "Необязательно: вставьте готовую команду, и форма заполнится сама.")
                    }
                }
                Section {
                    TextField("Название", text: $draft.name, prompt: Text("База данных")).focused($isNameFocused)
                    GroupField(group: $draft.group, groups: model.manager.groups)
                }
                ServerSection(server: $draft.server, hosts: hosts)
                ForEach($draft.forwards) { $forward in
                    ForwardSection(forward: $forward, canRemove: draft.forwards.count > 1) { remove(forward.id) }
                }
                Section {
                    Button("Ещё один проброс на этом сервере", systemImage: "plus", action: addForward)
                        .buttonStyle(.borderless)
                }
                AccessSection(server: $draft.server, keys: keys)
                Section {
                    Toggle("Поднимать при запуске приложения", isOn: $draft.autoStart)
                    if isNew { Toggle("Включить сразу после сохранения", isOn: $startNow) }
                }
            }
            .formStyle(.grouped)
            Divider()
            EditorFooter(
                issues: showsIssues ? issues : [], command: issues.isEmpty ? SSHArguments.shellCommand(for: draft) : nil,
                isNew: isNew, cancel: { dismiss() }, save: save)
        }
        .frame(width: Style.sheetWidth, height: 620)
        .task {
            hosts = SSHConfigHosts.load()
            keys = SSHConfigHosts.privateKeys()
            isNameFocused = true
        }
    }

    /// Заполняет форму из команды ssh.
    private func fillFromCommand() {
        guard let parsed = SSHCommandParser.parse(command: command) else { return }
        draft.server = parsed.server
        if !parsed.forwards.isEmpty { draft.forwards = parsed.forwards }
        if draft.name.isEmpty { draft.name = parsed.server.host }
    }

    /// Добавляет ещё один проброс.
    private func addForward() { draft.forwards.append(Forward()) }

    /// Убирает проброс.
    private func remove(_ id: UUID) { draft.forwards.removeAll { $0.id == id } }

    /// Сохраняет, если всё заполнено верно; иначе показывает, что исправить.
    private func save() {
        draft.name = draft.name.trimmingCharacters(in: .whitespaces)
        draft.group = draft.group.trimmingCharacters(in: .whitespaces)
        guard TunnelValidator.issues(in: draft).isEmpty else {
            showsIssues = true
            return
        }
        model.save(draft, start: isNew && startNow)
        dismiss()
    }
}

/// Поле группы с выбором из уже существующих.
struct GroupField: View {
    @Binding var group: String
    let groups: [String]

    var body: some View {
        HStack {
            TextField("Группа", text: $group, prompt: Text("Без группы"))
            if !groups.isEmpty {
                Menu("Выбрать группу", systemImage: "chevron.up.chevron.down") {
                    ForEach(groups, id: \.self) { name in Button(name) { group = name } }
                }
                .labelStyle(.iconOnly)
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
        }
    }
}

/// Низ формы: команда ssh или список замечаний и кнопки.
struct EditorFooter: View {
    let issues: [String]
    let command: String?
    let isNew: Bool
    let cancel: () -> Void
    let save: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if !issues.isEmpty {
                    ForEach(issues.prefix(3), id: \.self) { issue in
                        Label(issue, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    }
                } else if let command {
                    Text(command)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .help(command)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Отмена", action: cancel).keyboardShortcut(.cancelAction)
            Button(isNew ? "Создать" : "Сохранить", action: save).keyboardShortcut(.defaultAction)
        }
        .padding(16)
    }
}
