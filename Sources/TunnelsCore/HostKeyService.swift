import CommonCrypto
import Foundation

/// Ключ незнакомого сервера, который нужно показать пользователю.
public struct HostKey: Equatable, Identifiable, Sendable {
    /// Строка в формате `known_hosts`.
    public let line: String
    public let host: String
    public let algorithm: String
    public let fingerprint: String
    public var id: String { line }

    /// Разбирает строку `known_hosts`; `nil`, если формат не тот.
    init?(line: String) {
        let fields = line.split(separator: " ")
        guard fields.count >= 3, let key = Data(base64Encoded: String(fields[2])) else { return nil }
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        _ = key.withUnsafeBytes { CC_SHA256($0.baseAddress, CC_LONG(key.count), &digest) }
        self.line = line
        host = String(fields[0])
        algorithm = fields[1].replacing("ssh-", with: "").replacing("ecdsa-sha2-", with: "ecdsa ").uppercased()
        // Как в ssh-keygen: base64 без знаков «=» в конце.
        let encoded = Data(digest).base64EncodedString()
        fingerprint = "SHA256:" + encoded.prefix { $0 != "=" }
    }
}

/// Узнаёт ключ сервера и запоминает его после подтверждения.
public enum HostKeyService {
    /// Ошибка, текст которой можно показать.
    public struct Failure: LocalizedError {
        let text: String
        public var errorDescription: String? { text }
    }

    /// Находит первый незнакомый сервер на пути: сначала промежуточные, затем целевой.
    ///
    /// Ключ получает сам ssh, а не `ssh-keyscan`: так работают псевдонимы из `~/.ssh/config`
    /// и серверы за промежуточным. Запись идёт во временный файл, вход не выполняется.
    static func fetchUnknownKey(for tunnel: Tunnel, knownHosts: URL) async throws -> HostKey {
        let jumps = tunnel.server.jumpHost.isEmpty ? [] : TunnelValidator.parseJumpHosts(tunnel.server.jumpHost) ?? []
        let directory = FileManager.default.temporaryDirectory.appending(path: "tunnels-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let captured = directory.appending(path: "known_hosts")

        var lastLog = ""
        for index in 0...jumps.count {
            var server = index < jumps.count ? jumps[index] : tunnel.server
            server.jumpHost = jumps.prefix(index).map(\.displayName).joined(separator: ",")
            lastLog = await runSSH(probeArguments(server: server, captured: captured, knownHosts: knownHosts))
            if let text = try? String(contentsOf: captured, encoding: .utf8),
                let key = text.split(whereSeparator: \.isNewline).lazy.compactMap({ HostKey(line: String($0)) }).first {
                return key
            }
        }
        let failure = SSHFailure.classify(log: lastLog)
        if failure == .hostKeyChanged { throw Failure(text: failure.advice) }
        // Отказ во входе ожидаем: раз дошли до него, ключ уже знаком.
        if failure == .authRejected { throw Failure(text: "Сервер уже есть в списке знакомых. Попробуйте подключиться ещё раз.") }
        throw Failure(text: "\(failure.title). \(failure.advice)")
    }

    /// Аргументы пробного подключения: принять ключ во временный файл и отказаться от входа.
    static func probeArguments(server: Server, captured: URL, knownHosts: URL) -> [String] {
        let options = [
            "BatchMode=yes", "StrictHostKeyChecking=accept-new",
            "UserKnownHostsFile=\"\(captured.path)\" \"\(knownHosts.path)\"",
            "HashKnownHosts=no", "UpdateHostKeys=no", "PreferredAuthentications=none",
            "ControlMaster=no", "ControlPath=none", "ClearAllForwardings=yes", "ConnectTimeout=10",
        ]
        return ["-N", "-T"] + options.flatMap { ["-o", $0] }
            + SSHArguments.connectionArguments(for: server) + ["--", server.host]
    }

    /// Запускает ssh и возвращает его вывод. Через 25 секунд процесс останавливается.
    private static func runSSH(_ arguments: [String]) async -> String {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                let pipe = Pipe()
                process.executableURL = URL(filePath: SSHArguments.executable)
                process.arguments = arguments
                process.environment = SSHArguments.environment()
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = FileHandle.nullDevice
                process.standardError = pipe
                do { try process.run() } catch {
                    continuation.resume(returning: error.localizedDescription)
                    return
                }
                let pid = process.processIdentifier
                let watchdog = DispatchWorkItem { kill(pid, SIGTERM) }
                DispatchQueue.global().asyncAfter(deadline: .now() + 25, execute: watchdog)
                let output = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                watchdog.cancel()
                continuation.resume(returning: String(decoding: output, as: UTF8.self))
            }
        }
    }

    /// Дописывает подтверждённый ключ в список знакомых серверов.
    static func trust(_ key: HostKey, knownHosts: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(
            at: knownHosts.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        if !manager.fileExists(atPath: knownHosts.path) {
            manager.createFile(atPath: knownHosts.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        let handle = try FileHandle(forUpdating: knownHosts)
        defer { try? handle.close() }
        let end = try handle.seekToEnd()
        var prefix = ""
        if end > 0 {
            // Последняя строка без перевода: без этой проверки ключ приклеился бы к чужой записи.
            try handle.seek(toOffset: end - 1)
            if try handle.read(upToCount: 1) != Data([0x0A]) { prefix = "\n" }
        }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("\(prefix)\(key.line)\n".utf8))
    }
}
